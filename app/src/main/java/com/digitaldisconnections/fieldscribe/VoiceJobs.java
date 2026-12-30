package com.digitaldisconnections.fieldscribe;

import android.content.Context;
import android.net.Uri;
import android.os.CancellationSignal;
import android.os.Handler;
import android.os.Looper;

import java.io.File;
import java.io.IOException;
import java.util.List;
import java.util.concurrent.CancellationException;
import java.util.concurrent.Executors;
import java.util.concurrent.ScheduledExecutorService;
import java.util.concurrent.ScheduledFuture;
import java.util.concurrent.TimeUnit;

/** Process-scoped work, with no Activity references. A recreated screen can rejoin the same take. */
final class VoiceJobs {
    static final String NO_SPEECH = "No clear English speech found.";
    static final class Job implements Progress {
        final CancellationSignal signal = new CancellationSignal();
        volatile String stage = "Preparing audio";
        volatile int percent = -1;
        volatile File file;
        volatile String filename;
        volatile int index;
        int count;
        Capture capture;
        ImportBatch batch;

        @Override public void update(String stage, int percent) {
            if (signal.isCanceled()) throw new CancellationException();
            this.stage = stage;
            this.percent = percent;
        }
    }

    final Journal journal;
    private final Context app;
    private final Handler main = new Handler(Looper.getMainLooper());
    private final ScheduledExecutorService worker = Executors.newSingleThreadScheduledExecutor();
    private ScheduledFuture<?> pendingUnload;
    Job active;
    File completed;
    String error;
    String summary;
    ImportBatch pending;
    boolean recoveringAtLaunch;
    private static final String CANCELED = "Transcription canceled. Your audio is saved.";

    VoiceJobs(Context app) {
        this.app = app;
        journal = new Journal(app);
        recover();
    }

    private void begin(Job job) {
        if (pendingUnload != null) pendingUnload.cancel(false);
        active = job;
        error = summary = null;
        completed = null;
    }

    private void done() {
        active = null;
        // Keep a short burst of imports fast, then return the native model's
        // memory while the user reads and edits. Never close it under a decoder.
        pendingUnload = worker.schedule(Speech::unload, 60, TimeUnit.SECONDS);
    }

    private void recover() {
        recoveringAtLaunch = journal.recoverRecognition();
        File[] cache = app.getCacheDir().listFiles(f ->
            f.isFile() && f.getName().matches("beebo-[0-9]+\\.source"));
        if (cache != null) for (File f : cache) f.delete();
        try {
            pending = ImportBatch.load(app);
            if (pending != null) {
                try {
                    pending.reconcile(journal);
                } catch (IOException storage) {
                    // Preserve the original cursor and Stop/Resume even if
                    // writing a successful reconciliation is impossible now.
                    error = "Import paused. Check available storage and resume.";
                }
            }
            if (pending != null && (pending.stopped() || pending.finished())) {
                if (pending.stopped() && !pending.finished()) stopItem(pending);
                if (!pending.clear()) error = "Couldn’t clear the finished import. Check available storage.";
                pending = null;
            }
        } catch (IOException badReceipt) {
            error = ImportBatch.discard(app) ? "Couldn’t recover the pending selection. Saved recordings are still here."
                : "Couldn’t clear the interrupted selection. Check available storage.";
        }
        File[] parts = journal.folder.listFiles(f -> f.isFile() && f.getName().endsWith(".part"));
        if (parts == null) return;
        for (File part : parts) {
            recoveringAtLaunch = true;
            if (part.getName().startsWith("import-")) {
                if (pending != null && pending.normalized && part.equals(pending.part(journal))) continue;
                if (part.getName().matches("import-(?:[0-9]+|[0-9a-f-]{36}-[0-9]+)\\.part")) {
                    File wav = new File(journal.folder, part.getName().replace(".part", ".wav"));
                    // A damaged selection receipt must not discard a complete
                    // WAV. Only the journal written after sync proves readiness.
                    if (journal.queued(wav) && !wav.exists()) {
                        if (part.renameTo(wav)) journal.status(wav, "Transcription interrupted. Retry when you’re ready.");
                        else error = "Couldn’t finish saving imported audio. Check storage and reopen Beebo.";
                    } else part.delete();
                }
                continue;
            }
            try {
                // The recovered suffix already explains the interruption. Show
                // Transcribe as the first available action on the saved audio.
                Recording.recover(part);
            } catch (IOException e) {
                error = "An interrupted recording couldn’t be recovered. Check available storage.";
            }
        }
    }

