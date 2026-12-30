---- MODULE JournalSpots ----
EXTENDS MCJournal

\* Each wrong twin keeps the same trigger. The checker must find the indicated history.
Audio == v.kind = "capture"
Worker == v.kind = "jobs"
FirstAttempt == v.kind = "auto"
Importing == v.kind = "batch"
AfterCall == Audio /\ event = <<"call",2>>
TakeKept == v.phase = "saved" /\ v.mic = 0 /\ v.index = {1} /\ v.notes = {1} /\ v.jobs = {1}
Delayed == Audio /\ v.phase = "second" /\ event[1] = "late"
LateKept == v.bytes = 2 /\ v.index = {1,2} /\ v.notes = {1} /\ v.mic = 2 /\ ~v.automatic
EmptyStop == Audio /\ v.phase = "empty"
NoPhantom == v.index = {} /\ v.mic = 0 /\ v.path = 0 /\ v.notes = {}
CleanupBlocked == Audio /\ event[1] = "cleanupError"
Deletable == v.phase = "cleanup" /\ v.notes = {1} /\ v.index = {1} /\ v.path = 0 /\ v.mic = 0 /\ v.jobs = {}
CleanupRetried == Audio /\ event[1] = "deleteEmpty"
ManualBeforePlayback == Audio /\ event[1] = "manual" /\ v.bytes = 1
ExplicitRequest == v.jobs = {1} /\ ~v.automatic /\ v.path = 1 /\ v.mic = 0
RetryRace == Worker /\ v.sent = <<1,1>> /\ v.active = 2 /\ event = <<"success",1>>
NewJobOwns == v.pending = {2} /\ v.live[1] = v.original /\ v.live[1] # 11 /\ v.disk[1] # 11
HandedOff == Worker /\ v.sent = <<1,2>> /\ event = <<"edit",1>> /\ v.pending = {1,2} /\ v.active = 2
Edited == v.live[1] = v.disk[1] /\ v.live[1] \in {1,3} /\ v.live[2] = 2 /\ v.queued = 0
Deleted == Worker /\ v.sent = <<1>> /\ v.live[1] = 0 /\ event = <<"success",1>>
Absent == v.disk[1] = 0 /\ v.live[3] = 0 /\ v.active = 0 /\ v.failed = {} /\ ~v.dirty
SaveFailed == Worker /\ v.sent = <<1>> /\ event = <<"writeError",1>> /\ 1 \in v.failed
TextKept == v.active = 0 /\ v.live[1] \in {1,3} /\ v.disk[1] \in {1,3}
\* A private memo may still be unsaved when a write fails. Its transcript can also be dirty.
Reopened == Worker /\ event = <<"retry",1>> /\ v.live[1] = 3
Latest == ~v.dirty /\ v.disk = v.live /\ DefaultText(v) = <<3,v.live[2]>>
CurrentReply == Worker /\ v.sent = <<1,1>> /\ event = <<"success",2>> /\ v.live[1] = 12
NewText == v.disk[1] = 12 /\ v.active = 0 /\ v.disk[3] = v.live[3] /\ 1 \notin v.failed
Launched == FirstAttempt /\ event[1] = "init"
PendingA == v.needs /\ v.stored /\ v.live = <<4,2,1>> /\ v.disk = v.live /\ v.active = 1 /\ v.sent = <<1>>
AutomaticFailed == FirstAttempt /\ event = <<"noSpeech",1>> /\ 1 \in v.failed /\ v.active = 2 /\ v.live[3] = 2
SavedWhileAdvancing == ~v.dirty /\ ~v.needs /\ ~v.stored /\ v.disk = <<4,2,2>> /\ v.pending = {2} /\ v.sent = <<1,2>>
PendingWriteRefused == FirstAttempt /\ event = <<"writeError",1>> /\ 1 \in v.failed
RetryNeeded == ~v.needs /\ v.stored /\ v.dirty /\ v.disk[1] = 4
SelectionSaved == Importing /\ event[1] = "receipt"
AllThreePending == v.selected = <<1,2,3>> /\ v.receipt = <<<<1,2,3>>,<<>>>> /\ v.saved = <<>> /\ v.jobs = <<>>
MiddleFailed == Importing /\ event[1] = "badFile" /\ v.saved = <<1>> /\ v.failures = <<2>>
ContinueWithC == v.phase = "checkpoint" /\ v.remaining = <<3>> /\ v.jobs = <<1>> /\ v.pending = <<1>>
ReadyForC == Importing /\ event[1] = "checkpoint" /\ v.saved = <<1>> /\ v.failures = <<2>>
ReceiptKeepsC == v.receipt = <<<<3>>,<<2>>>> /\ v.phase = "copy" /\ v.remaining = <<3>>
SavedC == Importing /\ event[1] = "materialize" /\ v.saved = <<1,3>> /\ v.failures = <<2>>
PendingBeforeOffer == v.pending = <<1,3>> /\ v.opened = <<1>> /\ v.jobs = <<1>> /\ v.remaining = <<3>>
OfferedC == Importing /\ event[1] = "enroll" /\ v.saved = <<1,3>> /\ v.failures = <<2>>
BothQueued == v.jobs = <<1,3>> /\ v.opened = <<1,3>> /\ v.remaining = <<>>
MixedDone == Importing /\ v.phase = "done" /\ v.failures = <<2>>
BothKept == Members(v.saved) = {1,3} /\ v.jobs = v.saved /\ v.receipt = <<>> /\ v.remaining = <<>>
StaleReceipt == Importing /\ event[1] = "refuseCheckpoint" /\ v.saved = <<1>> /\ v.remaining = <<2,3>>
SavedAheadOfReceipt == v.phase = "paused" /\ v.receipt = <<<<1,2,3>>,<<>>>> /\ v.jobs = <<1>>
Reconciled == Importing /\ event[1] = "reloadBatch" /\ v.saved = <<1>> /\ v.failures = <<>>
ReopenSkipsA == v.receipt = <<<<2,3>>,<<>>>> /\ v.remaining = <<2,3>> /\ v.jobs = <<1>>
StorageRefusal == Importing /\ event[1] = "storage" /\ v.remaining = <<2,3>> /\ v.saved = <<1>>
KeepBForRetry == v.phase = "paused" /\ v.failures = <<>> /\ v.jobs = <<1>>

