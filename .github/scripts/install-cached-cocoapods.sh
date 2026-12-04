#!/usr/bin/env bash
set -euo pipefail

# Cached CocoaPods downloads and sandbox do not replace integration into Xcode.
# Deployment mode reconciles a matching lockfile without updating the specs.
tracked_lock=false
if git ls-files --error-unmatch Podfile.lock >/dev/null 2>&1; then tracked_lock=true; fi
if [[ ! -s Podfile.lock && -s Pods/Manifest.lock ]]; then
  cp Pods/Manifest.lock Podfile.lock
fi
valid() {
  [[ -s Podfile.lock && -s Pods/Manifest.lock && -d Pods/MLKitTranslate &&
     -d SarahIA.xcworkspace ]] && cmp -s Podfile.lock Pods/Manifest.lock
}

if [[ -s Podfile.lock ]] && pod install --deployment && valid; then
  echo 'CocoaPods : installation conforme, sans mise à jour des specs.'
  exit 0
fi

if [[ "$tracked_lock" == true ]]; then
  pod install --deployment --repo-update
else
  # The existing repository does not track a lockfile; reject a stale restored one.
  rm -f Podfile.lock
  pod install || pod install --repo-update
fi
valid
