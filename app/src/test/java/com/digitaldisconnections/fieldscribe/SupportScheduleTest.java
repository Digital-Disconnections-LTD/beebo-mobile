package com.digitaldisconnections.fieldscribe;

import org.junit.Test;
import static org.junit.Assert.*;

public class SupportScheduleTest {
    @Test public void onlyTheFinalReminderOffersDontAskAgain() {
        assertFalse(SupportSchedule.isFinalReminder(SupportSchedule.OPENED));
        long first = SupportSchedule.displayed(SupportSchedule.OPENED, 42);
        assertTrue(SupportSchedule.isFinalReminder(first));
        // Dismissing with Not Now also retires the final prompt.
        assertEquals(SupportSchedule.DONE, SupportSchedule.presented(true, first, first, 3_000_000_000L));
        assertFalse(SupportSchedule.isFinalReminder(SupportSchedule.DONE));
    }

    @Test public void existingInstallKeepsOptOutAndFirstDisplayTime() {
        assertEquals(SupportSchedule.Action.NONE, new SupportSchedule().home(true, -2, 9_000_000_000L));
        assertEquals(SupportSchedule.Action.SHOW, new SupportSchedule().home(true, -1, 9_000_000_000L));
        assertEquals(SupportSchedule.Action.NONE, new SupportSchedule().home(true, 8_000_000_000L, 9_000_000_000L));
    }

    @Test public void onlyTwoPromptsAcrossColdOpens() {
        long now = 1234567890L;
        SupportSchedule process = new SupportSchedule();
        assertFalse(process.shouldShow(SupportSchedule.NEW, now));
        assertFalse(process.shouldShow(SupportSchedule.OPENED, now)); // Activity recreated
        assertTrue(new SupportSchedule().shouldShow(SupportSchedule.OPENED, now));
        long shown = SupportSchedule.displayed(SupportSchedule.OPENED, now);
        assertFalse(new SupportSchedule().shouldShow(shown, now - 1));
        assertFalse(new SupportSchedule().shouldShow(shown, now + 2591999999L));
        assertTrue(new SupportSchedule().shouldShow(shown, now + 2592000000L));
        assertTrue(new SupportSchedule().shouldShow(shown, now + 3000000000L));
        assertEquals(SupportSchedule.DONE, SupportSchedule.displayed(shown, now + 3000000000L));
        assertFalse(new SupportSchedule().shouldShow(SupportSchedule.DONE, now + 9000000000L));
    }

    @Test public void onlyUsableHomeCountsAndOnlyOnce() {
        SupportSchedule process = new SupportSchedule();
        assertEquals(SupportSchedule.Action.NONE, process.home(false, SupportSchedule.NEW, 10));
        assertEquals(SupportSchedule.Action.MARK_OPENED, process.home(true, SupportSchedule.NEW, 11));
        assertEquals(SupportSchedule.Action.NONE, process.home(true, SupportSchedule.OPENED, 12));
    }

    @Test public void interruptedFirstAndFinalPromptsRemainDueNextProcess() {
        long now = 3000000000L;
        for (long due : new long[] {SupportSchedule.OPENED, 1}) {
            SupportSchedule process = new SupportSchedule();
            assertEquals(SupportSchedule.Action.NONE, process.home(false, due, now));
            assertEquals(SupportSchedule.Action.SHOW, process.home(true, due, now));
            long unseen = SupportSchedule.presented(false, due, due, now + 1);
            assertEquals(due, unseen);
            assertEquals(SupportSchedule.Action.NONE, process.home(true, unseen, now + 2));
            assertEquals(SupportSchedule.Action.SHOW, new SupportSchedule().home(true, unseen, now + 3));
            assertEquals(due == 1 ? SupportSchedule.DONE : now + 4,
                SupportSchedule.presented(true, due, unseen, now + 4));
        }
    }

    @Test public void lateFrameCannotUndoOptOutOrReplaceDisplayTime() {
        assertEquals(SupportSchedule.DONE,
            SupportSchedule.presented(true, SupportSchedule.OPENED, SupportSchedule.DONE, 12));
        assertEquals(11, SupportSchedule.presented(true, SupportSchedule.OPENED, 11, 12));
    }

    @Test public void restoredHomeCountsInNewProcessButNotOnRotation() {
        SupportSchedule first = new SupportSchedule();
        assertEquals(SupportSchedule.Action.MARK_OPENED, first.home(true, SupportSchedule.NEW, 1));
        assertFalse(first.canArm(true, true));
        SupportSchedule restored = new SupportSchedule();
        assertTrue(restored.canArm(true, true));
        assertEquals(SupportSchedule.Action.SHOW, restored.home(true, SupportSchedule.OPENED, 2));
        assertFalse(restored.canArm(true, true));
    }

    @Test public void pauseBeforeDrawAndBusyResumeCanRetryUntilUsableHome() {
        SupportSchedule process = new SupportSchedule();
        assertTrue(process.canArm(true, true)); // draw armed, then paused
        assertFalse(process.canArm(false, true));
        assertFalse(process.canArm(true, false)); // editor, active job or permission
        assertTrue(process.canArm(true, true));
        assertEquals(SupportSchedule.Action.SHOW, process.home(true, SupportSchedule.OPENED, 2));
        assertFalse(process.canArm(true, true)); // interrupted dialog never restarts
    }

    @Test public void userActionBeforeDrawCancelsPendingReminderAcrossResumes() {
        SupportSchedule process = new SupportSchedule();
        assertTrue(process.canArm(true, true));
        process.userAction();
        assertEquals(SupportSchedule.Action.NONE, process.home(true, SupportSchedule.OPENED, 2));
        assertFalse(process.canArm(true, true));
        assertTrue(new SupportSchedule().canArm(true, true));
    }
}