RefusedOpen == Importing /\ event[1] = "reloadDenied" /\ v.saved = <<1>>
               /\ v.receipt = <<<<1,2,3>>,<<>>>>
ContinueLater == v.remaining = <<2,3>> /\ v.phase = "paused" /\ v.jobs = <<1>>
AfterFirst == Importing /\ event[1] = "pauseAfter" /\ v.saved = <<1>> /\ v.remaining = <<2,3>>
PausedOnce == v.phase = "paused" /\ v.jobs = <<1>> /\ v.receipt = <<<<2,3>>,<<>>>>
RefusedClose == Importing /\ event[1] = "dismissDenied" /\ v.saved = <<1>> /\ v.remaining = <<2,3>>
StillOffered == v.phase = "paused" /\ v.receipt # <<>> /\ v.jobs = <<1>>
ClosedWithA == Importing /\ event[1] = "dismissBatch" /\ v.saved = <<1>>
OnlyA == v.phase = "dismissed" /\ v.opened = <<1>> /\ v.pending = <<1>> /\ v.jobs = <<1>> /\ v.receipt = <<>>
ColdAudio == v.kind = "recovery"
AfterTorn == ColdAudio /\ event[1] = "torn"
Repaired == v.phase = "saved" /\ v.idle /\ v.stored /\ v.queued /\ v.notice
AfterRefusedRepair == ColdAudio /\ event[1] = "saveBlocked"
StillReserved == v.phase = "kept" /\ v.idle /\ ~v.stored /\ ~v.queued /\ ~v.notice
EmptyMemo == ColdAudio /\ event[1] = "written"
EditedAudio == ColdAudio /\ event[1] = "typed"
NoOverwrite == v.phase = "saved" /\ v.notice /\ ~v.queued /\ ~v.stored /\ v.idle
Answers == v.kind = "results"
SilentB == Answers /\ event[1] = "silent" /\ v.errors = <<2>>
AfterSilence == v.jobs = <<3>> /\ v.pending = <<3>> /\ v.body = <<11,0,0>>
Reversed == Answers /\ event[1] = "reverse" /\ v.errors = <<2>>
OnlyCA == v.body = <<11,0,13>> /\ v.jobs = <<>> /\ v.combined = <<3,1>>
DeniedColdSpot == RefusedOpen => ContinueLater
UserPausedSpot == AfterFirst => PausedOnce
DismissDeniedSpot == RefusedClose => StillOffered
DismissedSpot == ClosedWithA => OnlyA
TornSpot == AfterTorn => Repaired
RefusedWriteSpot == AfterRefusedRepair => StillReserved
MemoSpot == EmptyMemo => StillReserved
TypedSpot == EditedAudio => NoOverwrite
SilentBSpot == SilentB => AfterSilence
CombinedSpot == Reversed => OnlyCA
CallSpot == AfterCall => TakeKept
LateSpot == Delayed => LateKept
EmptySpot == EmptyStop => NoPhantom
CleanupSpot == CleanupBlocked => Deletable
RemovedSpot == CleanupRetried => NoPhantom
ManualSpot == ManualBeforePlayback => ExplicitRequest
RetrySpot == RetryRace => NewJobOwns
EditSpot == HandedOff => Edited
DeleteSpot == Deleted => Absent
ErrorSpot == SaveFailed => TextKept
DiskSpot == Reopened => Latest
AcceptSpot == CurrentReply => NewText
StartupSpot == Launched => PendingA
AutomaticSpot == AutomaticFailed => SavedWhileAdvancing
FlagSpot == PendingWriteRefused => RetryNeeded
SelectionSpot == SelectionSaved => AllThreePending
FailureSpot == MiddleFailed => ContinueWithC
CheckpointSpot == ReadyForC => ReceiptKeepsC
PendingSpot == SavedC => PendingBeforeOffer
OfferSpot == OfferedC => BothQueued
MixedSpot == MixedDone => BothKept
RefusalSpot == StaleReceipt => SavedAheadOfReceipt
ReopenSpot == Reconciled => ReopenSkipsA
StorageSpot == StorageRefusal => KeepBForRetry

