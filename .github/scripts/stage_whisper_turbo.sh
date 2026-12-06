#!/usr/bin/env bash
# Stage a reviewed Whisper asset BEFORE code signing. Never run on the phone.
set -euo pipefail
dest=${1:?Usage: stage_whisper_turbo.sh path/to/WhisperModels}
revision=fb5ed9369c26eaf08392504d8446da431e0fffb9
model=ggml-large-v3-turbo-q5_0.bin
sha=394221709cd5ad1f40c46e6031ca61bce88931e6e088c188294c6d5a55ffa7e2
mkdir -p "$dest"
temp=$(mktemp "$dest/.whisper-turbo.XXXXXXXX")
trap 'rm -f -- "$temp"' EXIT
curl -fL --retry 3 "https://huggingface.co/ggerganov/whisper.cpp/resolve/$revision/$model" -o "$temp"
printf '%s  %s\n' "$sha" "$temp" | shasum -a 256 -c -
mv -f -- "$temp" "$dest/$model"
