"""Synthetic voice notes and scheduling inputs. Neither a microphone nor speech service runs."""
import wave

NAME = "Journal"


def prepare(owner, tmp):
    # Keep production control flow and async boundaries. Synchronous observers in a temporary
    # copy read locals that disappear after each turn. Fail if a hook moves or becomes ambiguous.
    copy = tmp / "Journal.swift"
    source = (owner / "Journal.swift").read_text()
    for anchor, observation, before in [
        ("preparingFile = task", "checking(self, selected)", False),
        ("let batch = ImportBatch(items: selected)", "prepared(self, batch)", False),
        ("while let item = batch.remaining.first {", "resumingEmpty(self, batch)", True),
        ("importing = (index + 1, batch.total)", "copying(self, batch)", False),
        ("batch.complete(item, saved: true)", "indexed(self, batch)", True),
        ("guard !batch.remaining.isEmpty else { break }", "handled(self, batch, item)", True),
    ]:
        if source.count(anchor) != 1:
            raise RuntimeError("Review Journal batch observation at " + anchor)
        hook = "BatchTrace.current?." + observation
        source = source.replace(anchor, "\n".join([hook, anchor] if before else [anchor, hook]))
    copy.write_text(source + """
extension Journal {
    var observedJob: Task<Void, Never>? { job }
    var observedAttempt: UUID { attempt }
    var observedRequest: Bool { pendingStart }
}
""")
    tests = owner.parent / "Tests"
    sources = [copy, tests / "RecordingDouble.swift", owner / "Entry.swift", owner / "RecordingFile.swift", owner / "ImportBatch.swift", owner / "TextTools.swift",
               owner / "TranscriptFormat.swift", owner / "TranscriptSelection.swift", *sorted((owner / "Offline").glob("*.swift"))]
    # New microphone takes use 16 kHz mono PCM. No input device is used.
    fixture = tmp / "silence.wav"
    with wave.open(str(fixture), "wb") as stream:
        stream.setparams((1, 2, 16_000, 0, "NONE", "not compressed"))
        stream.writeframes(bytes(20 * 16_000 * 2))
    return sources, ["-DuoDemo", fixture], {"Journal.swift", "Entry.swift", "ImportBatch.swift"}