\* Off-path controls exercise the contract itself against intentionally wrong answers.
Refutations ==
    LET first == [Capture EXCEPT !.phase = "live", !.index = {1}, !.mic = 1]
        stopped == [Capture EXCEPT !.phase = "saved", !.index = {1}, !.notes = {1}, !.jobs = {1}, !.bytes = 2, !.automatic = TRUE]
        a == [Jobs EXCEPT !.sent = <<1,1>>, !.pending = {1,2}, !.active = 2, !.original = 1]
        late == [a EXCEPT !.pending = {2}]
        failed == [a EXCEPT !.pending = {1}, !.active = 0, !.original = 0, !.failed = {1}]
    IN /\ Transition(first,stopped,<<"call",2>>)
       /\ ~Transition(first,[stopped EXCEPT !.mic = 1],<<"call",2>>)
       /\ ~Transition(first,[stopped EXCEPT !.notes = {}],<<"call",2>>)
       /\ ~Transition(first,[stopped EXCEPT !.jobs = {}],<<"call",2>>)
       /\ Transition(a,late,<<"success",1>>)
       /\ ~Transition(a,[late EXCEPT !.live[1] = 11],<<"success",1>>)
       /\ ~Transition(a,[late EXCEPT !.active = 0],<<"success",1>>)
       /\ Transition(a,failed,<<"writeError",2>>)
       /\ ~Transition(a,[failed EXCEPT !.disk[1] = 12],<<"writeError",2>>)
       /\ ~Transition(a,[failed EXCEPT !.live[3] = 0],<<"writeError",2>>)
       /\ ~Ledger(Jobs,<<1,2,1>>)
