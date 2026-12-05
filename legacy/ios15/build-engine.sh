#!/usr/bin/env bash
set -euo pipefail
out="${1:?Supply the absolute engine output path}"
case "$out" in /*) ;; *) echo 'Use an absolute output path' >&2; exit 2 ;; esac
repo="$out/upstream"
mkdir -p "$out/include" "$out/lib"
if [[ ! -d "$repo/.git" ]]; then
  git clone --depth=1 --branch b5046 https://github.com/ggml-org/llama.cpp.git "$repo"
fi
test "$(git -C "$repo" rev-parse HEAD)" = "74d4f5b041ad837153b0e90fc864b8290e01d8d5"
cmake -S "$repo" -B "$out/build" \
  -DCMAKE_SYSTEM_NAME=iOS -DCMAKE_OSX_ARCHITECTURES=arm64 \
  -DCMAKE_OSX_SYSROOT=iphoneos -DCMAKE_OSX_DEPLOYMENT_TARGET=15.0 \
  -DCMAKE_BUILD_TYPE=Release -DBUILD_SHARED_LIBS=OFF \
  -DGGML_NATIVE=OFF -DGGML_CPU_ARM_ARCH=armv8-a -DGGML_METAL=OFF \
  -DGGML_ACCELERATE=OFF -DGGML_OPENMP=OFF -DGGML_CPU_KLEIDIAI=OFF \
  -DGGML_BLAS=OFF -DGGML_LLAMAFILE=OFF -DGGML_BACKEND_DL=OFF \
  -DLLAMA_BUILD_COMMON=OFF -DLLAMA_BUILD_TESTS=OFF \
  -DLLAMA_BUILD_EXAMPLES=OFF -DLLAMA_BUILD_SERVER=OFF
cmake --build "$out/build" --config Release --target llama --parallel 2
archives=()
for name in llama ggml ggml-base ggml-cpu; do
  archive="$(find "$out/build" -name "lib$name.a" -print -quit)"
  test -n "$archive"
  archives+=("$archive")
done
xcrun libtool -static -o "$out/lib/libLAMLiteEngine.a" "${archives[@]}"
cp "$repo/include/"*.h "$repo/ggml/include/"*.h "$out/include/"
cp "$repo/LICENSE" "$out/llama.cpp-MIT.txt"
