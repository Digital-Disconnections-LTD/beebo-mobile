# What runs on the phone

Each build contains the models it needs. You can inspect the bundled notices in About Beebo and compare the files with their sources.

| Component | Origin and license | Files in this tree |
| --- | --- | --- |
| English transcription on Android | [NVIDIA NeMo Conformer CTC Small](https://huggingface.co/nvidia/stt_en_conformer_ctc_small), [CC BY 4.0](app/src/main/assets/CC-BY-4.0.txt). The [sherpa-onnx export](app/libs/README.md) converted and quantized the model. Beebo uses that export unchanged. | [Model and tokens](app/src/main/assets/nemo/) · [Attribution](app/src/main/assets/NOTICE.txt) |
| Android inference | [Microsoft ONNX Runtime 1.23.2](https://github.com/microsoft/onnxruntime/tree/v1.23.2), [MIT](app/src/main/assets/ORT-LICENSE.txt) | [Runtime](app/libs/) · [Third-party notices](app/src/main/assets/ORT-ThirdPartyNotices.txt) · [Checksums](app/libs/recognition.sha256) |
| iPhone transcription | [Cactus Whistle](https://huggingface.co/Cactus-Compute/whistle), [mrfakename port](https://huggingface.co/mrfakename/whistle-ONNX) and [Digital Disconnections Core ML conversion](https://github.com/Digital-Disconnections-LTD/whistle-coreml), [Apache 2.0](ios/FieldScribe/Offline/Licenses/APACHE-LICENSE.txt) | [Models](ios/FieldScribe/Offline/Models/) · [Changes and attribution](ios/FieldScribe/Offline/Licenses/NOTICE.txt) |
| Voice activity detection on both platforms | [Silero Team](https://github.com/snakers4/silero-vad), MIT | [Android license](app/src/main/assets/SILERO-LICENSE.txt) · [iPhone license](ios/FieldScribe/Offline/Licenses/SILERO-LICENSE.txt) |
| iPhone speech detection gain | [nVAD](https://github.com/grikdotnet/nVAD) by Grigori Kochanov, Apache 2.0 | [Adaptation notes](ios/FieldScribe/Offline/Licenses/NOTICE.txt) |
| Android support and build tools | [AndroidX](https://developer.android.com/jetpack/androidx) and [Gradle](https://github.com/gradle/gradle), Apache 2.0 | [Dependencies](app/build.gradle) · [Wrapper](gradle/wrapper/) |

The Community garden recording is synthetic demonstration speech. Both apps include the same [short sample](app/src/main/assets/Garden.wav). The [Android format fixtures](app/src/androidTest/assets/) contain additional encodings of the demonstration and two seconds of generated silence. You can exercise the audio paths without contributing a personal recording.

Our [source license](LICENSE) applies to Digital Disconnections’ code. Keep the [NOTICE](NOTICE) and each component’s attribution with redistributed copies. The Beebo mascot, app icons and names identify Digital Disconnections. Please distinguish your own builds from ours.