\* Concrete, deliberately invalid post-states. Check each promise on its own so a different
\* invariant cannot conceal a missing clause. No case removes behavior from the main search.
CaptureBoundaries ==
    LET first == [Capture EXCEPT !.phase = "live", !.mic = 1, !.index = {1}]
        kept == [Capture EXCEPT !.phase = "saved", !.index = {1}, !.notes = {1}, !.bytes = 2, !.jobs = {1}, !.automatic = TRUE]
        header == [kept EXCEPT !.phase = "warning", !.jobs = {}, !.bytes = 1, !.automatic = FALSE]
        cleanup == [Capture EXCEPT !.phase = "cleanup", !.notes = {1}, !.index = {1}]
        waiting == [Capture EXCEPT !.phase = "wait", !.index = {1}]
        deletable == [cleanup EXCEPT !.phase = "back"]
        warned == [header EXCEPT !.phase = "edit", !.path = 1]
        editing == [kept EXCEPT !.phase = "edit", !.path = 1]
        badTypes == {[Capture EXCEPT !.phase = "other"], [Capture EXCEPT !.mic = 3],
                     [Capture EXCEPT !.bytes = 3], [Capture EXCEPT !.path = 3],
                     [Capture EXCEPT !.index = {3}], [Capture EXCEPT !.jobs = {1}],
                     [Capture EXCEPT !.notes = {1}], [Capture EXCEPT !.automatic = TRUE]}
        wrongUI == {[first EXCEPT !.index = {}], [first EXCEPT !.mic = 0],
                    [editing EXCEPT !.path = 0], [editing EXCEPT !.notes = {}],
                    [kept EXCEPT !.jobs = {}], [kept EXCEPT !.bytes = 1], [kept EXCEPT !.automatic = FALSE],
                    [header EXCEPT !.bytes = 0, !.notes = {1}], [header EXCEPT !.jobs = {1}],
                    [header EXCEPT !.notes = {}], [header EXCEPT !.bytes = 0],
                    [Capture EXCEPT !.phase = "empty", !.index = {1}],
                    [cleanup EXCEPT !.notes = {}], [cleanup EXCEPT !.index = {}, !.notes = {}],
                    [cleanup EXCEPT !.phase = "back", !.jobs = {1}],
                    [Capture EXCEPT !.bytes = 0, !.notes = {1}],
                    [Capture EXCEPT !.notes = {2}]}
    IN /\ (\A s \in badTypes: ~CaptureType(s))
       /\ (\A s \in wrongUI: ~Quiet(s))
       /\ Recoverable(header) /\ Recoverable([header EXCEPT !.bytes = 2])
       /\ ~Recoverable([header EXCEPT !.bytes = 0])
       /\ ~Recoverable([header EXCEPT !.jobs = {1}])
       /\ ~Recoverable([header EXCEPT !.notes = {}])
       /\ ~Recoverable([header EXCEPT !.automatic = TRUE])
       /\ EmptyOutcome(cleanup)
       /\ ~EmptyOutcome([cleanup EXCEPT !.bytes = 1])
       /\ ~EmptyOutcome([cleanup EXCEPT !.path = 1])
       /\ ~EmptyOutcome([cleanup EXCEPT !.automatic = TRUE])
       /\ ~EmptyOutcome([cleanup EXCEPT !.jobs = {1}])
       /\ ~Consent(Capture,Capture,<<"record",0>>)
       /\ ~Consent(first,[first EXCEPT !.phase = "restart"],<<"record",0>>)
       /\ ~Consent(Capture,Capture,<<"backgroundStart",0>>)
       /\ ~Interruption(first,[kept EXCEPT !.path = 1],<<"call",2>>)
       /\ ~Interruption(first,[kept EXCEPT !.phase = "empty"],<<"call",2>>)
       /\ ~Interruption(first,[kept EXCEPT !.bytes = 1],<<"call",2>>)
       /\ ~Interruption(first,[kept EXCEPT !.automatic = FALSE],<<"call",2>>)
       /\ ~Interruption(waiting,[cleanup EXCEPT !.notes = {}],<<"cleanupError",0>>)
       /\ ~Interruption(deletable,deletable,<<"deleteEmpty",0>>)
       /\ ~Interruption(warned,warned,<<"manual",0>>)
       /\ ~Interruption(kept,[kept EXCEPT !.notes = {}],<<"repeat",0>>)
       /\ ~Interruption(kept,[kept EXCEPT !.jobs = {}],<<"repeat",0>>)
       /\ ~Interruption(header,[header EXCEPT !.bytes = 2, !.mic = 1],<<"late",0>>)
       /\ ~Interruption(first,[first EXCEPT !.mic = 0],<<"stop2",0>>)

