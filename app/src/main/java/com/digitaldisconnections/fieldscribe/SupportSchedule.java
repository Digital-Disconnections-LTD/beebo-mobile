package com.digitaldisconnections.fieldscribe;

import java.util.concurrent.TimeUnit;

final class SupportSchedule {
    // A positive value is the first automatic display time, in epoch milliseconds.
    static final long NEW = 0, OPENED = -1, DONE = -2;
    private boolean counted;

    enum Action { NONE, MARK_OPENED, SHOW }

    // Activity saved state may survive a process. Only a focused Home draw
    // consumes this process's opportunity, unless the user acts first.
    boolean canArm(boolean resumed, boolean usable) {
        return resumed && usable && !counted;
    }

    void userAction() {
        counted = true;
    }

    Action home(boolean usable, long state, long now) {
        if (!usable || counted) return Action.NONE;
        if (shouldShow(state, now)) return Action.SHOW;
        return state == NEW ? Action.MARK_OPENED : Action.NONE;
    }

    static long presented(boolean visible, long expected, long current, long now) {
        return visible && expected == current ? displayed(current, now) : current;
    }

    boolean shouldShow(long state, long now) {
        if (counted) return false;
        counted = true;
        return state == OPENED || (isFinalReminder(state) && now - state >= TimeUnit.DAYS.toMillis(30));
    }

    // Decide which actions to offer from the state before the first visible frame.
    static boolean isFinalReminder(long state) {
        return state > 0;
    }

    static long displayed(long state, long now) {
        return state == OPENED ? now : DONE;
    }
}
