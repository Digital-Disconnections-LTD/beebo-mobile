---- MODULE JournalSpec ----
EXTENDS Naturals, Sequences, FiniteSets

CaptureType(s) ==
    (s.phase \in {"home","permission","withdrawn","live","paused","wait","saved","warning",
                    "empty","cleanup","edit","back","restart","withdrawn2","second","done"}) /\
       s.mic \in 0..2 /\ s.bytes \in 0..2 /\ s.path \in 0..2
    /\ s.index \subseteq {1,2} /\ s.jobs \subseteq s.notes /\ s.notes \subseteq s.index
    /\ s.automatic \in (IF 1 \in s.jobs THEN BOOLEAN ELSE {FALSE})
\* An unfinished take stays visible without automatic transcription. A manual request can precede playback.
Recoverable(s) == s.bytes > 0 /\ s.notes = {1} /\ s.jobs = {} /\ ~s.automatic
\* Empty audio leaves no note after cleanup. A failed removal leaves a deletable reservation and a warning.
EmptyOutcome(s) ==
    s.bytes = 0 /\ s.path = 0 /\ s.jobs = {} /\ ~s.automatic /\
       s.notes = s.index /\ s.index = (IF s.phase = "cleanup" THEN {1} ELSE {})
\* The microphone runs only while a permitted take is live.
Quiet(s) ==
    (s.mic = (CASE s.phase = "live" -> 1 [] s.phase = "second" -> 2 [] OTHER -> 0)) /\
       (s.mic > 0 => s.mic \in s.index)
    /\ s.path = (CASE s.phase = "edit" -> 1 [] s.phase = "done" -> 2 [] OTHER -> 0)
    /\ (s.path > 0 => s.path \in s.notes)
    /\ (s.phase = "saved" => s.bytes = 2 /\ s.jobs = {1} /\ s.automatic)
    /\ (s.phase = "warning" => Recoverable(s))
    /\ (s.phase \in {"empty","cleanup"} => EmptyOutcome(s))
    /\ (1 \in s.notes /\ s.bytes = 0 => 1 \notin s.jobs /\
          s.phase \in {"cleanup","back","restart","withdrawn2","second","done"})
    /\ (2 \in s.notes => s.phase = "done")
