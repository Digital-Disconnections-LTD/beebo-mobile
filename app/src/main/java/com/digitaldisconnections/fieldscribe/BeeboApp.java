package com.digitaldisconnections.fieldscribe;

import android.app.Application;

/** Owns one recording and transcription queue across configuration changes. */
public class BeeboApp extends Application {
    VoiceJobs jobs;

    @Override public void onCreate() {
        super.onCreate();
        jobs = new VoiceJobs(this);
    }
}
