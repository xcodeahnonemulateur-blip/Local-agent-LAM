#!/usr/bin/env bash
set -euo pipefail

# Cache only the native library and its license. Keep bundle symlinks inside the tar.
readonly VERSION=v1.9.4
readonly FRAMEWORK=build-apple/whisper.xcframework
readonly MINIMUM=${LAM_IOS_FRAMEWORK_MIN:-16.4}
CONFIGURATOR="$(cd "$(dirname "$0")" && pwd)/configure_ios15_ggml_build.py"
[[ "$MINIMUM" == 15.5 || "$MINIMUM" == 16.4 ]]
key() {
  { printf '%s\n' "$VERSION" "$MINIMUM"; shasum -a 256 "$0" | awk '{print $1}'; uname -m;
    if [[ "$MINIMUM" == 15.5 ]]; then shasum -a 256 "$CONFIGURATOR" | awk '{print $1}'; fi
    xcodebuild -version; xcrun --sdk iphoneos --show-sdk-build-version; cmake --version;
  } | shasum -a 256 | awk '{print $1}'
}

if [[ "${1:-}" == --key ]]; then key; exit 0; fi
root=${1:?Whisper build root required}
cache=${2:?Whisper cache directory required}
fingerprint=$(key)
[[ "$fingerprint" =~ ^[a-f0-9]{64}$ ]]
mkdir -p "$cache" "$root"
archive="$cache/$fingerprint.tar.gz"
ios="$FRAMEWORK/ios-arm64/whisper.framework"
valid() {
  [[ -s "$root/$FRAMEWORK/Info.plist" && -s "$root/$ios/whisper" &&
     -d "$root/$ios/Headers" && -s "$root/LICENSE" ]]
}

if [[ -s "$archive" ]]; then
  if tar -xzf "$archive" -C "$root" && valid; then
    echo "Whisper $VERSION : XCFramework restauré, aucune recompilation."
    exit 0
  fi
  echo 'Cache Whisper incomplet ; reconstruction.'
  rm -f "$archive"
fi

rm -rf "$root"
git clone --depth 1 --branch "$VERSION" https://github.com/ggml-org/whisper.cpp.git "$root"
(
  cd "$root"
  if [[ "$MINIMUM" == 15.5 ]]; then
    python3 "$CONFIGURATOR" whisper-v1.9.4 build-xcframework.sh build-xcframework.ios15.sh
    bash ./build-xcframework.ios15.sh
  else
    ./build-xcframework.sh
  fi
)
valid
# Caching is optional: never fail a usable build just because archiving failed.
temp="$archive.tmp.$$"
if tar -czf "$temp" -C "$root" "$FRAMEWORK" LICENSE && mv -f "$temp" "$archive"; then
  echo "Whisper $VERSION : XCFramework compilé et mis en cache."
else
  rm -f "$temp"
  echo 'Cache Whisper non enregistré ; la compilation peut continuer.'
fi