    void record() {
        if (active != null) return;
        Capture capture = new Capture();
        new Microphone(app, capture);
        record(capture);
    }

    void record(Capture capture) {
        start(capture, null);
    }

    void resume() {
        if (active == null || active.capture == null || !active.capture.paused()) return;
        new Microphone(app, active.capture);
    }

    void stop(Recording.End reason) {
        if (active != null && active.capture != null) active.capture.stop(reason);
    }

    void retry(File file) { start(null, file); }

    void sample() { start(null, null); }

    void importFiles(List<Uri> files) {
        if (active != null || files.isEmpty() || pending != null) return;
        try {
            pending = ImportBatch.begin(app, files);
            resumeImport(null, false);
        } catch (IOException failure) {
            error = "Couldn’t save the selection. Check available storage.";
        }
    }

    void cancel(Job job) {
        if (active != job) return;
        if (job.batch != null) job.batch.stop();
        job.signal.cancel();
    }

    void stopImport() {
        if (pending == null || active != null) return;
        pending.stop();
        resumeImport(null, false);
    }

    void resumeImport(Uri replacement, boolean skip) {
        if (active != null || pending == null) return;
        Job job = new Job();
        job.batch = pending;
        pending = null;
        job.count = job.batch.items.size();
        begin(job);
        worker.execute(() -> importBatch(job, replacement, skip));
    }

    private void stopItem(ImportBatch batch) {
        File file = batch.destination(journal);
        File part = batch.part(journal);
        // A stopped import may have a complete, synced recording awaiting
        // its final rename. Keep that audio, but never restart transcription.
        if (!file.exists() && batch.normalized && batch.readyPart(journal)
                && ((!journal.queued(file) && !journal.prepare(batch)) || !part.renameTo(file))) {
            error = "Couldn’t finish saving imported audio. Check storage and reopen Beebo.";
            return;
        }
        if (file.isFile()) journal.settle(file, null, CANCELED);
        else journal.discardPreparation(file);
        part.delete();
    }

    private void pauseImport(Job job, String warning) {
        main.post(() -> {
            // Stop can arrive after the worker detected a missing grant, but
            // before this callback. Never offer to resume a canceled batch.
            if (job.batch.stopped()) {
                worker.execute(() -> importBatch(job, null, false));
                return;
            }
            pending = job.batch;
            error = warning;
            done();
        });
    }