JobBoundaries ==
    LET a == [Jobs EXCEPT !.active = 1, !.original = 1, !.sent = <<1>>, !.pending = {1}]
        deleted == [Jobs EXCEPT !.live = <<0,2,0>>, !.disk = <<0,2,0>>]
        badTypes == {[Jobs EXCEPT !.sent = <<1,1,1>>], [Jobs EXCEPT !.sent = <<3>>],
                     [Jobs EXCEPT !.pending = {1}], [Jobs EXCEPT !.active = 1],
                     [Jobs EXCEPT !.queued = 3], [Jobs EXCEPT !.failed = {3}],
                     [Jobs EXCEPT !.live[1] = 13], [Jobs EXCEPT !.disk[2] = 13],
                     [Jobs EXCEPT !.original = 13], [Jobs EXCEPT !.stored = TRUE], [Jobs EXCEPT !.needs = TRUE]}
        wrongLedger == {[Jobs EXCEPT !.queued = 1], [Jobs EXCEPT !.original = 1],
                        [a EXCEPT !.pending = {}], [a EXCEPT !.sent = <<1,2>>],
                        [a EXCEPT !.original = 3], [a EXCEPT !.queued = 1],
                        [deleted EXCEPT !.sent = <<1>>, !.active = 1, !.pending = {1}],
                        [deleted EXCEPT !.sent = <<2>>, !.active = 1, !.pending = {1}, !.original = 2, !.queued = 1],
                        [deleted EXCEPT !.failed = {1}], [deleted EXCEPT !.dirty = TRUE],
                        [Jobs EXCEPT !.disk[1] = 0, !.dirty = TRUE], [Jobs EXCEPT !.disk[2] = 4, !.dirty = TRUE],
                        [Jobs EXCEPT !.disk[2] = 0, !.live[2] = 0], [Jobs EXCEPT !.disk[3] = 2],
                        [Jobs EXCEPT !.stored = TRUE], [a EXCEPT !.stored = TRUE, !.needs = TRUE],
                        [Automatic EXCEPT !.active = 0, !.original = 0]}
    IN /\ (\A s \in badTypes: ~JobType(s,2))
       /\ JobType([Jobs EXCEPT !.original = 12],2)
       /\ (\A s \in wrongLedger: ~Ledger(s,SubSeq(s.live,1,2)))
       /\ Ledger([Jobs EXCEPT !.live[2] = 1, !.disk[2] = 1],<<1,1>>)
       /\ ~Scheduler(Jobs,[a EXCEPT !.queued = 1],<<"submit",1>>)
       /\ ~Scheduler(Jobs,[a EXCEPT !.sent = <<2>>],<<"submit",1>>)
       /\ ~Scheduler(Jobs,[a EXCEPT !.pending = {}],<<"submit",1>>)
       /\ ~Scheduler(Jobs,[a EXCEPT !.original = 0],<<"submit",1>>)
       /\ ~Text(Jobs,[Jobs EXCEPT !.live[1] = 3],<<"edit",0>>)
       /\ ~Text(Jobs,[Jobs EXCEPT !.dirty = TRUE, !.live[3] = 2],<<"edit",0>>)

