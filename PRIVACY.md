# Where your voice notes go

**On your phone.** Beebo records when you ask it to and can import audio you select. It keeps a working copy, transcript, notes and timestamps on this device. Both apps include their speech models. You can try the sample in airplane mode without granting microphone access.

**What you choose to send.** Copy puts text on your system clipboard. Export writes to a destination you choose. A cloud-backed destination or a messaging app can keep its own copy. Delete a note in Beebo to remove it from the notebook. Original recordings that you imported and copies that you exported are managed separately.

**Support for HackPGH.** A local preference remembers when a reminder has appeared. The second eligible launch offers a donation. A final reminder can appear at least 30 days later. About keeps the link available. Tapping [Donate to HackPGH](https://members.hackpgh.org/donate) opens that page in your browser with no tracking parameters, recording or transcript attached. HackPGH handles the donation. Beebo receives no donor information or payment confirmation.

## Check it yourself

- The [Android manifest](app/src/main/AndroidManifest.xml) requests microphone access. The production app has no Internet permission. See the [backup rules](app/src/main/res/xml/extraction.xml) and [About and reminder code](app/src/main/java/com/digitaldisconnections/fieldscribe/SupportDialog.java).
- The [iPhone target](ios/project.yml) asks for microphone access for recording. [Whistle](ios/FieldScribe/Offline/Whistle.swift) transcribes on the device. The [donation button](ios/FieldScribe/HackPGH.swift) opens the external website.
- [Contact Digital Disconnections](mailto:support@digitaldisconnections.com) privately with questions. Please keep recordings and transcripts out of public bug reports.