\* A call saves the playable first take, and a late header can finish after leaving its editor.
Interruption(s,t,e) ==
    LET k == e[1]
        b == CASE k = "call" -> e[2] [] k = "late" -> 2 [] OTHER -> s.bytes
        settle == k = "deadline" \/ (k \in {"finish","call"} /\ b = 2)
    IN (t.bytes = b) /\ (k # "deleteEmpty" => s.notes \subseteq t.notes)
       /\ s.jobs \subseteq t.jobs
       /\ (k \in {"call","finish","deadline"} =>
             (t.mic = 0 /\ t.path = 0) /\
             IF settle
                THEN (t.phase = (CASE b = 2 -> "saved" [] b = 1 -> "warning" [] OTHER -> "empty")) /\
                          t.index = (IF b = 0 THEN {} ELSE {1}) /\ t.notes = t.index
                     /\ t.jobs = (IF b = 2 THEN {1} ELSE {})
                     /\ t.automatic = (b = 2)
                ELSE t = [s EXCEPT !.mic = 0, !.bytes = b, !.phase = "wait"])
       /\ (k = "cleanupError" => t = [s EXCEPT !.phase = "cleanup", !.notes = {1}])
       /\ (k = "deleteEmpty" => t = [s EXCEPT !.notes = {}, !.index = {}])
       /\ (k = "manual" => t = [s EXCEPT !.jobs = {1}])
       /\ (k = "late" => t = [s EXCEPT !.bytes = 2])
       /\ (k = "stop2" => t = [s EXCEPT !.notes = @ \cup {2}, !.jobs = @ \cup {2},
                                        !.mic = 0, !.path = 2, !.phase = "done"])
\* After an interruption only a fresh recording request and permission can start a second take.
Consent(s,t,e) ==
    LET k == e[1]
        first == s.phase \in {"permission","withdrawn"}
        id == IF first THEN 1 ELSE 2
        granted == s.phase \in {"permission","restart"} /\ e[2] = 1
    IN CASE k = "permission" ->
                 IF granted
                 THEN t = [s EXCEPT !.mic = id, !.index = @ \cup {id},
                                    !.phase = IF id = 1 THEN "live" ELSE "second"]
                 ELSE t = [s EXCEPT !.phase = IF first THEN "home" ELSE "back"]
         [] k = "record" -> s.phase \in {"home","back"} /\
                 t = [s EXCEPT !.phase = IF s.phase = "home" THEN "permission" ELSE "restart"]
         [] k = "interruptStart" -> t = [s EXCEPT !.phase = IF s.phase = "permission" THEN "withdrawn" ELSE "withdrawn2"]
         [] k = "toggle" -> IF s.phase = "paused" THEN t = [s EXCEPT !.phase = "live", !.mic = 1]
                              ELSE t = [s EXCEPT !.phase = "paused", !.mic = 0]
         [] k = "ok" -> IF s.bytes = 0 THEN t = [s EXCEPT !.phase = "back"]
                         ELSE t = [s EXCEPT !.phase = "edit", !.path = 1]
         [] k = "back" -> t = [s EXCEPT !.phase = "back", !.path = 0]
         [] k \in {"blocked","repeat","oldDelegate"} -> t = s
         [] OTHER -> k \in {"call","finish","deadline","late","stop2","cleanupError","deleteEmpty","manual"} /\
                      (t.mic = s.mic \/ t.mic = 0)

JobType(s,n) ==
    (Len(s.sent) <= n /\ s.sent \in Seq({1,2})) /\
       s.pending \subseteq DOMAIN s.sent /\ s.active \in 0..Len(s.sent)
    /\ s.queued \in 0..2 /\ s.failed \subseteq {1,2} /\ s.dirty \in BOOLEAN
    /\ <<s.needs,s.stored>> \in (IF s.kind = "auto" THEN BOOLEAN \X BOOLEAN ELSE {<<FALSE,FALSE>>})
    /\ (s.live \in [1..3 -> 0..(10+n)] /\ s.disk \in [1..3 -> 0..(10+n)]) /\
       s.original \in 0..(10+n)
Running(s) == IF s.active = 0 THEN 0 ELSE s.sent[s.active]
\* Only one job owns the current attempt, and a deleted note cannot be queued or published.
Ledger(s,shared) ==
    (IF s.active = 0 THEN s.queued = 0 /\ s.original = 0
     ELSE (s.active = Len(s.sent) /\ s.active \in s.pending) /\
          (s.original = s.live[Running(s)] /\ s.original > 0) /\
          Running(s) # s.queued) /\
       (s.queued # 0 => s.live[s.queued] > 0)
    /\ (s.live[1] = 0 => ~s.dirty /\ s.live[3] = 0 /\ 1 \notin s.failed)
    /\ (s.live[1] = 0) = (s.disk[1] = 0)
    /\ s.live[2] = s.disk[2] /\ s.live[2] > 0
    /\ (~s.dirty => s.live = s.disk /\ s.needs = s.stored)
    /\ (s.needs => Running(s) = 1 /\ s.live[1] = 4)
    /\ shared = SubSeq(s.live,1,2)
IsAnswer(e) == e[1] \in {"success","invalid","writeError","noSpeech","noSpeechBlocked","invalidBlocked"}
Accepted(s,e) == e[1] = "submit" /\ e[2] # Running(s) /\ e[2] # s.queued /\ s.live[e[2]] # 0
Current(s,e) == IsAnswer(e) /\ e[2] = s.active /\ e[2] \in s.pending
\* A canceled or stale completion cannot alter text, retire a newer job or revive a deleted note.
Scheduler(s,t,e) ==
    LET k == e[1]
        id == IF k \in {"cancel","cancelBlocked"} THEN e[2] ELSE 1
        withdraw == k \in {"cancel","cancelBlocked","edit","delete"}
        close == Current(s,e) \/ (withdraw /\ Running(s) = id)
        start == CASE close -> s.queued [] Accepted(s,e) /\ s.active = 0 -> e[2] [] OTHER -> 0
        queue == CASE close \/ (withdraw /\ s.queued = id) -> 0
                   [] Accepted(s,e) /\ s.active # 0 -> e[2] [] OTHER -> s.queued
        issued == IF start = 0 THEN s.sent ELSE Append(s.sent,start)
        arriving == IF IsAnswer(e) THEN {e[2]} ELSE {}
        opened == IF start = 0 THEN {} ELSE {Len(issued)}
    IN (t.queued = queue /\ t.sent = issued) /\
          t.pending = (s.pending \ arriving) \cup opened
       /\ t.active = (CASE start # 0 -> Len(issued) [] close -> 0 [] OTHER -> s.active)
       /\ t.original = (CASE start # 0 -> s.live[start] [] close -> 0 [] OTHER -> s.original)
       /\ t.failed = (CASE k \in {"edit","delete"} -> s.failed \ {1}
                        [] Accepted(s,e) -> s.failed \ {e[2]}
                        [] Current(s,e) /\ k # "success" -> s.failed \cup {Running(s)}
                        [] OTHER -> s.failed)
\* Only a valid current result may replace its own unedited transcript, with private notes preserved.
\* Failed writes preserve the previous saved text, and retry saves the latest edit.
\* Canceling or failing a pending attempt clears its flag and tries to save the latest memo before advancing.
Text(s,t,e) ==
    LET k == e[1]
        changed == k \in {"edit","note","retry"}
        committed == changed /\ e[2] = 1
        remove == k = "delete" /\ e[2] = 1
        result == IF Current(s,e) /\ k = "success" /\ s.original = s.live[Running(s)]
                  THEN Running(s) ELSE 0
        body == CASE remove -> 0 [] k = "edit" -> IF s.live[1] = 3 THEN 1 ELSE 3
                   [] result = 1 -> 10 + e[2] [] OTHER -> s.live[1]
        memo == CASE remove -> 0 [] k = "note" -> IF s.live[3] = 1 THEN 2 ELSE 1 [] OTHER -> s.live[3]
        other == IF result = 2 THEN 10 + e[2] ELSE s.live[2]
        clear == s.needs /\ (Current(s,e) \/ e \in {<<"cancel",1>>,<<"cancelBlocked",1>>})
        save == remove \/ committed \/ result = 1 \/ (clear /\ k \notin {"writeError","noSpeechBlocked","invalidBlocked","cancelBlocked"})
    IN (t.live = <<body,other,memo>>) /\
          t.disk = <<IF save THEN body ELSE s.disk[1],other,IF save THEN memo ELSE s.disk[3]>>
       /\ t.needs = (s.needs /\ ~clear)
       /\ t.stored = (IF save THEN t.needs ELSE s.stored)
       /\ t.dirty = (~save /\ (s.dirty \/ changed \/ clear))

Order == <<1,2,3>>
Members(seq) == {seq[i] : i \in DOMAIN seq}
BatchType(s) ==
    s.phase \in {"idle","checking","prepared","copy","indexed","checkpoint","paused","done","dismissed"}
    /\ (\A seq \in {s.selected,s.saved,s.opened,s.jobs,s.pending,s.remaining,s.failures}:
           seq \in Seq(Members(Order)) /\ Len(seq) = Cardinality(Members(seq)))
    /\ (s.receipt = <<>> \/ s.receipt \in [1..2 -> Seq(Members(Order))])
\* Each imported note has a durable pending flag before its one automatic request. Earlier notes keep their jobs.
ImportLedger(s) ==
    LET active == s.phase \in {"copy","indexed","checkpoint","paused","done"}
        handled == Members(s.opened) \cup Members(s.failures)
    IN (s.jobs = s.opened /\ s.pending = s.saved)
       /\ s.saved = (IF s.phase = "indexed" THEN Append(s.opened,Head(s.remaining)) ELSE s.opened)
       /\ (active => s.selected = Order /\ handled \cup Members(s.remaining) = Members(Order))
       /\ (handled \cap Members(s.remaining) = {} /\ Members(s.opened) \cap Members(s.failures) = {})
       /\ (s.receipt # <<>>) = (active /\ s.phase # "done")
       /\ (s.phase = "done" => s.remaining = <<>>)
       /\ (s.phase = "dismissed" => s.remaining = <<>> /\ s.failures = <<>>)
\* The ordered selection gets a receipt before copying. A refused or canceled selection publishes nothing.
Selection(s,t,k) ==
    CASE k = "select" -> t = [s EXCEPT !.phase = "checking"]
      [] k = "inspect" ->
           LET n == Len(s.selected)+1
           IN t = [s EXCEPT !.selected = SubSeq(Order,1,n),
                           !.phase = IF n = Len(Order) THEN "prepared" ELSE "checking"]
      [] k = "receipt" -> t = [s EXCEPT !.phase = "copy", !.remaining = Order, !.receipt = <<Order,<<>>>>]
      [] k \in {"stopSelection","refuseReceipt"} -> t = [s EXCEPT !.phase = "idle", !.selected = <<>>]
      [] OTHER -> k = "emptyList" /\ t = s
\* A bad source consumes only its own position. A destination refusal keeps the same file available for Continue.
OneFile(s,t,k) ==
    LET id == Head(s.remaining)
    IN CASE k = "storage" -> t = [s EXCEPT !.phase = "paused"]
         [] k = "materialize" -> t = [s EXCEPT !.phase = "indexed", !.saved = Append(@,id), !.pending = Append(@,id)]
         [] k = "badFile" -> t = [s EXCEPT !.phase = "checkpoint", !.remaining = Tail(@), !.failures = Append(@,id)]
         [] k = "enroll" -> t = [s EXCEPT !.phase = "checkpoint", !.remaining = Tail(@),
                                           !.opened = s.saved, !.jobs = s.saved]
\* Each checkpoint saves remaining files and failures together. Reopening a stale receipt skips committed notes.
ReceiptStep(s,t,k) ==
    CASE k = "checkpoint" -> t = [s EXCEPT !.phase = "copy", !.receipt = <<s.remaining,s.failures>>]
      [] k = "refuseCheckpoint" -> t = [s EXCEPT !.phase = "paused"]
      [] k = "closeBatch" -> t = [s EXCEPT !.phase = "done", !.receipt = <<>>]
      [] k = "resumeBatch" -> t = [s EXCEPT !.phase = IF s.remaining = <<>> THEN "checkpoint" ELSE "copy"]
      [] k = "pauseAfter" -> t = [s EXCEPT !.phase = "paused", !.receipt = <<s.remaining,s.failures>>]
      [] k = "dismissBatch" -> t = [s EXCEPT !.phase = "dismissed", !.receipt = <<>>, !.remaining = <<>>, !.failures = <<>>]
      [] k = "dismissDenied" -> t = s
      [] k \in {"reloadBatch","reloadDenied"} ->
           LET needed == SelectSeq(s.receipt[1],LAMBDA id: id \notin Members(s.opened))
               failed == s.receipt[2]
               outstanding == <<needed,failed>>
               completed == outstanding = <<<<>>,<<>>>>
               refused == k = "reloadDenied"
           IN t = [s EXCEPT !.phase = IF completed /\ ~refused THEN "done" ELSE "paused",
                            !.remaining = needed, !.failures = failed,
                            !.receipt = IF refused THEN s.receipt ELSE IF completed THEN <<>> ELSE outstanding]
      [] OTHER -> k \in {"replaceBatch","readBatch"} /\ t = s
BatchContract(s,t,e) ==
    CASE s.phase \in {"idle","checking","prepared"} -> Selection(s,t,e[1])
      [] s.phase \in {"copy","indexed"} -> OneFile(s,t,e[1])
      [] OTHER -> ReceiptStep(s,t,e[1])
\* Reopening a prior recording cannot start the recorder or queue an uncommitted recovery.
\* The replay checks the exact repaired samples and markers for one slot.
ColdType(s) == s.phase \in {"ready","removed","kept","saved"}
ColdSafe(s) == s.idle /\ (s.phase = "saved") = s.notice /\ s.stored = s.queued /\ (s.queued => s.notice)
ColdStep(s,t,k) ==
    IF k = "readTake" THEN t = s
    ELSE LET saved == k \in {"torn","valid","typed","manualOnly"}
             removed == k \in {"zero","missing"}
         IN (t.phase = (IF saved THEN "saved" ELSE IF removed THEN "removed" ELSE "kept")
             /\ t.stored = (saved /\ k \notin {"typed","manualOnly"})
             /\ t.queued = t.stored /\ t.notice = saved /\ t.idle)
\* Nonspeech is a result for this file only. The jobs and notes after it retain their IDs.
AnswerType(s) == Len(s.body) = 3 /\ s.pending = s.jobs /\ s.combined \in Seq({1,2,3})
AnswerSafe(s) ==
    ((\A i \in 1..3 : s.body[i] = (IF i \in Members(s.pending) \cup Members(s.errors) THEN 0 ELSE 10+i))
     /\ Members(s.errors) \cap Members(s.jobs) = {}
     /\ (s.combined # <<>> => Members(s.combined) = Members(Order) \ Members(s.errors)))
AnswerStep(s,t,k) ==
    IF s.pending # <<>> THEN
        LET i == Head(s.pending)
        IN (t.pending = Tail(s.pending) /\ t.jobs = t.pending
           /\ t.errors = (IF k = "heard" THEN s.errors ELSE Append(s.errors,i))
           /\ t.body = (IF k = "heard" THEN [s.body EXCEPT ![i] = i+10] ELSE s.body)
           /\ t.combined = <<>>)
    ELSE LET taps == IF k = "forward" THEN Order ELSE <<3,2,1>>
             selected == SelectSeq(taps,LAMBDA id: id \notin Members(s.errors))
         IN t = [s EXCEPT !.combined = IF Len(selected) < 2 THEN <<>> ELSE selected]
====
