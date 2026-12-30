---- MODULE Journal ----  \* synth: Swift Journal at the main actor boundary
EXTENDS Naturals, Sequences, FiniteSets  \* synth: arrays, numeric identifiers and small sets
CONSTANT Attempts  \* synth: maximum starts including retries, never a cap in the phone app
VARIABLES v, event  \* synth: projection and most recent input
vars == <<v, event>>  \* synth: includes the input to disambiguate refused commands
\* synth: Six independent projections. Capture and Batch suspend worker replies and observe enrollment.
\* synth: File contents are empty (0), a header or incomplete payload (1) or fully playable bytes (2). Metadata writes are atomic.
\* synth: First interruption, one manual restart. Keep timing abstract, including final bytes after timeout and Back.
\* synth: A zero-byte rollback can fail before removal. A manual request can precede playback. Finish metadata writes succeed here.
\* synth: Only the one-second timer has fairness. Synchronous main-actor steps may be observed but cannot interleave.
\* synth: Jobs has two UUIDs. Only note 1 is edited or deleted. One queued note, canceled workers can still reply.
\* synth: Distinct bodies 1 and 2, edit 3, blank 4, absent 0, result 10+token. Cell 3 is note 1's private memo.
\* synth: Automatic opens with blank A pending and a saved B. Vary A's memo writes, B's submission and both replies.
\* synth: A write refusal lasts through the pending-flag save in the same callback. Pending tokens and pending metadata are distinct.
\* synth: Batch selects three ordered identities. Each file can save, fail validation or encounter a destination refusal before copying.
\* synth: Reopen a paused batch with a readable receipt, committed audio and metadata intact. Reconciliation preserves the older receipt if its write fails.
\* synth: A failed checkpoint can leave an older receipt. No torn writes, UUID reuse, hidden metadata or concurrent notebook writers.
\* synth: Enrollment requires readable files. Delete failure precedes removal. Progress, cleaning, UI and real speech output are outside.
Capture == [kind |-> "capture", phase |-> "home", mic |-> 0, bytes |-> 0,  \* synth: initial notebook
            index |-> {}, notes |-> {}, path |-> 0, jobs |-> {}, automatic |-> FALSE]  \* synth: reserved, visible, selected, processing, first pending flag
Jobs == [kind |-> "jobs", live |-> <<1,2,1>>, disk |-> <<1,2,1>>, dirty |-> FALSE,  \* synth: two distinct pre-existing notes
         needs |-> FALSE, stored |-> FALSE,  \* src: var pendingTranscription: Bool? (Entry.swift)
         sent |-> <<>>, pending |-> {}, active |-> 0, queued |-> 0, original |-> 0, failed |-> {}]  \* synth: token is the 1-based index into sent