AutomaticBoundaries ==
    LET a == [Automatic EXCEPT !.live[3] = 2, !.dirty = TRUE, !.queued = 2]
        b == [a EXCEPT !.needs = FALSE, !.stored = FALSE, !.disk = <<4,2,2>>, !.dirty = FALSE,
                      !.queued = 0, !.active = 2, !.original = 2, !.sent = <<1,2>>, !.pending = {1,2}]
        rejected == [b EXCEPT !.pending = {2}, !.failed = {1}]
        canceled == <<"cancel",1>>
        failure == <<"noSpeech",1>>
        denied == [b EXCEPT !.stored = TRUE, !.disk = a.disk, !.dirty = TRUE]
        failed == [rejected EXCEPT !.stored = TRUE, !.disk = a.disk, !.dirty = TRUE]
    IN /\ Transition(a,b,canceled)
       /\ Transition(a,rejected,failure)
       /\ Transition(a,denied,<<"cancelBlocked",1>>)
       /\ ~Transition(a,b,<<"cancelBlocked",1>>)
       /\ (\A k \in {"invalidBlocked","noSpeechBlocked"} :
            /\ Transition(a,failed,<<k,1>>)
            /\ ~Transition(a,rejected,<<k,1>>)
            /\ ~Transition(a,[failed EXCEPT !.dirty = FALSE],<<k,1>>))
       /\ ~Transition(a,[b EXCEPT !.stored = TRUE],canceled)
       /\ ~Transition(a,[b EXCEPT !.disk[3] = 1],canceled)
       /\ ~Transition(a,[rejected EXCEPT !.dirty = TRUE],failure)
       /\ ~Transition(a,[rejected EXCEPT !.disk[1] = 11],failure)
       /\ ~Transition(a,[rejected EXCEPT !.needs = TRUE],failure)
       /\ ~Text(a,[rejected EXCEPT !.needs = TRUE, !.stored = TRUE],failure)
       /\ ~Transition(a,[rejected EXCEPT !.active = 0],failure)
BatchBoundaries ==
    LET b == [Batch EXCEPT !.phase = "copy", !.selected = Order, !.remaining = <<2,3>>,
                          !.saved = <<1>>, !.opened = <<1>>, !.pending = <<1>>, !.jobs = <<1>>,
                          !.receipt = <<<<2,3>>,<<>>>>]
        bad == [b EXCEPT !.phase = "checkpoint", !.remaining = <<3>>, !.failures = <<2>>]
        c == [bad EXCEPT !.phase = "copy", !.receipt = <<<<3>>,<<2>>>>]
        junk == {[b EXCEPT !.phase = "unknown"], [b EXCEPT !.jobs = <<1,1>>], [b EXCEPT !.saved = <<4>>],
                 [b EXCEPT !.receipt = <<<<2>>>>], [b EXCEPT !.receipt = <<<<2>>,<<>>,<<>>>>]}
        dropped == {[b EXCEPT !.jobs = <<>>], [b EXCEPT !.pending = <<>>], [b EXCEPT !.receipt = <<>>],
                    [b EXCEPT !.opened = <<>>, !.jobs = <<>>], [b EXCEPT !.selected = <<1,3>>],
                    [b EXCEPT !.saved = <<1,3>>, !.pending = <<1,3>>],
                    [b EXCEPT !.remaining = <<2>>], [b EXCEPT !.failures = <<1>>],
                    [b EXCEPT !.failures = <<2>>], [b EXCEPT !.phase = "done", !.receipt = <<>>]}
    IN /\ (\A x \in junk: ~BatchType(x))
       /\ (\A x \in dropped: ~ImportLedger(x))
       /\ ~Selection(Batch,[Batch EXCEPT !.phase = "checking"],"emptyList")
       /\ ~Selection(Batch,Batch,"inventedSelection")
       /\ ~ReceiptStep(bad,bad,"inventedCheckpoint")
       /\ OneFile(b,bad,"badFile")
       /\ ~OneFile(b,[bad EXCEPT !.remaining = <<>>],"badFile")
       /\ ~OneFile(b,[bad EXCEPT !.saved = <<>>],"badFile")
       /\ ~OneFile(b,[bad EXCEPT !.jobs = <<1,2>>],"badFile")
       /\ ReceiptStep(bad,c,"checkpoint")
       /\ ~ReceiptStep(bad,[c EXCEPT !.receipt = <<<<3>>,<<>>>>],"checkpoint")
       /\ ~ReceiptStep(bad,[c EXCEPT !.receipt = <<>>],"checkpoint")
       /\ ~ReceiptStep(c,[c EXCEPT !.saved = <<>>],"replaceBatch")
