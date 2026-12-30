---- MODULE Observe ----
EXTENDS Journal, Inputs

VARIABLES which, pos
Rows == Samples[which]
Row == Rows[pos]
Vals(a) == {a[i]: i \in DOMAIN a}
Begin == /\ which \in DOMAIN Samples /\ pos = 1
         /\ Init /\ v.kind = Row[2]
AdvanceTrace == /\ UNCHANGED which
           /\ IF pos = Len(Rows) THEN UNCHANGED <<vars,pos>>
              ELSE /\ pos' = pos + 1
                   /\ Next /\ event' = Rows[pos+1][1]
\* Project actual control availability and the explicit two-attempt test budget.
\* Some replies are never selected in a trace, so compare both allowed and refused choices.
CaptureActions ==
    LET p == Row[3]
        actions == Choices(v)
    IN /\ (<<"record",0>> \in actions) = (p \in {"home","back"})
       /\ (<<"interruptStart",0>> \in actions) = (p \in {"permission","restart"})
       /\ (<<"ok",0>> \in actions) = (p \in {"saved","warning","empty","cleanup"})
       /\ (<<"manual",0>> \in actions) = (p = "edit" /\ Row[9] = <<>>)
       /\ (<<"cleanupError",0>> \in actions) = (p = "wait" /\ Row[5] = 0)
       /\ (<<"deleteEmpty",0>> \in actions) = (p = "back" /\ Row[5] = 0 /\ 1 \in Vals(Row[7]))
       /\ (<<"late",0>> \in actions) = (Row[5] = 1 \/ (Row[5] = 0 /\ p = "wait"))
       /\ (ENABLED Deadline) = (p = "wait")
       /\ (<<"blocked",0>> \in actions) = (p \in {"live","paused","wait","edit","second"})
       /\ \A x \in 0..3:
             /\ (<<"permission",x>> \in actions) =
                    ((p \in {"permission","restart"} /\ x \in 0..2)
                     \/ (p \in {"withdrawn","withdrawn2"} /\ x \in 0..1))
             /\ (<<"call",x>> \in actions) = (p \in {"live","paused"} /\ x \in 0..2)
JobActions ==
    LET actions == Choices(v)
        sent == Row[6]
        t == Row[8]
        active == IF t = 0 THEN 0 ELSE sent[t]
        queued == Row[9]
        room == queued = 0 /\ Len(sent) < Attempts
        automatic == Row[2] = "auto"
    IN /\ v.original = (IF active = 0 THEN 0 ELSE Row[3][active])
       /\ \A x \in 0..3:
              /\ (<<"cancel",x>> \in actions) = (x \in 1..2)
              /\ (<<"cancelBlocked",x>> \in actions) = (automatic /\ Row[12] /\ x = 1)
              /\ (\A k \in {"noSpeechBlocked","invalidBlocked"}:
                     (<<k,x>> \in actions) = (automatic /\ Row[12] /\ x = t))
              /\ (<<"submit",x>> \in actions) =
                    (IF automatic THEN Row[12] /\ x = 2
                     ELSE x \in 1..2 /\ (room \/ active = x \/ queued = x \/ Row[3][x] = 0))
              /\ (<<"retry",x>> \in actions) = (Row[5] /\ x \in 0..1)
              /\ (\A k \in {"edit","note","delete"}:
                      (<<k,x>> \in actions) = (Row[3][1] # 0 /\ x \in 0..1 /\ (~automatic \/ k = "note")))
              /\ (<<"noSpeech",x>> \in actions) = (automatic /\ x \in Vals(Row[7]))
              /\ \A k \in {"success","invalid","writeError"}:
                      (<<k,x>> \in actions) = (x \in Vals(Row[7]))
BatchActions ==
    LET actions == Choices(v)
        stage == Row[3]
    IN /\ (<<"inspect",0>> \in actions) = (stage = "checking")
       /\ (<<"materialize",0>> \in actions) = (stage = "copy")
       /\ (<<"enroll",0>> \in actions) = (stage = "indexed")
       /\ (<<"checkpoint",0>> \in actions) = (stage = "checkpoint" /\ Row[5] # <<>>)
       /\ (<<"closeBatch",0>> \in actions) = (stage = "checkpoint" /\ Row[5] = <<>>)
       /\ (<<"pauseAfter",0>> \in actions) = (stage = "checkpoint" /\ Row[5] # <<>>)
       /\ \A k \in {"resumeBatch","reloadDenied","dismissBatch","dismissDenied"} : (<<k,0>> \in actions) = (stage = "paused")
Aligned ==
    /\ event = Row[1] /\ v.kind = Row[2]
    /\ CASE v.kind = "capture" ->
                /\ CaptureActions
                /\ v.phase = Row[3] /\ v.mic = Row[4] /\ v.bytes = Row[5]
                /\ v.index = Vals(Row[6]) /\ v.notes = Vals(Row[7]) /\ v.path = Row[8]
                /\ v.jobs = Vals(Row[9]) /\ v.automatic = Row[10]
         [] v.kind = "batch" ->
                /\ BatchActions
                /\ v.phase = Row[3] /\ v.selected = Row[4] /\ v.remaining = Row[5]
                /\ v.failures = Row[6] /\ v.receipt = Row[7] /\ v.saved = Row[8]
                /\ v.opened = Row[9] /\ v.jobs = Row[10] /\ v.pending = Row[11]
         [] v.kind = "recovery" ->
                /\ v.phase = Row[3] /\ v.queued = Row[4] /\ v.stored = Row[5] /\ v.idle = Row[6] /\ v.notice = Row[7]
                /\ (<<"readTake",0>> \in Choices(v)) = (Row[3] # "ready")
         [] v.kind = "results" ->
                /\ v.body = Row[3] /\ v.pending = Row[4] /\ v.jobs = Row[5] /\ v.errors = Row[6] /\ v.combined = Row[7]
                /\ (<<"heard",0>> \in Choices(v)) = (Row[4] # <<>>)
                /\ (<<"forward",0>> \in Choices(v)) = (Row[4] = <<>>)
         [] OTHER ->
                /\ JobActions
                /\ v.live = Row[3] /\ v.disk = Row[4] /\ v.dirty = Row[5]
                /\ v.sent = Row[6] /\ v.pending = Vals(Row[7]) /\ v.active = Row[8]
                /\ v.queued = Row[9] /\ v.failed = Vals(Row[10]) /\ DefaultText(v) = Row[11]
                /\ v.needs = Row[12] /\ v.stored = Row[13]
====
