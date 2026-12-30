import AVFoundation
import SwiftUI

@MainActor @Observable final class Journal {
    var entries: [Entry] = []
    private(set) var unsaved: Set<UUID> = []
    private var capture: Capture?
    var recording: AVAudioRecorder? { preparing ? nil : capture?.recorder }
    private(set) var preparing = false
    var draft = Entry()
    var message: String?
    private static let denied = "Allow microphone access in Settings to record a voice note."
    var canOpenMicrophoneSettings: Bool { message == Self.denied }
    private var openAfterMessage: UUID?
    var path: [UUID] = []
    typealias Recognize = @Sendable (URL, @escaping @Sendable (Double) -> Void) async throws -> OfflineTranscript
    private let recognize: Recognize
    private let quietRecognition: Recognize
    private var quietCandidates: Set<UUID> = []
    private var quietJobs: Set<UUID> = []
    private let automatic: Bool
    private(set) var recognizing: UUID?
    private(set) var progress: Double = 0
    private(set) var queue: [UUID] = []
    private(set) var failures: [UUID: String] = [:]
    private(set) var checkingFiles: (index: Int, count: Int)?
    @ObservationIgnored private var preparingFile: Task<ImportBatch.Item, Never>?
    private(set) var importing: (index: Int, count: Int)?
    private(set) var failedImports: [String] = []
    private(set) var interruptedBatch: ImportBatch?
    private(set) var paused = false
    private var attempt = UUID()
    @ObservationIgnored private var job: Task<Void, Never>?
    private var cancelImports = false

    // TRUSTED: Both shipping defaults use the bundled OfflineSpeech worker. Tests can suspend replies.
    init(automatic: Bool = true,
         quietRecognition: @escaping Recognize = OfflineSpeech.transcribeQuietly,
         recognize: @escaping Recognize = OfflineSpeech.transcribe) {
        self.automatic = automatic
        self.recognize = recognize
        self.quietRecognition = quietRecognition
        do {
            var skipped = false
            entries = try Entry.load { skipped = true }
            if skipped { message = "Some notes could not be opened. Their files were kept." }
            resumeInterruptedTakes()
            do {
                interruptedBatch = try ImportBatch.load(notes: &entries, automatic: automatic)
            } catch {
                message = "Couldn’t reopen an interrupted import. Check your saved notes and choose any remaining files again."
            }
        }
        catch { message = "Could not open your local notebook." }
        if automatic {
            for entry in entries.reversed() where entry.pendingTranscription == true && entry.transcript.isEmpty {
                enqueue(entry.id)
            }
        }
    }

    // A new process has no live recorder from a previous session. A restored
    // take is saved silently and can join the normal transcription queue.
    // No consent prompt, audio session, or microphone is opened on recovery.
    private func resumeInterruptedTakes() {
        var recovered = 0
        for index in entries.indices.reversed() {
            var item = entries[index]
            guard let session = item.recordingSession, session != RecordingFile.session,
                  item.fileExtension == "wav", item.duration == nil else { continue }
            do {
                if Self.emptyReservation(item) {
                    try removeFiles(item)
                    entries.remove(at: index)
                    continue
                }
                _ = try RecordingFile.repairIfNeeded(item)
                try Self.protect(item.audio)
                guard let duration = Self.length(of: item.audio) else { continue }
                item.duration = duration
                item.recordingSession = nil
                item.reservationTitle = nil
                item.marks = item.marks?.filter { $0 <= duration }
                if automatic && item.transcript.isEmpty { item.pendingTranscription = true }
                try item.save()
                entries[index] = item
                recovered += 1
            } catch {
                // A locked or damaged take stays visible and can be reopened later.
                continue
            }
        }
        if message == nil && recovered > 0 {
            message = recovered == 1 ? "Recovered a recording in your notebook." : "Recovered recordings in your notebook."
        }
    }

