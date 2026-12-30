---- MODULE JournalClients ----
EXTENDS Journal, JournalSpec

TypeOK == CASE v.kind = "capture" -> CaptureType(v)
            [] v.kind = "batch" -> BatchType(v)
            [] v.kind = "recovery" -> ColdType(v)
            [] v.kind = "results" -> AnswerType(v)
            [] OTHER -> v.kind \in {"jobs","auto"} /\ JobType(v,Attempts)
Safe == CASE v.kind = "capture" -> Quiet(v)
          [] v.kind = "batch" -> ImportLedger(v)
          [] v.kind = "recovery" -> ColdSafe(v)
          [] v.kind = "results" -> AnswerSafe(v)
          [] OTHER -> Ledger(v,DefaultText(v))
Transition(s,t,e) ==
    /\ t.kind = s.kind
    /\ CASE s.kind = "capture" -> Interruption(s,t,e) /\ Consent(s,t,e)
         [] s.kind = "batch" -> BatchContract(s,t,e)
         [] s.kind = "recovery" -> ColdStep(s,t,e[1])
         [] s.kind = "results" -> AnswerStep(s,t,e[1])
         [] OTHER -> Scheduler(s,t,e) /\ Text(s,t,e)
Frame == [][Transition(v,v',event')]_vars
\* A waiting recording reaches a saved note, an incomplete-file warning or an empty-file outcome if its deadline runs.
Waiting == IF v.kind = "capture" THEN v.phase = "wait" ELSE FALSE
Notice == IF v.kind = "capture" THEN v.phase \in {"saved","warning","empty","cleanup"} ELSE FALSE
Resolved == Waiting ~> Notice

\* A file error permits the next checkpoint and the next item. A paused import can continue without a new selection.
BatchControls(s,choices) ==
    LET allowed == CASE s.phase = "idle" -> {"select","emptyList"}
                     [] s.phase = "checking" -> {"inspect","stopSelection"}
                     [] s.phase = "prepared" -> {"receipt","refuseReceipt"}
                     [] s.phase = "copy" -> {"materialize","badFile","storage"}
                     [] s.phase = "indexed" -> {"enroll"}
                     [] s.phase = "checkpoint" -> IF s.remaining = <<>> THEN {"closeBatch","refuseCheckpoint"}
                           ELSE {"refuseCheckpoint","checkpoint","pauseAfter"}
                     [] s.phase = "paused" -> {"resumeBatch","reloadBatch","replaceBatch","reloadDenied","dismissBatch","dismissDenied"}
                     [] OTHER -> {"readBatch"}
    IN choices = {<<k,0>> : k \in allowed} /\ (s.phase = "copy" => s.remaining # <<>>)
\* The owner can retry a failed write, and each outstanding completion remains deliverable.
Controls ==
    LET choices == Choices(v)
    IN CASE v.kind = "batch" -> BatchControls(v,choices)
         [] v.kind = "recovery" -> choices = Buttons(IF v.phase = "ready" THEN
              {"valid","torn","manualOnly","typed","saveBlocked","readBlocked","zero","zeroBlocked",
               "missing","written","badHeader","foreign","mine"} ELSE {"readTake"})
         [] v.kind = "results" -> choices = Buttons(IF v.pending = <<>> THEN {"forward","reverse"} ELSE {"heard","silent"})
         [] v.kind = "capture" ->
            /\ (v.phase = "wait" => <<"deadline",0>> \in choices)
            /\ (v.phase = "wait" /\ v.bytes = 0 => <<"cleanupError",0>> \in choices)
            /\ (v.bytes = 1 => <<"late",0>> \in choices)
            /\ (v.phase = "back" => <<"record",0>> \in choices)
            /\ (v.phase = "back" /\ v.bytes = 0 /\ 1 \in v.notes => <<"deleteEmpty",0>> \in choices)
            /\ (v.phase = "edit" /\ v.jobs = {} => <<"manual",0>> \in choices)
            /\ (v.phase \in {"warning","saved","empty","cleanup"} => <<"ok",0>> \in choices)
         [] OTHER ->
            /\ (\A t \in v.pending : <<"success",t>> \in choices)
            /\ (v.dirty => <<"retry",1>> \in choices)
            /\ (v.active # 0 => <<"cancel",Running(v)>> \in choices)
            /\ (v.kind = "jobs" /\ Len(v.sent) < Attempts /\ v.queued = 0 =>
                     \A i \in 1..2 : <<"submit",i>> \in choices)
            /\ (v.needs => <<"submit",2>> \in choices /\ <<"noSpeech",v.active>> \in choices
                           /\ <<"cancelBlocked",1>> \in choices
                           /\ \A k \in {"noSpeechBlocked","invalidBlocked"} : <<k,v.active>> \in choices)
====
