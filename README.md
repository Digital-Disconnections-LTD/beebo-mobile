<div align="center">
  <img src="app/src/main/res/drawable-nodpi/mascot.png" width="128" alt="Beebo with silver hair and sunglasses">
  <h1>Beebo for iPhone and Android</h1>
  <p><strong>Record a thought. Find the words. Tap to hear them again.</strong><br>
  Free, open-source voice notes with offline transcription from the first launch.</p>
  <p><a href="#iphone">Build for iPhone</a> · <a href="#android">Build for Android</a> · <a href="https://github.com/Digital-Disconnections-LTD/beebo">Beebo for Mac</a> · <a href="PRIVACY.md">Privacy</a> · <a href="CONTRIBUTING.md">Contribute</a></p>
</div>

## Built to support HackPGH

Beebo is a Digital Disconnections project for [HackPGH](https://www.hackpgh.org/), a volunteer-run makerspace in Pittsburgh. You can learn to weld, try 3D printing or cut your first design on a laser cutter with people who know the tools. You don’t need to buy the equipment to get started.

If Beebo helped you, please consider a small donation. **[Donate directly to HackPGH ↗](https://members.hackpgh.org/donate)**

<p align="center">
  <img src="Docs/Transcript.png" width="29%" alt="Tap a time in the transcript to play that part of the recording">&nbsp;
  <img src="Docs/Speakers.png" width="29%" alt="Give a speaker a name for this recording">&nbsp;
  <img src="Docs/Export.png" width="29%" alt="Choose whether to include speaker names and notes in an export">
</p>

## Try it in airplane mode

Choose **Try a sample** in an empty notebook. Play the six-second garden memo, tap a timestamp and try an export. Both apps include their speech models. The sample and file imports work without access to the microphone. Recording a new note asks for permission.

**About Beebo** keeps the donation link available. The first reminder appears on your second eligible launch. Choose **Not Now** to dismiss it. The final reminder appears the next time you open Beebo at least 30 days later and also offers **Don’t Ask Again**. Recording, recovery and imports take priority. HackPGH handles donations in your browser. Beebo never learns whether you donated, and every feature stays free.

## From a recording to a file

1. **Record** a note or **Import** one or more local audio files. When a call takes over the audio input, Beebo stops recording, keeps the playable take and waits for a new tap. A ring alone can leave recording active. If you already paused, return to **Resume** or **Finish**.
2. **Listen and edit.** Tap a timestamp to hear that passage. Find a phrase, add a marker, name a speaker or write a private memo. Use Clean to tidy the wording. Undo Clean on iPhone or Verbatim on Android restores the earlier wording. Speaker names are assigned by the person editing.
3. **Export** a transcript as plain text or Markdown, or export timed passages as SubRip or WebVTT. Select speaker names or notes explicitly when offered. Sharing audio is a separate action.
4. **Reopen** the notebook to resume work. A batch keeps separate results in the selected order. A failed file does not erase successful imports. A retry checks the source again before replacing an unfinished import.

New recordings use 16 kHz mono 16-bit PCM, about 1.92 MB per minute. The app keeps audio with the note. On Android, an input file can be up to 512 MiB and contain up to two hours of decoded audio. Four seconds of consecutive zero samples brings up a microphone hint. Recording continues and the hint clears as soon as the input returns. Both platforms exclude their working libraries from normal app backup. Keep a separate export of important work. The system picker and the destination you choose control any exported copy.

## iPhone

Open [FieldScribe.xcodeproj](ios/FieldScribe.xcodeproj) and choose the FieldScribe scheme. The native Swift 6 target supports iOS 18 and later. [Whistle](ios/FieldScribe/Offline/Whistle.swift) uses the bundled Core ML encoder, decoder and vocabulary. [Silero VAD](ios/FieldScribe/Offline/SileroVAD.swift) helps find speech. Credits and licenses appear in About Beebo and in the [notices](ios/FieldScribe/Offline/Licenses/NOTICE.txt). The target does not request Apple Speech Recognition access.

**Pause after this file** on iPhone finishes the current copy before stopping the batch. If the destination fills up during a checkpoint, the notebook still offers **Continue**. After relaunch, Beebo compares the readable receipt with saved note IDs. Even if the updated list cannot be written, Continue keeps the unsaved files in order. **Done** closes an already completed list. Dismissing an import leaves the original files and saved notes intact.

From a Mac with Xcode and XcodeGen, run the host checks and build the simulator target.

```sh
cd ios
xcodegen generate
Tests/check.sh
xcodebuild -project FieldScribe.xcodeproj -scheme FieldScribe \
  -destination 'generic/platform=iOS Simulator' -derivedDataPath build/simulator \
  CODE_SIGNING_ALLOWED=NO build
```

Run the XCTest and UI suites on a disposable simulator using the **FieldScribe** scheme. Debug launch argument `-DuoDemo` creates a separate, temporary notebook on each launch. Omit it for a persistence check. [Journal tests](ios/Tests/JournalFaults.swift) and the [bounded recording model](ios/FieldScribe/Journal.model/) cover interrupted takes, failed writes and out-of-order completions. [Recovery](ios/FieldScribe/RecordingFile.swift) is limited to unfinished WAV recordings the app reserved in an earlier session.

## Android

The Android app uses Java, Android SDK 37, JDK 21 and a minimum Android version of 10. It includes the NVIDIA NeMo English Conformer CTC Small model, ONNX Runtime and Silero VAD. See [dependency provenance](app/libs/README.md) and [credits](app/src/main/assets/NOTICE.txt).

```sh
(cd app && shasum -a 256 -c libs/recognition.sha256)
./gradlew :app:testDebugUnitTest :app:assembleDebug :app:lintDebug --max-workers=3
# Connect a clean test device before running the next command.
./gradlew :app:connectedDebugAndroidTest --max-workers=3
```

Set `ANDROID_HOME` to the installed Android SDK. After the first build populates the dependency cache, add `--offline` to build without downloading dependencies. Build credentials and local SDK settings stay outside the repository.

## Release checks

- On a fresh install, confirm that Info shows the project, cause and source link. Relaunch from a stopped process, check **Donate to HackPGH** and **Not Now**, dismiss and confirm that returning or relaunching does not repeat the reminder. Test the 30-day boundary and previous opt-outs with the Android SupportScheduleTest and Swift SupportCheck suites. Verify that About still works after the final reminder.
- Start offline with microphone access denied. Try the sample and import a local file. Neither action should request speech permissions.
- Interrupt a recording after 20 seconds on real hardware. Verify one saved, playable note, a stopped microphone and a fresh manual start. Repeat with a headset, a background transition and a permission change.
- Import a valid recording, an unreadable file and another valid recording. Confirm both playable results. Retry the middle file, restart during the batch and verify order and content. Also import a playable silent file between two spoken files. Combine the last and first transcripts in that order, then reopen the silent recording.
- Edit a phrase during transcription. The late result must leave the edit intact. Close with an unsaved memo, retry a failed save and check after relaunch.
- Export once with and once without speaker names. Read the actual files in a separate application and verify timestamps, notes and names.

## License and credits

The Digital Disconnections source code is available under [Apache 2.0](LICENSE). The [component guide](THIRD_PARTY.md) lists each model, its authors and its license. Read the [notices](NOTICE) when sharing a build. The internal FieldScribe project and package names preserve mobile update compatibility.
