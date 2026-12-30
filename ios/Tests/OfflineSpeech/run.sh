#!/bin/bash
# Usage: ./run.sh SCRATCH_DIRECTORY [MAC_FIXTURES_DIRECTORY]
# Optional BEEBO_PERIODS=60 for ten minutes or 720 for two hours.
# Optional BEEBO_AAC=/private/Garden20.m4a tests the 20-second AAC fixture.
# Optional BEEBO_CORPUS=/private/manifest.json writes private JSON lines to
# an exclusive file in SCRATCH_DIRECTORY, including the recognized speech.
set -euo pipefail
umask 077
tests="$(cd "$(dirname "$0")" && pwd)"
source_dir="$tests/../../FieldScribe/Offline"
models="$source_dir/Models"
sample="$tests/../Garden.wav"
scratch="$(cd "${1:?Choose an existing local scratch directory.}" && pwd)"
if [[ -n ${BEEBO_PERIODS:-} && ! $BEEBO_PERIODS =~ ^[1-9][0-9]*$ ]]; then
    echo "BEEBO_PERIODS must be a positive integer." >&2
    exit 2
fi
work="$(mktemp -d "$scratch/beebo.XXXXXXXX")"
trap 'rm -rf "$work"' EXIT
export TMPDIR="$work"
host="$work/host"
mkdir "$host" "$work/device"
for model in Encoder Decoder; do
    xcrun coremlc compile "$models/$model.mlpackage" "$host" --platform macos --deployment-target 15.0
    xcrun coremlc compile "$models/$model.mlpackage" "$work/device" --platform ios --deployment-target 18.0
done
cp "$models"/{engrams.cq2,mel.f32,tokenizer.json,silero_vad_16k.safetensors} "$host/"
sources=("$source_dir"/*.swift)
for sdk in iphoneos iphonesimulator; do
    target=arm64-apple-ios18.0
    if [[ $sdk == iphonesimulator ]]; then target+="-simulator"; fi
    xcrun swiftc -swift-version 6 -warnings-as-errors -sdk "$(xcrun --sdk "$sdk" --show-sdk-path)" \
        -target "$target" -typecheck "${sources[@]}"
done
xcrun swiftc -swift-version 6 -O -warnings-as-errors "${sources[@]}" "$tests/Checks.swift" -o "$host/Checks"
"$host/Checks" "$sample" "$work" check "${@:2}"
if [[ -n ${BEEBO_PERIODS:-} ]]; then
    /usr/bin/time -l "$host/Checks" "$sample" "$work" long "$BEEBO_PERIODS"
fi
if [[ -n ${BEEBO_CORPUS:-} ]]; then
    xcrun swiftc -swift-version 6 -O -warnings-as-errors "${sources[@]}" "$tests/Corpus.swift" -o "$host/Corpus"
    results="$(mktemp "$scratch/results.ndjson.XXXXXXXX")"
    echo "Private corpus observations saved in $results"
    "$host/Corpus" "$BEEBO_CORPUS" > "$results"
fi
# Alter only the staged test copy. A missing or corrupt asset must fail visibly.
mv "$host/Decoder.mlmodelc" "$work/"
"$host/Checks" "$sample" "$work" missing
mv "$work/Decoder.mlmodelc" "$host/"
printf 'bad data' > "$host/silero_vad_16k.safetensors"
"$host/Checks" "$sample" "$work" missing