Input(tag, args) == {<<tag,i>> : i \in args}  \* synth: action and parameter
Buttons(tags) == {<<name,0>> : name \in tags}  \* synth: commands with no argument
CaptureInputs(s) ==  \* synth: phase-specific controls and environment events
    (CASE s.phase \in {"home","back"} -> Buttons({"record"})  \* src: Button("Record", systemImage: "mic.fill") { (Notebook.swift)
       [] s.phase \in {"permission","restart"} -> Input("permission",0..2) \cup Buttons({"interruptStart"})  \* src: let allowed = await AVAudioApplication.requestRecordPermission() (Journal.swift:188)
       [] s.phase \in {"withdrawn","withdrawn2"} -> Input("permission",0..1)  \* src: guard pendingStart else { return } (Journal.swift:190)
       [] s.phase \in {"live","paused"} -> Input("call",0..2) \cup Buttons({"toggle","blocked"})  \* src: journal.stop(interrupted: true) (FieldScribeApp.swift)
       [] s.phase = "wait" -> Buttons({"deadline","finish","repeat","blocked"})  \* src: resolve(capture, timedOut: true) (Journal.swift:266)
       [] s.phase \in {"saved","warning","empty","cleanup"} -> Buttons({"ok","repeat"})  \* src: Button("OK", role: .cancel) { journal.dismissMessage() } (FieldScribeApp.swift)
       [] s.phase = "edit" -> Buttons({"back","repeat","blocked"})  \* src: NavigationStack(path: $book.path) { (FieldScribeApp.swift)
       [] s.phase = "second" -> Buttons({"stop2","oldDelegate","blocked"})  \* src: guard let self, id == ObjectIdentifier(recorder), let journal, journal.capture === self else { return } (Journal.swift:154)
       [] OTHER -> Buttons({"repeat"}))  \* src: guard let capture, !preparing else { return } (Journal.swift:251)
    \cup (IF (s.phase = "wait" /\ s.bytes = 0) \/ s.bytes = 1  \* synth: OS can still finalize the first take at the original URL
          THEN Buttons({"late"}) ELSE {})  \* synth: no late delivery after a zero-byte timeout
    \cup (IF s.phase = "wait" /\ s.bytes = 0 THEN Buttons({"cleanupError"}) ELSE {})  \* src: try removeFiles(entry) (Journal.swift)
    \cup (IF s.phase = "edit" /\ s.jobs = {} THEN Buttons({"manual"}) ELSE {})  \* src: func enqueue(_ id: UUID) { (Journal.swift)
    \cup (IF s.phase = "back" /\ s.bytes = 0 /\ 1 \in s.notes THEN Buttons({"deleteEmpty"}) ELSE {})  \* src: func delete(_ entry: Entry) { (Journal.swift)
Settle(s, expired) ==  \* src: private func resolve(_ take: Capture, timedOut: Bool = false) { (Journal.swift:277)
    IF ~expired /\ s.bytes # 2 THEN [s EXCEPT !.phase = "wait"]  \* src: guard timedOut || hasFrames || (!empty && !take.interrupted) else { return } (Journal.swift:283)
    ELSE IF s.bytes = 0 THEN [s EXCEPT !.phase = "empty", !.index = {}]  \* src: discard(draft, message: "No audio was saved. Check available storage and try again.") (Journal.swift:289)
    ELSE [s EXCEPT !.notes = {1},  \* src: entries.insert(entry, at: 0) (Journal.swift:477)
                   !.phase = IF s.bytes = 2 THEN "saved" ELSE "warning",  \* src: notice = "Could not verify playback. The recording was kept in your notebook." (Journal.swift:301)
                   !.automatic = s.bytes = 2,  \* src: if automatic { finished.pendingTranscription = true } (Journal.swift)
                   !.jobs = IF s.bytes = 2 THEN {1} ELSE {}]  \* src: if automatic && canTranscribe { enqueue(entry.id) } (Journal.swift:486)
RecordStep(s, k, x) ==  \* synth: one completed main actor turn
    CASE k = "record" -> [s EXCEPT !.phase = IF @ = "home" THEN "permission" ELSE "restart"]  \* src: pendingStart = true (Journal.swift:186)
      [] k = "interruptStart" -> [s EXCEPT !.phase = IF @ = "restart" THEN "withdrawn2" ELSE "withdrawn"]  \* src: pendingStart = false (Journal.swift:250)
      [] k = "permission" ->  \* synth: 0 denies, 1 permits and reserves, 2 permits but reservation fails
           LET first == s.phase \in {"permission","withdrawn"}  \* synth: logical UUID of this request
               id == IF first THEN 1 ELSE 2  \* synth: take identity
           IN IF s.phase \in {"withdrawn","withdrawn2"} \/ x # 1  \* src: guard reserve(draft) else { return } (Journal.swift:199)
              THEN [s EXCEPT !.phase = IF first THEN "home" ELSE "back"]  \* synth: dismiss any refusal message
              ELSE [s EXCEPT !.phase = IF first THEN "live" ELSE "second",  \* src: capture = take (Journal.swift:211)
                             !.mic = id, !.index = @ \cup {id}]  \* src: try entry.save() (Journal.swift:468)
      [] k = "toggle" -> IF s.phase = "paused" THEN [s EXCEPT !.phase = "live", !.mic = 1]  \* src: guard recorder.record() else { (Journal.swift:222)
                          ELSE [s EXCEPT !.phase = "paused", !.mic = 0]  \* src: recorder.pause() (Journal.swift:229)
      [] k = "call" -> Settle([s EXCEPT !.mic = 0, !.bytes = x], FALSE)  \* src: capture.recorder.stop() (Journal.swift:257)
      [] k = "finish" -> Settle(s,FALSE)  \* src: if finished { journal.resolve(self) } (Journal.swift:158)
      [] k = "deadline" -> Settle(s,TRUE)  \* src: resolve(capture, timedOut: true) (Journal.swift:266)
      [] k = "cleanupError" -> [s EXCEPT !.phase = "cleanup", !.notes = {1}]  \* src: message = "Could not clean up the unfinished note. You can delete it from the notebook." (Journal.swift)
      [] k = "deleteEmpty" -> [s EXCEPT !.notes = {}, !.index = {}]  \* src: entries.removeAll { $0.id == entry.id } (Journal.swift)
      [] k = "manual" -> [s EXCEPT !.jobs = {1}]  \* src: queue.append(id) (Journal.swift)
      [] k = "late" -> [s EXCEPT !.bytes = 2]  \* synth: delayed finalization does not call the microphone
      [] k = "ok" -> IF s.phase \in {"saved","warning"} THEN [s EXCEPT !.phase = "edit", !.path = 1]  \* src: if path.isEmpty && entries.contains(where: { $0.id == id }) { path = [id] } (Journal.swift:493)
                      ELSE [s EXCEPT !.phase = "back"]  \* src: guard let id = openAfterMessage else { return } (Journal.swift:491)
      [] k = "back" -> [s EXCEPT !.phase = "back", !.path = 0]  \* src: NavigationStack(path: $book.path) { (FieldScribeApp.swift)
      [] k = "stop2" -> [s EXCEPT !.phase = "done", !.mic = 0, !.path = 2,  \* src: path = [entry.id] (Journal.swift:484)
                                   !.notes = @ \cup {2}, !.jobs = @ \cup {2}]  \* src: if automatic && canTranscribe { enqueue(entry.id) } (Journal.swift:486)
      [] k = "blocked" -> s  \* src: guard !preparing, recording == nil, path.isEmpty, openAfterMessage == nil else { return } (Journal.swift:184)
      [] k = "oldDelegate" -> s  \* src: guard let self, id == ObjectIdentifier(recorder), let journal, journal.capture === self else { return } (Journal.swift:154)
      [] k = "repeat" -> s  \* src: guard let capture, !preparing else { return } (Journal.swift:251)

Owner(s) == IF s.active = 0 THEN 0 ELSE s.sent[s.active]  \* src: recognizing = id (Journal.swift:639)
DefaultText(s) == <<s.live[1], s.live[2]>>  \* src: guard includingNotes else { return transcript } (Entry.swift)
Launch(s, id) ==  \* src: private func advance() { (Journal.swift:625)
    LET t == Len(s.sent) + 1  \* src: let token = UUID() (Journal.swift:637)
    IN [s EXCEPT !.sent = Append(@,id), !.pending = @ \cup {t},  \* src: job = Task { [weak self] in (Journal.swift:644)
                 !.active = t, !.original = s.live[id]]  \* src: let initialText = item.transcript (Journal.swift:643)
Advance(s) ==  \* src: advance() (Journal.swift:668)
    LET free == [s EXCEPT !.active = 0, !.queued = 0, !.original = 0]  \* src: recognizing = nil (Journal.swift:665)
    IN IF s.queued = 0 THEN free ELSE Launch(free,s.queued)  \* src: let id = queue.removeFirst() (Journal.swift:628)
Submit(s,id) ==  \* src: func enqueue(_ id: UUID) { (Journal.swift:618)
    IF s.live[id] = 0 \/ id \in {Owner(s),s.queued} THEN s  \* src: guard !isProcessing(id), entries.contains(where: { $0.id == id }) else { return } (Journal.swift:619)
    ELSE LET next == [s EXCEPT !.failed = @ \ {id}]  \* src: failures[id] = nil (Journal.swift:620)
         IN IF s.active = 0 THEN Launch(next,id) ELSE [next EXCEPT !.queued = id]  \* src: queue.append(id) (Journal.swift:621)
Cancel(s,id) ==  \* src: func cancel(_ id: UUID? = nil) { (Journal.swift:706)
    IF s.queued = id THEN [s EXCEPT !.queued = 0]  \* src: queue.removeAll { $0 == id } (Journal.swift:709)
    ELSE IF Owner(s) = id THEN Advance(s) ELSE s  \* src: guard recognizing == id else { return } (Journal.swift:711)
Persist(s,ok) ==  \* src: private func persist(_ entry: Entry) { (Journal.swift:562)
    IF ok THEN [s EXCEPT !.disk[1] = s.live[1], !.disk[3] = s.live[3], !.dirty = FALSE, !.stored = s.needs]  \* src: unsaved.remove(entry.id) (Journal.swift:565)
    ELSE [s EXCEPT !.dirty = TRUE]  \* src: if unsaved.insert(entry.id).inserted { (Journal.swift:567)
Write(s,k,ok) ==  \* synth: body change, memo change or retry
    CASE k = "edit" -> LET stopped == Cancel(s,1)  \* src: cancel(id) (Journal.swift:502)
                       IN Persist([stopped EXCEPT !.live[1] = IF @ = 3 THEN 1 ELSE 3, !.failed = @ \ {1}],ok)  \* src: entries[index].editBody(value) (Journal.swift:503)
      [] k = "note" -> Persist([s EXCEPT !.live[3] = IF @ = 1 THEN 2 ELSE 1],ok)  \* src: entries[index][keyPath: field] = value (Journal.swift:507)
      [] k = "retry" -> Persist(s,ok)  \* src: persist(entry) (Journal.swift:558)
Remove(s,ok) ==  \* src: func delete(_ entry: Entry) { (Journal.swift:590)
    LET stopped == Cancel(s,1)  \* src: cancel(entry.id) (Journal.swift:593)
        clean == [stopped EXCEPT !.failed = @ \ {1}]  \* src: failures[entry.id] = nil (Journal.swift:594)
    IN IF ~ok THEN clean  \* src: } catch { message = "Could not finish deleting the note." } (Journal.swift:601)
       ELSE [clean EXCEPT !.live[1] = 0, !.live[3] = 0, !.dirty = FALSE,  \* src: entries.removeAll { $0.id == entry.id } (Journal.swift:600)
                           !.disk[1] = 0, !.disk[3] = 0]  \* src: try FileManager.default.removeItem(at: entry.metadata) (Journal.swift:587)
ClearPending(s,id,ok) ==  \* src: private func clearPending(_ id: UUID) { (Journal.swift)
    IF s.needs /\ id = 1 THEN Persist([s EXCEPT !.needs = FALSE],ok)  \* src: entries[index].pendingTranscription = nil (Journal.swift)
    ELSE s  \* src: guard let index = entries.firstIndex(where: { $0.id == id }), entries[index].pendingTranscription == true (Journal.swift)
Reject(s,id,k) ==  \* src: clearPending(id) (Journal.swift)
    [ClearPending(s,id,k # "writeError") EXCEPT !.failed = @ \cup {id}]  \* src: failures[id] = error.localizedDescription (Journal.swift)
Reply(s,t,k) ==  \* src: private func finish(_ id: UUID, token: UUID, original: String, result: Result<OfflineTranscript, Error>) { (Journal.swift:662)
    LET id == s.sent[t]  \* src: self?.finish(id, token: token, original: initialText, result: .success(result)) (Journal.swift:653)
        received == [s EXCEPT !.pending = @ \ {t}]  \* synth: a worker can complete once even after cancellation
    IN IF id # Owner(s) \/ t # s.active THEN received  \* src: guard id == recognizing, token == attempt else { return } (Journal.swift:663)
       \* synth: 0 denotes a missing note. A current worker began with nonzero text, so inequality also covers deletion.
       ELSE IF s.live[id] # s.original THEN Advance(received)  \* src: entries[index].transcript == original else { return } (Journal.swift:671)
       ELSE IF k # "success" THEN Advance(Reject(received,id,k))  \* src: failures[id] = "Couldn’t save the transcript. Your audio and earlier text are still here." (Journal.swift:694)
       ELSE LET updated == [received EXCEPT !.live[id] = 10 + t, !.needs = FALSE]  \* src: try updated.accept(transcript) (Journal.swift:688)
                stored == IF id = 1 THEN Persist(updated,TRUE)  \* src: try updated.save() (Journal.swift:689)
                          ELSE [updated EXCEPT !.disk[2] = updated.live[2]]  \* src: entries[index] = updated (Journal.swift:690)
            IN Advance(stored)  \* src: advance() (Journal.swift:668)
JobInputs(s) ==  \* synth: each queued note reserves a start within the finite model
    (IF Len(s.sent) < Attempts /\ s.queued = 0 THEN Input("submit",1..2)  \* src: func enqueue(_ id: UUID) { (Journal.swift:618)
     ELSE Input("submit",{i \in 1..2 : i = s.queued \/ i = Owner(s) \/ s.live[i] = 0}))  \* src: guard !isProcessing(id), entries.contains(where: { $0.id == id }) else { return } (Journal.swift:619)
    \cup Input("cancel",1..2)  \* src: func cancel(_ id: UUID? = nil) { (Journal.swift:706)
    \cup (IF s.live[1] = 0 THEN {} ELSE Input("edit",0..1) \cup Input("note",0..1) \cup Input("delete",0..1))  \* src: guard let index = entries.firstIndex(where: { $0.id == id }), (Journal.swift:499)
    \cup (IF s.dirty THEN Input("retry",0..1) ELSE {})  \* src: for entry in entries where unsaved.contains(entry.id) { (Journal.swift:557)
    \cup Input("success",s.pending) \cup Input("invalid",s.pending) \cup Input("writeError",s.pending)  \* src: try updated.accept(transcript) (Journal.swift:688)
JobStep(s,k,x) ==  \* synth: worker requests, owner changes and completions
    CASE k = "submit" -> Submit(s,x)  \* src: func enqueue(_ id: UUID) { (Journal.swift:618)
      [] k = "cancelBlocked" -> Cancel(ClearPending(s,x,FALSE),x)  \* src: clearPending(id) (Journal.swift:708)
      [] k = "cancel" -> Cancel(ClearPending(s,x,TRUE),x)  \* src: clearPending(id) (Journal.swift)
      [] k \in {"edit","note","retry"} -> Write(s,k,x = 1)  \* src: persist(entries[index]) (Journal.swift:509)
      [] k \in {"noSpeechBlocked","invalidBlocked"} -> Reply(s,x,"writeError")  \* src: clearPending(id) (Journal.swift)
      [] k = "delete" -> Remove(s,x = 1)  \* src: func delete(_ entry: Entry) { (Journal.swift:590)
      [] OTHER -> Reply(s,x,k)  \* src: private func finish(_ id: UUID, token: UUID, original: String, result: Result<OfflineTranscript, Error>) { (Journal.swift:662)
Automatic == Submit([Jobs EXCEPT !.kind = "auto", !.live[1] = 4, !.disk[1] = 4,  \* src: for entry in entries.reversed() where entry.pendingTranscription == true && entry.transcript.isEmpty { (Journal.swift)
                                 !.needs = TRUE, !.stored = TRUE],1)  \* src: enqueue(entry.id) (Journal.swift)
AutoInputs(s) ==  \* synth: the first note starts once on load, the second can be queued while it runs
    Input("note",0..1) \cup (IF s.dirty THEN Input("retry",0..1) ELSE {})  \* src: for entry in entries where unsaved.contains(entry.id) { (Journal.swift)
    \cup (IF s.needs THEN {<<"cancelBlocked",1>>,<<"noSpeechBlocked",s.active>>,<<"invalidBlocked",s.active>>} ELSE {})  \* synth: separate metadata failures while canceling or retiring the automatic first job
    \cup (IF s.needs THEN Input("submit",{2}) ELSE {})  \* src: func enqueue(_ id: UUID) { (Journal.swift)
    \cup Input("cancel",1..2)  \* src: func cancel(_ id: UUID? = nil) { (Journal.swift)
    \cup Input("success",s.pending) \cup Input("invalid",s.pending)  \* src: try updated.accept(transcript) (Journal.swift)
    \cup Input("writeError",s.pending) \cup Input("noSpeech",s.pending)  \* src: clearPending(id) (Journal.swift)

Files == <<1,2,3>>  \* synth: map fresh UUIDs and filenames to A, B, C by selection order
Batch == [kind |-> "batch", phase |-> "idle", selected |-> <<>>, remaining |-> <<>>, failures |-> <<>>,  \* src: var selected: [ImportBatch.Item] = [] (Journal.swift)
          receipt |-> <<>>, saved |-> <<>>, opened |-> <<>>, jobs |-> <<>>, pending |-> <<>>]  \* synth: order from earliest to latest, jobs are active then queued
BatchInputs(s) ==  \* synth: observation points inside a main actor turn cannot accept unrelated commands
    CASE s.phase = "idle" -> Buttons({"select","emptyList"})  \* src: guard !urls.isEmpty, !preparing, recording == nil, path.isEmpty else { return } (Journal.swift)
      [] s.phase = "checking" -> Buttons({"inspect","stopSelection"})  \* src: guard !Task.isCancelled, !cancelImports else { return } (Journal.swift)
      [] s.phase = "prepared" -> Buttons({"receipt","refuseReceipt"})  \* src: try batch.persist() (Journal.swift)
      [] s.phase = "copy" -> Buttons({"materialize","badFile","storage"})  \* src: try item.materialize(from: source, automatic: automatic) (Journal.swift)
      [] s.phase = "indexed" -> Buttons({"enroll"})  \* src: open(entry, openEditor: batch.total == 1) (Journal.swift)
      [] s.phase = "checkpoint" -> Buttons(IF s.remaining = <<>> THEN {"closeBatch","refuseCheckpoint"} ELSE {"checkpoint","pauseAfter","refuseCheckpoint"})  \* src: guard !batch.remaining.isEmpty else { break } (Journal.swift)
      [] s.phase = "paused" -> Buttons({"resumeBatch","replaceBatch","reloadBatch","reloadDenied","dismissBatch","dismissDenied"})  \* src: guard let batch = interruptedBatch, !preparing, recording == nil, path.isEmpty else { return } (Journal.swift)
      [] OTHER -> Buttons({"readBatch"})  \* src: entries = try Entry.load { skipped = true } (Journal.swift)
Reopen(s,blocked) ==  \* src: interruptedBatch = try ImportBatch.load(notes: &entries, automatic: automatic) (Journal.swift)
    LET ids == {s.saved[i]: i \in DOMAIN s.saved}  \* src: var committed = Set(notes.map(\.id)) (ImportBatch.swift)
        left == SelectSeq(s.receipt[1], LAMBDA id: id \notin ids)  \* src: batch.remaining.removeAll { committed.contains($0.id) } (ImportBatch.swift)
        errors == s.receipt[2]  \* src: guard var batch = try read() else { return nil } (ImportBatch.swift)
        done == left = <<>> /\ errors = <<>>  \* src: if batch.remaining.isEmpty && batch.failures.isEmpty { (ImportBatch.swift)
    IN [s EXCEPT !.phase = IF done /\ ~blocked THEN "done" ELSE "paused", !.remaining = left, !.failures = errors,  \* src: try batch.forget() (ImportBatch.swift)
                 !.receipt = IF blocked THEN s.receipt ELSE IF done THEN <<>> ELSE <<left,errors>>,  \* src: if batch.remaining.count != previous { try batch.persist() } (ImportBatch.swift)
                 !.opened = s.saved, !.jobs = s.pending]  \* src: for entry in entries.reversed() where entry.pendingTranscription == true && entry.transcript.isEmpty { (Journal.swift)
BatchStep(s,k) ==  \* synth: one selected batch, with optional refusal and resume
    CASE k = "select" -> [s EXCEPT !.phase = "checking"]  \* src: checkingFiles = (selected.count + 1, urls.count) (Journal.swift)
      [] k = "inspect" ->  \* src: selected.append(item) (Journal.swift)
          LET more == Append(s.selected,Files[Len(s.selected)+1])  \* src: for url in urls { (Journal.swift)
          IN [s EXCEPT !.selected = more, !.phase = IF more = Files THEN "prepared" ELSE "checking"]  \* src: let batch = ImportBatch(items: selected) (Journal.swift)
      [] k \in {"stopSelection","refuseReceipt"} -> Batch  \* src: defer { checkingFiles = nil; preparingFile = nil } (Journal.swift)
      [] k = "receipt" -> [s EXCEPT !.phase = "copy", !.remaining = s.selected,  \* src: remaining = items (ImportBatch.swift)
                                    !.receipt = <<s.selected,<<>>>>]  \* src: try batch.persist() (Journal.swift)
      [] k = "materialize" -> [s EXCEPT !.phase = "indexed", !.saved = Append(@,Head(s.remaining)),  \* src: do { try item.save() } (ImportBatch.swift)
                                        !.pending = Append(@,Head(s.remaining))]  \* src: item.pendingTranscription = automatic ? true : nil (ImportBatch.swift)
      [] k = "enroll" -> [s EXCEPT !.phase = "checkpoint", !.remaining = Tail(@),  \* src: batch.complete(item, saved: true) (Journal.swift)
                                    !.opened = Append(@,Head(s.remaining)),  \* src: entries.insert(entry, at: 0) (Journal.swift)
                                    !.jobs = Append(@,Head(s.remaining))]  \* src: if automatic && canTranscribe { enqueue(entry.id) } (Journal.swift)
      [] k = "badFile" -> [s EXCEPT !.phase = "checkpoint", !.remaining = Tail(@),  \* src: batch.complete(item, saved: false) (Journal.swift)
                                     !.failures = Append(@,Head(s.remaining))]  \* src: if !saved { failures.append(item.filename) } (ImportBatch.swift)
      [] k = "checkpoint" -> [s EXCEPT !.phase = "copy", !.receipt = <<s.remaining,s.failures>>]  \* src: try batch.persist() (Journal.swift)
      [] k \in {"storage","refuseCheckpoint"} -> [s EXCEPT !.phase = "paused"]  \* src: interruptedBatch = batch (Journal.swift)
      [] k = "resumeBatch" -> [s EXCEPT !.phase = IF s.remaining = <<>> THEN "checkpoint" ELSE "copy"]  \* src: await runBatch(batch, originals: nil) (Journal.swift)
      [] k = "pauseAfter" -> [s EXCEPT !.phase = "paused", !.receipt = <<s.remaining,s.failures>>]  \* src: guard !cancelImports, !Task.isCancelled else { (Journal.swift)
      [] k = "dismissDenied" -> s  \* src: message = "Couldn’t remove the unfinished import. Try again after unlocking your phone." (Journal.swift)
      [] k = "dismissBatch" -> [s EXCEPT !.phase = "dismissed", !.remaining = <<>>, !.failures = <<>>, !.receipt = <<>>]  \* src: try await Task.detached(priority: .userInitiated) { try batch.forget() }.value (Journal.swift)
      [] k = "reloadDenied" -> Reopen(s,TRUE)  \* src: return batch (ImportBatch.swift)
      [] k = "reloadBatch" -> Reopen(s,FALSE)  \* src: interruptedBatch = try ImportBatch.load(notes: &entries, automatic: automatic) (Journal.swift)
      [] k = "closeBatch" -> [s EXCEPT !.phase = "done", !.receipt = <<>>]  \* src: try batch.forget() (Journal.swift)
      [] OTHER -> s  \* synth: idle empty selection, blocked replacement, read after completion

Recovery == [kind |-> "recovery", phase |-> "ready", queued |-> FALSE, stored |-> FALSE,  \* synth: one prior voice slot, fresh process, no previous worker
             idle |-> TRUE, notice |-> FALSE]  \* synth: idle means no attempt to start the recorder
Conditions == {"valid","torn","manualOnly","typed","saveBlocked","readBlocked","zero","zeroBlocked",  \* synth: concrete file, session, mode and write outcomes
               "missing","written","badHeader","foreign","mine"}  \* synth: written is a zero-byte slot with a user memo
Revisit(s,k) ==  \* src: private func resumeInterruptedTakes() { (Journal.swift)
    CASE k \in {"missing","zero"} -> [s EXCEPT !.phase = "removed"]  \* src: entries.remove(at: index) (Journal.swift)
      [] k \in {"mine","foreign","written","badHeader","zeroBlocked","readBlocked","saveBlocked"}  \* src: guard let session = item.recordingSession, session != RecordingFile.session, (Journal.swift)
         -> [s EXCEPT !.phase = "kept"]  \* synth: same on-disk entry, no new worker. Failed saves never publish a new slot.
      [] OTHER -> LET enroll == k \in {"valid","torn"}  \* src: if automatic && item.transcript.isEmpty { item.pendingTranscription = true } (Journal.swift)
                  IN [s EXCEPT !.phase = "saved", !.stored = enroll,  \* src: entries[index] = item (Journal.swift)
                               !.queued = enroll, !.notice = TRUE]  \* src: enqueue(entry.id) (Journal.swift)
Results == [kind |-> "results", body |-> <<0,0,0>>, pending |-> Files, jobs |-> Files,  \* synth: three playable inputs after Batch enrollment, replies still suspended
            errors |-> <<>>, combined |-> <<>>]  \* synth: each success has the fixture text 10 plus its request number
Complete(s,k) ==  \* src: private func finish(_ id: UUID, token: UUID, original: String, result: Result<OfflineTranscript, Error>) { (Journal.swift)
    IF s.jobs = <<>> THEN  \* synth: combine after the queue drains on this schedule
        LET order == IF k = "reverse" THEN <<3,2,1>> ELSE Files  \* synth: tap sequence from a fresh sheet
            picked == SelectSeq(order,LAMBDA i: s.body[i] # 0)  \* src: for entry in entries where entry.hasText && offsets[entry.id] == nil { (TranscriptSelection.swift)
        IN [s EXCEPT !.combined = IF Len(picked) >= 2 THEN picked ELSE <<>>]  \* synth: empty means no combined export
    ELSE LET id == Head(s.jobs)  \* src: guard id == recognizing, token == attempt else { return } (Journal.swift)
             next == [s EXCEPT !.pending = Tail(@), !.jobs = Tail(@)]  \* src: advance() (Journal.swift)
         IN IF k = "silent" THEN [next EXCEPT !.errors = Append(@,id)]  \* src: clearPending(id) (Journal.swift)
            ELSE [next EXCEPT !.body[id] = 10+id]  \* synth: the injected decoder returns the cue text for this exact request

Init == v \in {Capture, Jobs, Automatic, Batch, Recovery, Results} /\ event = <<"init",0>>  \* synth: distinct starts, no cross product
Choices(s) == CASE s.kind = "capture" -> CaptureInputs(s)  \* synth: projected control domains
                [] s.kind = "auto" -> AutoInputs(s)  \* synth: automatic first attempt
                [] s.kind = "batch" -> BatchInputs(s)  \* synth: receipt and handoff
                [] s.kind = "recovery" -> Buttons(IF s.phase = "ready" THEN Conditions ELSE {"readTake"})  \* synth: one cold start per trace
                [] s.kind = "results" -> Buttons(IF s.jobs = <<>> THEN {"forward","reverse"} ELSE {"heard","silent"})  \* synth: one reply or two possible combined selections
                [] OTHER -> JobInputs(s)  \* synth: manual replacements
Step(e) == event' = e  \* synth: record the actual parameter alongside the result
        /\ v' = CASE v.kind = "capture" -> RecordStep(v,e[1],e[2])  \* synth: one recording command
                  [] v.kind = "batch" -> BatchStep(v,e[1])  \* synth: one import observation
                  [] v.kind = "recovery" -> IF e[1] = "readTake" THEN v ELSE Revisit(v,e[1])  \* synth: one launch, then read
                  [] v.kind = "results" -> Complete(v,e[1])  \* synth: complete one worker or choose a combined export
                  [] OTHER -> JobStep(v,e[1],e[2])  \* synth: one job turn
Next == \E e \in Choices(v) : Step(e)  \* synth: all possible unblocked actions
Deadline == Next /\ event' = <<"deadline",0>>  \* src: resolve(capture, timedOut: true) (Journal.swift:266)
Spec == Init /\ [][Next]_vars /\ WF_vars(Deadline)  \* synth: assumes a still-running process services its one-second task
====  \* synth: end
