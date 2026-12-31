<p align="center">
  <a href="https://digitaldisconnections.com/beebo"><img src="Docs/Beebo-Riverwalk.webp" width="100%" alt="Beebo on the Pittsburgh riverwalk, recording a voice note against the sunset."></a>
</p>

<h1 align="center">Offline voice notes for iPhone and Android</h1>

<p align="center">
  <strong>When are we ordering flowers?</strong><br>
  Search for “flowers” and tap the timestamp to hear the answer.
</p>

<p align="center">
  <a href="https://play.google.com/store/apps/details?id=com.digitaldisconnections.fieldscribe"><img src="Docs/GetItOnGooglePlay.png" width="154" alt="Get Beebo Offline Voice Notes on Google Play"></a>
  <a href="https://members.hackpgh.org/donate"><img src="Docs/Support-HackPGH.svg" width="154" alt="Donate directly to HackPGH"></a>
</p>

<p align="center">
  <strong>Free and open source</strong> · The speech model comes with the app.<br>
  <a href="#iphone">iPhone&nbsp;build</a> &nbsp;·&nbsp;
  <a href="#android">Android&nbsp;build</a> &nbsp;·&nbsp;
  <a href="https://github.com/Digital-Disconnections-LTD/beebo">Mac</a> &nbsp;·&nbsp;
  <a href="PRIVACY.md">Privacy</a> &nbsp;·&nbsp;
  <a href="CONTRIBUTING.md">Contribute</a>
</p>

## Built to support HackPGH

<a href="https://hackpgh.org/"><img src="Docs/Beebo-HackPGH.webp" width="100%" alt="Beebo soldering a circuit board beside an oscilloscope and a HackPGH sign."></a>

**Give Beebo a broken radio and a soldering iron.** By dinner, it’s playing again.

We built Beebo to support [HackPGH](https://hackpgh.org/), Pittsburgh’s volunteer-run makerspace. Since 2009, people have come through its doors to use tools they don’t have at home, take a class or ask a neighbor, “Can you show me how to do that?”

To everyone who’s ever pulled up a second stool at the workbench, thank you.

[Digital Disconnections](https://digitaldisconnections.com/) makes Beebo free and open source. If Beebo saves you time, please consider a small donation to HackPGH.

**[Support HackPGH ↗](https://members.hackpgh.org/donate)** &nbsp; · &nbsp; [Take a tour](https://hackpgh.org/#when-is-hackpgh) &nbsp; · &nbsp; [See the tools](https://hackpgh.org/equipment-list)

## Try it in airplane mode

[Install Beebo on Android](https://play.google.com/store/apps/details?id=com.digitaldisconnections.fieldscribe) or [build it for iPhone](#iphone). In an empty notebook, tap **Try a sample**. The six-second garden memo works without microphone access or a connection.

<p align="center">
  <a href="Docs/iPhone-Notebook.png"><img src="Docs/iPhone-Notebook.png" width="30%" alt="The iPhone notebook offers Record, Import and a six-second sample."></a>
  <a href="Docs/Transcript.png"><img src="Docs/Transcript.png" width="29%" alt="An Android transcript with timestamps and a line about ordering flowers on Friday."></a>
  <a href="Docs/Export.png"><img src="Docs/Export.png" width="29%" alt="Android export options for sharing speaker names and private notes separately."></a>
</p>

<p align="center"><sub>iPhone notebook &nbsp; · &nbsp; Android transcript and export &nbsp; · &nbsp; Select any screen to enlarge</sub></p>

## From a recording to a file

1. **Record or import.** Capture a thought, mark a moment as you talk or bring in a batch of recordings. Each file gets its own note.
2. **Find the line.** Tap a time to play it back. Fix a word, add a speaker’s name or write a private note. Switch between Verbatim and Clean.
3. **Choose what leaves your phone.** Export plain text, Markdown, SRT or WebVTT. Choose whether to include speaker names and notes. Share audio separately.

<details>
<summary><strong>See recording and speaker controls on Android</strong></summary>

<p align="center">
  <a href="Docs/Record.png"><img src="Docs/Record.png" width="42%" alt="Beebo’s recorder with waveform, Pause, Mark and Finish controls."></a>
  <a href="Docs/Speakers.png"><img src="Docs/Speakers.png" width="42%" alt="Name a speaker or reuse a label from this recording."></a>
</p>

</details>

[Recording, interruptions and imports](Docs/Guide.md#from-a-recording-to-a-file) · [How reminders work](Docs/Guide.md#supporting-hackpgh) · [What stays on your phone](PRIVACY.md)

## iPhone

Open [FieldScribe.xcodeproj](ios/FieldScribe.xcodeproj) in Xcode. Choose the **FieldScribe** scheme and an iPhone simulator running iOS 18 or later. Press **Run**. To install on your phone, use your own signing team and bundle identifier.

The Swift app runs [Whistle](ios/FieldScribe/Offline/Whistle.swift) through Core ML and uses [Silero](ios/FieldScribe/Offline/SileroVAD.swift) to find speech. The model is bundled. You can try the sample with the microphone turned off.

[Build and test with Xcode](Docs/Guide.md#iphone) · [Inspect recording recovery](ios/FieldScribe/RecordingFile.swift) · [iPhone notices](ios/FieldScribe/Offline/Licenses/NOTICE.txt)

## Android

[Get Beebo Offline Voice Notes on Google Play](https://play.google.com/store/apps/details?id=com.digitaldisconnections.fieldscribe) for Android 10 or later. English transcription uses the bundled NVIDIA NeMo model with ONNX Runtime and Silero voice detection. The [Android manifest](app/src/main/AndroidManifest.xml) has no Internet permission.

To build from source, use JDK 21 and Android SDK 37. Set `ANDROID_HOME` to your SDK directory.

```sh
git clone https://github.com/Digital-Disconnections-LTD/beebo-mobile.git
cd beebo-mobile
(cd app && shasum -a 256 -c libs/recognition.sha256)
./gradlew :app:testDebugUnitTest :app:assembleDebug :app:lintDebug --max-workers=3
```

[Device tests](Docs/Guide.md#android) · [Inspect the recognizer](app/src/main/java/com/digitaldisconnections/fieldscribe/Speech.java) · [Verify the model files](app/libs/README.md)

## Release checks

Try an interruption, a silent recording or a batch with one bad file. [Run the checklist](Docs/Guide.md#release-checks) and [tell us what happened](CONTRIBUTING.md). Use the bundled sample or made-up words so your recordings stay private.

## License and credits

Digital Disconnections publishes the code under [Apache 2.0](LICENSE). The original FieldScribe project and package names preserve update compatibility.

[Models and licenses](THIRD_PARTY.md) · [Notices](NOTICE) · [Artwork](Docs/Artwork.md) · [Help](https://digitaldisconnections.com/apps/support.html#beebo)
