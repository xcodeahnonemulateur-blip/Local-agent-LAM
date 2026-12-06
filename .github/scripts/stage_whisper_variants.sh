#!/usr/bin/env bash
# Stage pinned multilingual models before code signing; never run on the phone.
set -euo pipefail
dest=${1:?Usage: stage_whisper_variants.sh path/to/WhisperModels}
revision=fb5ed9369c26eaf08392504d8446da431e0fffb9
mkdir -p "$dest"

stage() (
  model=$1 sha=$2
  temp=$(mktemp "$dest/.whisper-variant.XXXXXXXX")
  trap 'rm -f -- "$temp"' EXIT
  curl -fL --retry 3 "https://huggingface.co/ggerganov/whisper.cpp/resolve/$revision/$model" -o "$temp"
  printf '%s  %s\n' "$sha" "$temp" | shasum -a 256 -c -
  mv -f -- "$temp" "$dest/$model"
)

stage ggml-small-q5_1.bin ae85e4a935d7a567bd102fe55afc16bb595bdb618e11b2fc7591bc08120411bb
stage ggml-large-v3-turbo-q5_0.bin 394221709cd5ad1f40c46e6031ca61bce88931e6e088c188294c6d5a55ffa7e2