    private void importBatch(Job job, Uri replacement, boolean skip) {
        ImportBatch batch = job.batch;
        try {
            if (!batch.stopped()) {
                if (skip && batch.needsFile && !batch.normalized) batch.skip();
                batch.describe(job);
            }
            while (!batch.finished() && !batch.stopped()) {
                if (!journal.folder.isDirectory() || !journal.folder.canRead() || !journal.folder.canWrite())
                    throw new PcmSink.WriteFailure();
                batch.reconcile(journal);
                if (batch.finished()) break;
                job.index = batch.index + 1;
                job.file = null;
                job.filename = batch.display();
                job.update("Preparing audio", -1);
                if (!batch.normalized) {
                    if (!journal.discardPreparation(batch.destination(journal))) throw new IOException();
                    if (batch.current().invalid) {
                        batch.advance(false);
                        continue;
                    }
                    if (!batch.reopen(replacement, job)) {
                        pauseImport(job, null);
                        return;
                    }
                    replacement = null;
                    File part = batch.part(journal);
                    try {
                        AudioImport.read(app, batch.current().uri, job.signal, part, job, batch.current().digest);
                    } catch (PcmSink.WriteFailure storage) {
                        part.delete();
                        throw storage;
                    } catch (AudioImport.ChangedSource | java.io.FileNotFoundException | SecurityException revoked) {
                        part.delete();
                        job.signal.throwIfCanceled();
                        batch.requirePick(revoked instanceof AudioImport.ChangedSource);
                        pauseImport(job, null);
                        return;
                    } catch (IOException | RuntimeException malformed) {
                        part.delete();
                        job.signal.throwIfCanceled();
                        batch.advance(false);
                        continue;
                    }
                    job.signal.throwIfCanceled();
                    batch.normalized = true;
                    batch.persist();
                }

                File file = batch.destination(journal);
                if (!file.exists()) {
                    // Storage may be temporarily unavailable. Keep this cursor
                    // and the complete synced file until promotion succeeds.
                    if (!batch.readyPart(journal)) throw new IOException();
                    if (!journal.prepare(batch)) throw new IOException();
                    if (!batch.part(journal).renameTo(file)) throw new IOException();
                }
                job.file = file;
                if (journal.queued(file)) {
                    Transcript words = null;
                    String warning;
                    try {
                        words = Speech.decode(app, file, job);
                        warning = words.timed() ? null : NO_SPEECH;
                    } catch (Exception | LinkageError failure) {
                        job.signal.throwIfCanceled();
                        warning = "Couldn’t transcribe this audio. Try again.";
                    }
                    synchronized (batch) {
                        if (batch.stopped()) break;
                        if (!journal.settle(file, words, warning)) throw new IOException();
                    }
                }
                batch.advance(true);
            }
        } catch (IOException | RuntimeException failure) {
            if (!batch.stopped() && !job.signal.isCanceled()) {
                pauseImport(job, "Import paused. Check available storage and resume.");
                return;
            }
        }
        boolean stopped = batch.stopped() || job.signal.isCanceled();
        if (stopped && !batch.finished()) stopItem(batch);
        int saved = batch.saved + (stopped && !batch.finished() && batch.destination(journal).isFile() ? 1 : 0);
        int deleted = Math.min(saved, journal.removedCount(batch));
        saved -= deleted;
        int failed = batch.index - batch.saved - batch.skipped;
        String failure = failed == 1 && batch.failedName != null
            ? " Couldn’t import “" + batch.failedName + "”."
            : failed == 0 ? "" : " Skipped " + failed + (failed == 1 ? " unreadable file." : " unreadable files.");
        String result = saved + " of " + job.count + " recordings saved."
            + failure + (batch.skipped > 0 ? " Skipped " + batch.skipped + (batch.skipped == 1 ? " file." : " files.") : "")
            + (deleted > 0 ? " Previously deleted recordings stayed deleted." : "")
            + (stopped ? " Import canceled." : "")
            + (failed > 0 ? " " + app.getString(R.string.import_guide) : "");
        boolean cleared = batch.clear();
        main.post(() -> {
            if (!cleared) error = "Couldn’t clear the finished import. Check available storage.";
            if (job.count == 1 && job.file != null && job.file.isFile()) completed = job.file;
            else summary = result;
            done();
        });
    }

    private void start(Capture capture, File existing) {
        if (active != null) return;
        Job job = new Job();
        job.capture = capture;
        job.file = existing;
        begin(job);
        worker.execute(() -> {
            try {
                if (capture != null) {
                    job.file = capture.save(journal.folder);
                    if (job.file == null) {
                        finish(job, null, capture.take.emptyMessage());
                        return;
                    }
                    journal.markers(job.file, capture.markers());
                } else if (existing == null) {
                    importSample(job);
                }
                boolean quietRetry = existing != null && NO_SPEECH.equals(journal.status(existing));
                journal.recognizing(job.file);
                Transcript transcript = Speech.decode(app, job.file, job, quietRetry);
                finish(job, transcript, transcript.timed() ? null : NO_SPEECH);
            } catch (Exception | LinkageError failure) {
                String message = job.file != null ? "Couldn’t transcribe this audio. Check storage and try again."
                    : capture != null ? "Couldn’t finish saving the recording. Check available storage."
                    : "Couldn’t import the sample. Check available storage and try again.";
                finish(job, null, message);
            }
        });
    }

    private void importSample(Job job) throws IOException {
        job.update("Importing audio", -1);
        job.filename = "Community garden";
        File temp = File.createTempFile("import-", ".part", journal.folder);
        try {
            AudioImport.read(app, null, job.signal, temp, job);
            job.signal.throwIfCanceled();
            File saved = new File(journal.folder, temp.getName().replace(".part", ".wav"));
            if (saved.exists() || !temp.renameTo(saved)) throw new IOException();
            job.file = saved;
            journal.title(saved, job.filename);
        } finally {
            temp.delete();
        }
    }

    // The cancellation check and publication happen on the same thread as the
    // Cancel button. Even a result queued just before that tap cannot overwrite edits.
    private void finish(Job job, Transcript transcript, String warning) {
        main.post(() -> {
            if (job != active) return;
            done();
            completed = job.file;
            if (completed == null) {
                error = job.signal.isCanceled() ? null : warning;
            } else if (job.signal.isCanceled()) {
                journal.status(completed, "Transcription canceled. Your audio is saved.");
            } else if (warning != null) {
                journal.status(completed, warning);
            } else if (!journal.write(completed, transcript)) {
                journal.status(completed, app.getString(R.string.transcript_save_failed));
            }
        });
    }
}
