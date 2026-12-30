# Offline Android dependencies

This directory vendors [ONNX Runtime Android 1.23.2](https://repo.maven.apache.org/maven2/com/microsoft/onnxruntime/onnxruntime-android/1.23.2/onnxruntime-android-1.23.2.aar) from Maven Central for repeatable offline builds. This CPU runtime has no Android permission declarations or manifest components. Keep all four native ABI pairs aligned for 16 KiB pages. The application opens its signed, uncompressed model through an APK asset descriptor.

The [NVIDIA NeMo Conformer CTC Small](https://huggingface.co/nvidia/stt_en_conformer_ctc_small) model is licensed under [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/). The [k2-fsa export](https://github.com/k2-fsa/sherpa-onnx/releases/download/asr-models/sherpa-onnx-nemo-ctc-en-conformer-small.tar.bz2) adds ONNX conversion, model metadata, a vocabulary and per-channel 8-bit quantization. We use the exported model and vocabulary unmodified. The export also lists Apache 2.0. The app includes all license texts, model credit and Microsoft third-party notices under src/main/assets.

Run from the app directory to check SHA-256 values.

```
shasum -a 256 -c libs/recognition.sha256
```