def generate(rng, count):
    edges = {
        "Names stay private through a failed replacement and a queued edit":
            "named submit1 note1 submit2 writeError1 success2",
        "The committed transcript drops labels attached to earlier words":
            "named submit2 submit1 success1 success2 note0 retry1",
        "Continue a paused import after destination storage recovers":
            "temporaryStorage submit1 note0 submit2 success1 success2",
        "Correct a saved note after its import receipt lags the JSON":
            "droppedReceipt submit2 note1 submit1 success1 success2",
        "Complete verified audio after an interrupted metadata write":
            "recoveredAudio submit1 edit1 submit2 success1 success2",
        "Dismiss an unfinished selection and start a fresh batch":
            "dismissed submit1 cancel1 submit2 success2 success1",
        "Timed correction from a good, damaged, good import":
            "imported submit1 note1 submit2 success1 success2",
        "Saved correction survives a failed recognition then a retry":
            "imported submit1 writeError1 submit1 note0 success2",
        "Unreadable optional cues survive cancellation and a failed retry":
            "damaged submit1 cancel1 submit1 success1 writeError2",
        "Mismatched timed text cannot replace the saved body":
            "mismatched submit1 submit2 note0 writeError1 retry1 success2",
        "Undo timing conflict leaves valid captions usable before editing":
            "timingConflict submit1 edit1 invalid1 submit1 success2",
        "Interrupted, acknowledge, restart and receive obsolete delegate":
            "capture record permission1 call2 repeat ok blocked back record permission1 oldDelegate stop2",
        "Permission arrives after background": "capture record interruptStart permission1 record permission0",
        "No space before recording": "capture record permission2",
        "Pause remains off through call": "capture record permission1 toggle call2 ok back",
        "Pause, resume, interrupt": "capture record permission1 toggle toggle call2 ok back",
        "No restart after permission is withdrawn":
            "capture record permission1 call2 ok back record interruptStart permission1",
        "Finish before delayed payload":
            "capture record permission1 call1 finish blocked repeat late finish ok back",
        "Header finishes after Back":
            "capture record permission1 call1 deadline ok back late record permission1 oldDelegate stop2",
        "Header finishes during next recording":
            "capture record permission1 call1 deadline ok back record permission1 late oldDelegate stop2",
        "Final bytes after empty stop": "capture record permission1 call0 late finish ok",
        "Unfinished file becomes playable in notice": "capture record permission1 call1 deadline late ok",
        "Empty take settles without phantom note": "capture record permission1 call0 repeat deadline ok",
        "Cleanup refusal leaves a zero-byte row until manual deletion":
            "capture record permission1 call0 cleanupError repeat ok deleteEmpty record permission1 stop2",
        "Cleanup warning can be dismissed before recording again":
            "capture record permission1 call0 cleanupError ok record permission1 oldDelegate stop2",
        "Manual request before playback of a warned clip":
            "manualCapture record permission1 call1 deadline ok manual back record permission1 late stop2",
        "Manual request after delayed playback becomes available":
            "capture record permission1 call1 deadline late ok manual",
        "Cancel while the old pending flag is read-only":
            "auto submit2 note0 cancelBlocked1 success1 retry1 success2",
        "No speech while the old pending flag is read-only":
            "auto submit2 note0 noSpeechBlocked1 retry0 success2 retry1",
        "Invalid result while the old pending flag is read-only":
            "auto invalidBlocked1 retry1",
        "Failed automatic attempt flushes dirty memo and advances B":
            "auto submit2 note0 noSpeech1 success2",
        "Cancel saves the dirty memo and ignores the withdrawn response":
            "auto note0 cancel1 success1",
        "Cancel A with B queued then deliver an old failure":
            "auto submit2 note0 cancel1 noSpeech1 invalid2",
        "A rejected result cannot clear pending on a full volume":
            "auto submit2 note0 writeError1 retry0 retry1 writeError2",
        "Invalid automatic timing persists latest memo without publishing":
            "auto submit2 note0 invalid1 noSpeech2",
        "Automatic success keeps the latest memo and clears pending":
            "auto submit2 cancel2 note1 submit2 note0 success1 success2",
        "Select A B C and keep A and C after B fails":
            "batch 101 none direct",
        "All three imports enroll in order":
            "batch 111 none direct",
        "All three files fail without creating notes":
            "batch 000 none direct",
        "Selection canceled during second file":
            "batch 101 stop2 direct",
        "Initial receipt refused before any copy":
            "batch 101 receipt direct",
        "Destination refuses B then continues from its original identity":
            "batch 111 storage2 direct",
        "A committed before its receipt checkpoint survives reload":
            "batch 101 checkpoint1 reload",
        "An uncommitted B failure is retried from the previous receipt":
            "batch 101 checkpoint2 reload",
        "A failed checkpoint preserves the live suffix for immediate resume":
            "batch 101 checkpoint2 direct",
        "Failed receipt removal can finish on Continue":
            "batch 101 checkpoint3 direct",
        "Reload closes a stale receipt after every successful import":
            "batch 111 checkpoint3 reload",
        "Reload keeps the last failed filename after C was committed":
            "batch 101 checkpoint3 reload",
        "Retry wins against older success": "jobs submit1 cancel1 submit1 success1 success2",
        "Older success after current success": "jobs submit1 cancel1 submit1 success2 success1",
        "Edit wins while second note advances": "jobs submit1 submit2 edit1 success1 note1 success2",
        "Owner reverses an edit": "jobs submit1 edit1 edit1 success1",
        "Worker after deletion": "jobs submit1 submit2 delete1 success2 success1 submit1",
        "Delete without disk permission": "jobs submit1 delete0 success1 delete1",
        "Editing a failed replacement clears that note's failure only":
            "jobs submit1 submit2 writeError1 invalid2 edit1",
        "New memo stays with published text": "jobs submit1 note1 success1",
        "Prior edits survive failed recognition write": "jobs edit1 submit1 note0 writeError1 retry1",
        "Edits outlast retry failures": "jobs submit1 edit0 success1 retry0 note0 retry1",
        "Malformed timing leaves text and queue intact": "jobs submit1 submit2 invalid1 success2",
        "Canceled in queue": "jobs submit2 submit1 cancel1 success1 submit1 writeError2",
        "Repeated jobs coalesce": "jobs submit1 submit1 submit2 submit2 cancel1 invalid1 success2",
        "Late error after successful retry": "jobs submit1 cancel1 submit1 success2 writeError1",
        "Deletion removes dirty metadata": "jobs submit1 edit0 delete1 invalid1",
        "Note-only edit outlasts disk refusal": "jobs submit1 note0 success1",
    }
    edges.update({
        "Pause in the first detached copy then continue on this launch": "batch 111 pause direct",
        "Pause retains the finished first note for the next launch": "batch 111 pause reload",
        "Deny cold checkpoint after A then replace and resume": "batch 111 checkpoint1 locked",
        "Deny removal after C and retry closing": "batch 111 checkpoint3 locked",
        "Keep remaining work when Dismiss fails then close it": "batch 111 storage2 dismiss",
        "Dismiss a paused batch after a failed B": "batch 101 checkpoint2 dismiss",
    })
    for option in ("torn", "valid", "saveBlocked", "zero", "missing", "zeroBlocked", "written", "mine",
                   "foreign", "badHeader", "readBlocked", "typed", "manualOnly"):
        edges["Cold reservation " + option] = "recovery " + option
    for mask in range(8):
        sequence = ["heard" if mask & (1 << bit) else "silent" for bit in range(3)]
        for order in ["forward", "reverse"]:
            edges[f"Three replies {mask} {order}"] = " ".join(["results"] + sequence + [order])
    edges = {label: value.split() for label, value in edges.items()}
    generated = []
    while len(generated) < count:
        if rng.randrange(6) == 0:
            # Independent media validity, failing stage and checkpoint recovery path.
            mask = format(rng.randrange(8), "03b")
            fault = rng.choice(["storage", "checkpoint"]) + str(rng.randint(1, 3))
            seq = ["batch", mask, fault, rng.choice(["direct", "reload"])]
            if seq not in generated and seq not in edges.values():
                generated.append(seq)
            continue
        # Randomize the two target UUIDs, cancellation point, callback order and I/O outcomes.
        target = rng.choice([1, 2])
        other = 3 - target
        seq = ["jobs", f"submit{target}"]
        if rng.choice([False, True]):
            seq += [f"submit{target}"]
        if rng.randrange(3):
            seq += [rng.choice(["note1", "note0"])]
        queued = rng.choice([True, False])
        if queued:
            seq += [f"submit{other}"]
        step = rng.choice(["cancel", "edit", "finish"])
        early = step == "finish"
        reply = lambda i: rng.choice(["success", "writeError", "invalid"]) + str(i)
        if early:
            seq += [reply(1)]
        elif step == "edit" and target == 1:
            seq += [rng.choice(["edit0", "edit1"])]
        else:
            seq += [f"cancel{target}"]
        if not queued:
            seq += [f"submit{rng.choice([1, 2])}"]
        if rng.randrange(3):
            seq += [rng.choice(["edit1", "edit0", "note0", "note1", "delete1", "delete0", "cancel2", "cancel1"])]
        replies = [reply(2)] if early else [reply(1), reply(2)]
        rng.shuffle(replies)
        seq += replies
        if seq not in generated and not any(seq[1:] == edge[1:] for edge in edges.values()):
            generated.append(seq)
    return edges, generated