    // A process can quit between reserving the ID and opening the mic.
    // Do not infer emptiness from a permission error, a broken header or an edit.
    private static func emptyReservation(_ item: Entry) -> Bool {
        guard item.reservationTitle == item.title, !item.title.isEmpty, item.transcript.isEmpty, item.notes.isEmpty,
              item.marks?.isEmpty != false, item.bookmarked != true else { return false }
        do {
            let attr = try item.audio.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey, .isSymbolicLinkKey])
            return attr.isRegularFile == true && attr.isSymbolicLink == false && attr.fileSize == 0
        } catch CocoaError.fileReadNoSuchFile {
            return true
        } catch {
            return false
        }
    }

    func trySample() {
        guard !preparing, recording == nil, path.isEmpty else { return }
        var sample = Entry(title: "Community garden", fileExtension: "wav")
        guard reserve(sample) else { return }
        do {
            guard let source = Bundle.main.url(forResource: "Garden", withExtension: "wav") else {
                throw CocoaError(.fileNoSuchFile)
            }
            try FileManager.default.copyItem(at: source, to: sample.audio)
            sample.duration = Self.length(of: sample.audio)
            try Self.protect(sample.audio)
            try sample.save()
            open(sample)
        } catch { discard(sample, message: "Could not open the sample. Check your free space.") }
    }

    // AVAudioRecorder holds a weak delegate. A distinct delegate per take lets
    // us reject even a queued callback from a recorder that has been released.
    @MainActor private final class Capture: NSObject, AVAudioRecorderDelegate {
        let recorder: AVAudioRecorder
        weak var journal: Journal?
        var check: Task<Void, Never>?
        var interrupted = false

        init(_ recorder: AVAudioRecorder, journal: Journal) {
            self.recorder = recorder
            self.journal = journal
            super.init()
            recorder.delegate = self
        }

        nonisolated func audioRecorderDidFinishRecording(_ recorder: AVAudioRecorder, successfully flag: Bool) {
            report(ObjectIdentifier(recorder), finished: true, failed: !flag)
        }

        nonisolated func audioRecorderEncodeErrorDidOccur(_ recorder: AVAudioRecorder, error: Error?) {
            report(ObjectIdentifier(recorder), finished: false, failed: true)
        }

        private nonisolated func report(_ id: ObjectIdentifier, finished: Bool, failed: Bool) {
            Task { @MainActor [weak self] in
                guard let self, id == ObjectIdentifier(recorder), let journal, journal.capture === self else { return }
                if journal.preparing {
                    // Stop already closed the file. A delayed finish may supply the last bytes.
                    interrupted = interrupted || failed
                    if finished { journal.resolve(self) }
                } else {
                    // An unlimited recording should never finish on its own.
                    journal.stop(interrupted: true)
                }
            }
        }

        // Some interruptions do not send a finish callback.
        func monitor() {
            check = Task { [weak self] in
                while !Task.isCancelled {
                    do { try await Task.sleep(for: .seconds(1)) } catch { return }
                    guard let self, let journal, journal.capture === self else { return }
                    if !journal.paused && !recorder.isRecording {
                        journal.stop(interrupted: true)
                        return
                    }
                }
            }
        }
    }

    private var pendingStart = false

    func start() async {
        guard !preparing, recording == nil, path.isEmpty, openAfterMessage == nil else { return }
        preparing = true
        pendingStart = true
        defer { preparing = false; pendingStart = false }
        let allowed = await AVAudioApplication.requestRecordPermission()
        // An interruption or background transition can arrive while permission is pending.
        guard pendingStart else { return }
        guard allowed else {
            message = Self.denied
            return
        }
        draft = Entry(title: "Voice note · " + Date.now.formatted(date: .omitted, time: .shortened),
                      fileExtension: "wav", recordingSession: RecordingFile.session)
        draft.reservationTitle = draft.title
        paused = false
        guard reserve(draft) else { return }
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.record)
            try session.setActive(true)
            let recorder = try AVAudioRecorder(url: draft.audio, settings: RecordingFile.settings)
            recorder.isMeteringEnabled = true
            let take = Capture(recorder, journal: self)
            // Open and protect the recording before capturing any samples.
            guard recorder.prepareToRecord() else { throw CocoaError(.fileWriteUnknown) }
            try Self.protect(draft.audio, duringRecording: true)
            guard recorder.record() else { throw CocoaError(.fileWriteUnknown) }
            capture = take
            take.monitor()
        } catch {
            try? AVAudioSession.sharedInstance().setActive(false)
            discard(draft, message: "Could not start the microphone. Check access and available storage.")
        }
    }

    func pauseOrResume() {
        guard let recorder = recording else { return }
        if paused {
            guard recorder.record() else {
                stop(interrupted: true)
                return
            }
            paused = false
        } else {
            guard recorder.isRecording else { stop(interrupted: true); return }
            recorder.pause()
            paused = true
        }
    }

    func markRecording() {
        guard let recording else { return }
        let position = recording.currentTime
        let last = draft.marks?.last ?? -1
        guard position.isFinite, position >= 0, position - last >= 0.5 else { return }
        var marked = draft
        marked.marks = (draft.marks ?? []) + [position]
        do {
            try marked.save()
            draft = marked
        } catch {
            message = "Couldn’t save the marker. Your recording is still open."
        }
    }

    func stop(interrupted: Bool = false) {
        pendingStart = false
        guard let capture, !preparing else { return }
        // Hide the timer and prevent re-entry before stop can report completion.
        preparing = true
        capture.check?.cancel()
        capture.interrupted = interrupted || (!paused && !capture.recorder.isRecording)
        paused = false
        capture.recorder.stop()
        try? AVAudioSession.sharedInstance().setActive(false)
        resolve(capture)
        if self.capture === capture {
            // An unfinished header may already have bytes. A finish callback
            // can settle this take early but must never extend the deadline.
            capture.check = Task { [weak self, weak capture] in
                do { try await Task.sleep(for: .seconds(1)) } catch { return }
                guard let self, let capture, self.capture === capture else { return }
                resolve(capture, timedOut: true)
            }
        }
    }

    private var hasNoBytes: Bool {
        do { return try draft.audio.resourceValues(forKeys: [.fileSizeKey]).fileSize == 0 }
        catch CocoaError.fileReadNoSuchFile { return true }
        catch { return false } // Protected or temporarily unavailable does not mean empty.
    }

    private func resolve(_ take: Capture, timedOut: Bool = false) {
        let empty = hasNoBytes
        let unfinished = !empty && RecordingFile.incomplete(draft)
        if unfinished && !timedOut { return }
        let duration = empty || unfinished ? nil : Self.length(of: draft.audio)
        let hasFrames = duration != nil
        guard timedOut || hasFrames || (!empty && !take.interrupted) else { return }
        take.check?.cancel()
        take.recorder.delegate = nil
        capture = nil
        preparing = false
        guard !empty else {
            discard(draft, message: "No audio was saved. Check available storage and try again.")
            return
        }
        // If the phone is already locked the existing unless-open protection still applies.
        try? Self.protect(draft.audio)
        var notice: String?
        if hasFrames {
            if take.interrupted {
                notice = "Recording stopped early. Your audio is saved. To start a new note, tap Record in your notebook."
            }
        } else {
            // A damaged or unfinished header can report zero frames despite stored bytes.
            notice = "Could not verify playback. The recording was kept in your notebook."
        }
        // The reservation is already durable. Losing write access at Finish
        // must never lose the clip or fabricate a duration in the saved index.
        if let duration {
            var finished = draft
            finished.duration = duration
            finished.recordingSession = nil
            finished.reservationTitle = nil
            if automatic { finished.pendingTranscription = true }
            if (try? finished.save()) != nil { draft = finished }
        }
        open(draft, notice: notice, canTranscribe: hasFrames)
    }

    func loadPlayer(for id: UUID) -> AVAudioPlayer? {
        guard let entry = entries.first(where: { $0.id == id }),
              let player = try? AVAudioPlayer(contentsOf: entry.audio),
              player.duration > 0 else { return nil }
        return player
    }

    private nonisolated static func length(of url: URL) -> Double? {
        guard let file = try? AVAudioFile(forReading: url), file.length > 0 else { return nil }
        let duration = Double(file.length) / file.processingFormat.sampleRate
        return duration.isFinite && duration > 0 ? duration : nil
    }

    private nonisolated static func protect(_ url: URL, duringRecording: Bool = false) throws {
        #if os(iOS)
        let protection: FileProtectionType = duringRecording ? .completeUnlessOpen : .complete
        try FileManager.default.setAttributes([.protectionKey: protection], ofItemAtPath: url.path)
        #endif
    }

    func importAudio(_ url: URL) async { await importFiles([url]) }

    func stopImporting() {
        cancelImports = true
        preparingFile?.cancel()
    }

    func importFiles(_ urls: [URL]) async {
        guard !urls.isEmpty, !preparing, recording == nil, path.isEmpty else { return }
        guard interruptedBatch == nil else {
            message = "Continue or dismiss the earlier import before choosing more files."
            return
        }
        preparing = true
        defer { preparing = false }
        cancelImports = false
        failedImports.removeAll()
        var selected: [ImportBatch.Item] = []
        defer { checkingFiles = nil; preparingFile = nil }
        for url in urls {
            checkingFiles = (selected.count + 1, urls.count)
            // TRUSTED: ImportBatch captures a local source identity or a file that must fail validation.
            let task = Task.detached(priority: .userInitiated) { ImportBatch.Item(url) }
            preparingFile = task
            let item = await withTaskCancellationHandler {
                await task.value
            } onCancel: {
                task.cancel()
            }
            preparingFile = nil
            guard !Task.isCancelled, !cancelImports else { return }
            selected.append(item)
        }
        checkingFiles = nil
        let batch = ImportBatch(items: selected)
        do {
            try batch.persist()
        } catch {
            message = "Unable to save this import. Check your free space."
            return
        }
        await runBatch(batch, originals: urls)
    }

    func resumeImport() async {
        guard let batch = interruptedBatch, !preparing, recording == nil, path.isEmpty else { return }
        preparing = true
        defer { preparing = false }
        cancelImports = false
        interruptedBatch = nil
        await runBatch(batch, originals: nil)
    }

    func dismissImport() async {
        guard let batch = interruptedBatch, !preparing else { return }
        preparing = true
        defer { preparing = false }
        do {
            try await Task.detached(priority: .userInitiated) { try batch.forget() }.value
            interruptedBatch = nil
        } catch {
            message = "Couldn’t remove the unfinished import. Try again after unlocking your device."
        }
    }

    private func runBatch(_ start: ImportBatch, originals: [URL]?) async {
        var batch = start
        failedImports = batch.failures
        defer {
            importing = nil
            cancelImports = false
        }
        while let item = batch.remaining.first {
            guard !cancelImports, !Task.isCancelled else {
                interruptedBatch = batch
                return
            }
            let index = batch.handled
            importing = (index + 1, batch.total)
            let source = originals?[index]
            do {
                // TRUSTED: A successful materialization has verified and saved both audio and metadata.
                let entry = try await Task.detached(priority: .userInitiated) { [automatic] in
                    try item.materialize(from: source, automatic: automatic)
                }.value
                batch.complete(item, saved: true)
                open(entry, openEditor: batch.total == 1)
            } catch is ImportBatch.Storage {
                interruptedBatch = batch
                message = "Import paused. Unlock your device and check available space, then tap Continue."
                return
            } catch is CancellationError {
                interruptedBatch = batch
                return
            } catch {
                batch.complete(item, saved: false)
                failedImports = batch.failures
            }
            guard !batch.remaining.isEmpty else { break }
            do {
                try batch.persist()
            } catch {
                interruptedBatch = batch
                message = "Import paused. Check your free space. Notes already saved are in your notebook."
                return
            }
        }
        do {
            try batch.forget()
        } catch {
            interruptedBatch = batch
            message = "Your saved notes are ready. Try closing the import again."
            return
        }
        if !batch.failures.isEmpty {
            let names = batch.failures.prefix(3).joined(separator: ", ")
            let more = batch.failures.count > 3 ? " and \(batch.failures.count - 3) more" : ""
            let headline = batch.total > 1 ? "Saved \(batch.saved) of \(batch.total). " : ""
            message = "\(headline)Couldn’t import \(names)\(more). Choose a readable file saved on this device and check your free space."
        }
    }

    // The microphone needs a durable reservation before it can write.
    // It stays findable if the disk fills or the process is killed.
    private func reserve(_ entry: Entry) -> Bool {
        do {
            let manager = FileManager.default
            guard Entry.validExtension(entry.fileExtension),
                  !manager.fileExists(atPath: entry.audio.path),
                  !manager.fileExists(atPath: entry.metadata.path) else {
                throw CocoaError(.fileWriteFileExists)
            }
            try entry.save()
            return true
        } catch {
            message = "Unable to save the note. Check your free space."
            return false
        }
    }

    private func open(_ entry: Entry, notice: String? = nil, canTranscribe: Bool = true, openEditor: Bool = true) {
        entries.insert(entry, at: 0)
        // Navigation can be dropped if the scene is leaving the foreground
        // while an interruption alert is presented. Save now, open after OK.
        if let notice {
            openAfterMessage = entry.id
            message = notice
        } else if openEditor {
            path = [entry.id]
        }
        if automatic && canTranscribe { enqueue(entry.id) }
    }

    func dismissMessage() {
        message = nil
        guard let id = openAfterMessage else { return }
        openAfterMessage = nil
        if path.isEmpty && entries.contains(where: { $0.id == id }) { path = [id] }
    }

    // Save when the binding changes. A view update is not guaranteed after
    // the last edit if the user leaves the editor or backgrounds the app.
    func edit(_ id: UUID, field: WritableKeyPath<Entry, String>, to value: String) {
        guard let index = entries.firstIndex(where: { $0.id == id }),
              entries[index][keyPath: field] != value else { return }
        if field == \.transcript {
            cancel(id)
            entries[index].editBody(value)
            quietCandidates.remove(id)
            failures[id] = nil
        } else {
            entries[index][keyPath: field] = value
        }
        persist(entries[index])
    }

    func editCue(_ id: UUID, start: Double, text: String) {
        guard let index = entries.firstIndex(where: { $0.id == id }),
              entries[index].editCue(start: start, text: text) else { return }
        cancel(id)
        quietCandidates.remove(id)
        failures[id] = nil
        persist(entries[index])
    }

    func nameSpeaker(_ id: UUID, at start: Double, name: String?) {
        guard !isProcessing(id), let index = entries.firstIndex(where: { $0.id == id }),
              entries[index].setSpeaker(name, at: start) else { return }
        persist(entries[index])
    }

    func bookmark(_ id: UUID) {
        guard let index = entries.firstIndex(where: { $0.id == id }) else { return }
        entries[index].bookmarked = !(entries[index].bookmarked ?? false)
        persist(entries[index])
    }

    func mark(_ id: UUID, at point: Double) {
        guard point.isFinite, point >= 0, let index = entries.firstIndex(where: { $0.id == id }) else { return }
        var marks = entries[index].marks ?? []
        if let found = marks.firstIndex(where: { abs($0 - point) < 0.5 }) {
            marks.remove(at: found)
        } else {
            marks.append(point)
            marks.sort()
        }
        entries[index].marks = marks
        persist(entries[index])
    }

    func clean(_ id: UUID) {
        guard let index = entries.firstIndex(where: { $0.id == id }),
              !isProcessing(id) else { return }
        guard entries[index].toggleClean() else {
            message = "No changes needed."
            return
        }
        persist(entries[index])
    }

    func retryEdits() {
        for entry in entries where unsaved.contains(entry.id) {
            persist(entry)
        }
    }

    private func persist(_ entry: Entry) {
        do {
            try entry.save()
            unsaved.remove(entry.id)
        } catch {
            if unsaved.insert(entry.id).inserted {
                message = "Couldn’t save your edits. Keep the app open and check your free space. You can also share a copy of the text."
            }
        }
    }

    // Only undo the current reservation. Keep its index if audio removal fails.
    private func discard(_ entry: Entry, message reason: String, announce: Bool = true) {
        do {
            try removeFiles(entry)
            if announce { message = reason }
        } catch {
            entries.insert(entry, at: 0)
            message = "Could not clean up the unfinished note. You can delete it from the notebook."
        }
    }

    private func removeFiles(_ entry: Entry) throws {
        do { try FileManager.default.removeItem(at: entry.audio) }
        catch CocoaError.fileNoSuchFile { /* A missing companion must not strand a note. */ }
        try FileManager.default.removeItem(at: entry.metadata)
    }

    func delete(_ entry: Entry) {
        do {
            try ImportBatch.acknowledgeBeforeDelete(entry.id)
            cancel(entry.id)
            failures[entry.id] = nil
            quietCandidates.remove(entry.id)
            try removeFiles(entry)
            unsaved.remove(entry.id)
            if openAfterMessage == entry.id { openAfterMessage = nil }
            path = []
            entries.removeAll { $0.id == entry.id }
        } catch { message = "Could not finish deleting the note." }
    }

    func isProcessing(_ id: UUID) -> Bool { recognizing == id || queue.contains(id) }

    func canTryQuietSpeech(_ id: UUID) -> Bool {
        quietCandidates.contains(id) && !isProcessing(id)
    }

    // Boost only the requested retry. Keep audio and all other queue entries
    // untouched, including work started after a cancelled or deleted retry.
    func tryQuietSpeech(_ id: UUID) {
        guard canTryQuietSpeech(id), entries.contains(where: { $0.id == id }) else { return }
        quietJobs.insert(id)
        enqueue(id)
    }

    func enqueue(_ id: UUID) {
        guard !isProcessing(id), entries.contains(where: { $0.id == id }) else { return }
        failures[id] = nil
        queue.append(id)
        advance()
    }

    private func advance() {
        guard recognizing == nil else { return }
        while !queue.isEmpty {
            let id = queue.removeFirst()
            let boost = quietJobs.remove(id) != nil
            guard let item = entries.first(where: { $0.id == id }) else { continue }
            guard FileManager.default.isReadableFile(atPath: item.audio.path) else {
                clearPending(id)
                quietCandidates.remove(id)
                failures[id] = "Audio unavailable. Your text is still saved."
                continue
            }
            let token = UUID()
            attempt = token
            recognizing = id
            progress = 0
            let engine = boost ? quietRecognition : recognize
            let input = item.audio
            let initialText = item.transcript
            job = Task { [weak self] in
                do {
                    let result = try await engine(input) { [weak self] fraction in
                        Task { @MainActor [weak self] in
                            guard let self, attempt == token, recognizing == id, fraction.isFinite else { return }
                            progress = max(progress, min(1, fraction))
                        }
                    }
                    try Task.checkCancellation()
                    self?.finish(id, token: token, original: initialText, result: .success(result))
                } catch {
                    self?.finish(id, token: token, original: initialText, result: .failure(error))
                }
            }
            return
        }
    }

    private func finish(_ id: UUID, token: UUID, original: String, result: Result<OfflineTranscript, Error>) {
        guard id == recognizing, token == attempt else { return }
        defer {
            recognizing = nil
            job = nil
            progress = 0
            advance()
        }
        guard let index = entries.firstIndex(where: { $0.id == id }),
              entries[index].transcript == original else { return }
        switch result {
        case .failure(let error):
            clearPending(id)
            guard !(error is CancellationError) else { return }
            if case OfflineSpeech.Failure.noSpeech = error {
                quietCandidates.insert(id)
            } else {
                quietCandidates.remove(id)
            }
            failures[id] = error.localizedDescription
        case .success(let transcript):
            quietCandidates.remove(id)
            // Re-read title, markers and private notes. They may have been
            // changed while the background worker was reading the audio.
            var updated = entries[index]
            do {
                try updated.accept(transcript)
                try updated.save()
                entries[index] = updated
                unsaved.remove(id)
            } catch {
                clearPending(id)
                failures[id] = "Couldn’t save the transcript. Your audio and earlier text are still here."
            }
        }
    }

    private func clearPending(_ id: UUID) {
        guard let index = entries.firstIndex(where: { $0.id == id }), entries[index].pendingTranscription == true
        else { return }
        entries[index].pendingTranscription = nil
        persist(entries[index])
    }

    func cancel(_ id: UUID? = nil) {
        guard let id = id ?? recognizing else { return }
        clearPending(id)
        queue.removeAll { $0 == id }
        quietJobs.remove(id)
        guard recognizing == id else { return }
        attempt = UUID()
        recognizing = nil
        progress = 0
        job?.cancel()
        job = nil
        advance()
    }
}