ReopenBoundaries ==
    LET saved == [Recovery EXCEPT !.phase = "saved", !.notice = TRUE, !.stored = TRUE, !.queued = TRUE]
        failed == [Recovery EXCEPT !.phase = "kept"]
        a == [Results EXCEPT !.pending = <<2,3>>, !.jobs = <<2,3>>, !.body = <<11,0,0>>]
        bad == [a EXCEPT !.pending = <<3>>, !.jobs = <<3>>, !.errors = <<2>>]
        end == [bad EXCEPT !.pending = <<>>, !.jobs = <<>>, !.body = <<11,0,13>>]
        begin == [Batch EXCEPT !.phase = "paused", !.selected = Order, !.remaining = <<2,3>>,
                   !.saved = <<1>>, !.opened = <<1>>, !.pending = <<1>>, !.jobs = <<1>>,
                   !.receipt = <<Order,<<>>>>]
    IN /\ ColdStep(Recovery,saved,"torn")
       /\ ~ColdStep(Recovery,failed,"torn")
       /\ ~ColdStep(Recovery,saved,"saveBlocked")
       /\ ~ColdStep(Recovery,saved,"manualOnly")
       /\ ~ColdStep(Recovery,saved,"typed")
       /\ ~ColdStep(Recovery,[failed EXCEPT !.queued = TRUE],"zeroBlocked")
       /\ ~ColdStep(Recovery,[failed EXCEPT !.phase = "removed"],"written")
       /\ ~ColdSafe([saved EXCEPT !.idle = FALSE])
       /\ ~ColdSafe([failed EXCEPT !.queued = TRUE, !.stored = TRUE])
       /\ ~ColdSafe([saved EXCEPT !.notice = FALSE])
       /\ ~ColdSafe([saved EXCEPT !.stored = FALSE])
       /\ ~ColdType([Recovery EXCEPT !.phase = "lost"])
       /\ ~AnswerType([a EXCEPT !.body = <<11>>])
       /\ ~AnswerType([a EXCEPT !.pending = <<>>])
       /\ ~AnswerType([a EXCEPT !.combined = <<4>>])
       /\ ~AnswerSafe([bad EXCEPT !.errors = <<2,3>>])
       /\ ~AnswerSafe([bad EXCEPT !.body = <<0,0,0>>])
       /\ ~AnswerSafe([end EXCEPT !.body = <<11,0,0>>])
       /\ ~AnswerSafe([end EXCEPT !.combined = <<2,3>>])
       /\ ~AnswerStep(a,[bad EXCEPT !.jobs = <<>>],"silent")
       /\ ~AnswerStep(a,[bad EXCEPT !.body = <<11,12,0>>],"silent")
       /\ ~AnswerStep(a,[bad EXCEPT !.pending = <<2,3>>],"silent")
       /\ ~AnswerStep(a,[bad EXCEPT !.combined = <<1>>],"silent")
       /\ ~AnswerStep(a,[bad EXCEPT !.errors = <<>>],"silent")
       /\ ~AnswerStep(end,[end EXCEPT !.combined = <<1,3>>],"reverse")
       /\ ~ReceiptStep(begin,[begin EXCEPT !.receipt = <<>>],"reloadDenied")
       /\ ~ReceiptStep(begin,[begin EXCEPT !.remaining = Order],"reloadDenied")
       /\ ~ReceiptStep(begin,[begin EXCEPT !.phase = "done"],"dismissDenied")
       /\ ~ReceiptStep(begin,[begin EXCEPT !.phase = "dismissed"],"dismissBatch")
       /\ ~ImportLedger([Batch EXCEPT !.phase = "dismissed", !.remaining = <<1>>])
       /\ ~ImportLedger([Batch EXCEPT !.phase = "dismissed", !.failures = <<2>>])
InitialCase == event[1] = "init"
RejectBadAnswers == CaptureBoundaries /\ JobBoundaries /\ AutomaticBoundaries /\ BatchBoundaries /\ ReopenBoundaries
BoundarySpot == InitialCase => RejectBadAnswers
====
