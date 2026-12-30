#!/bin/bash
# CLI integration and regression tests. No microphone or external service is used.
set -euo pipefail
cd "$(dirname "$0")/.."
stage=$(mktemp -d "$HOME/.local/share/beebo-phone-tests.XXXXXXXX")
trap 'rm -rf "$stage"' EXIT
ulimit -c 0
export TMPDIR="$stage"
swift=(xcrun swiftc -swift-version 6 -D DEBUG)
cp Tests/Garden.wav "$stage/Garden.wav"
for resource in FieldScribe/Offline/Models/*.mlpackage; do
  xcrun coremlcompiler compile "$resource" "$stage" >/dev/null
done
cp FieldScribe/Offline/Models/*.{cq2,f32,json,safetensors} "$stage/"
shared=(FieldScribe/{Entry,TextTools,TranscriptFormat}.swift FieldScribe/Offline/*.swift)
journal=(FieldScribe/RecordingFile.swift FieldScribe/Journal.swift FieldScribe/ImportBatch.swift Tests/RecordingDouble.swift)
for name in EntryCheck EntryRecovery SupportCheck CaptionChecks EnvelopeChecks FindChecks SpeakerChecks BatchExport JournalFaults PhoneChecks BatchRecovery ImportIntegrity ImportSpace TakeRecovery; do
    sources=()
    case "$name" in
        SupportCheck) sources=(FieldScribe/SupportSchedule.swift);;
        EnvelopeChecks) sources=(FieldScribe/AudioEnvelope.swift);;
        CaptionChecks) sources=(FieldScribe/TranscriptFormat.swift FieldScribe/ExportName.swift);;
        FindChecks) sources=("${shared[@]}" FieldScribe/TranscriptIndex.swift FieldScribe/TranscriptSelection.swift);;
        SpeakerChecks|BatchExport) sources=("${shared[@]}" "${journal[@]}" FieldScribe/TranscriptSelection.swift);;
        JournalFaults|PhoneChecks|BatchRecovery|ImportIntegrity|ImportSpace|TakeRecovery) sources=("${shared[@]}" "${journal[@]}");;
        *) sources=("${shared[@]}");;
    esac
    "${swift[@]}" "${sources[@]}" "Tests/$name.swift" -o "$stage/$name"
    if [ "$name" = TakeRecovery ]; then
        export BEEBO_TEST_NOTEBOOK="$(uuidgen)"
        for phase in write recover; do
            status=0
            "$stage/$name" "$phase" -DuoDemo "$stage/Garden.wav" || status=$?
            test "$status" = 79
        done
        "$stage/$name" transcribe -DuoDemo "$stage/Garden.wav"
        "$stage/$name" finish -DuoDemo "$stage/Garden.wav"
        unset BEEBO_TEST_NOTEBOOK
    elif [ "$name" = BatchRecovery ]; then
        export BEEBO_TEST_NOTEBOOK="$(uuidgen)"
        for phase in start next recover; do
            status=0
            "$stage/$name" "$phase" -DuoDemo "$stage/Garden.wav" || status=$?
            test "$status" = 79
        done
        "$stage/$name" finish -DuoDemo "$stage/Garden.wav"
        unset BEEBO_TEST_NOTEBOOK
    else
        "$stage/$name" -DuoDemo "$stage/Garden.wav"
    fi
    if [ "$name" = JournalFaults ] && [ -n "${BEEBO_TEST_AAC:-}" ]; then
        "$stage/$name" -DuoDemo "$BEEBO_TEST_AAC"
    fi
    if [ "$name" = PhoneChecks ]; then
        mkdir "$stage/without-model"
        cp "$stage/$name" "$stage/without-model/$name"
        "$stage/without-model/$name" -WithoutModel -DuoDemo "$stage/Garden.wav"
    fi
    echo "$name PASS"
done
