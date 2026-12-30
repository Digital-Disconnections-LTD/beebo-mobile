package com.digitaldisconnections.fieldscribe;

interface Progress {
    // Returns immediately, or throws CancellationException to unwind the worker.
    void update(String stage, int percent);
}
