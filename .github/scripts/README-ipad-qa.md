# Native iPad layout smoke test (not iPhone compatibility mode)

Run from the root of this checkout on the same macOS job doing app QA. Prefer an **iPad (10th generation)** when it is present in the selected runtime, or a current 11-inch iPad. No iPad is created, replaced or shut down by this test.

1. Select the UDID with `xcrun simctl list devices available`.
2. Build the actual SarahIA scheme for that Simulator with signing off; reuse the current QA job's llama/Whisper simulator frameworks and simulator-specific resources. A device IPA or an older iPhone-only build is invalid here. The repo's iOS 15 simulator workflow shows the native framework preparation; use the preinstalled modern iPad runtime instead of downloading iOS 15.
3. Run:

```sh
bash .github/scripts/run_lam_ipad_qa.sh "$SIM_UDID" "$SIM_APP" "$QA_ARTIFACTS/ipad"
```

The test opens real Chat, then the actual menu → Skills → Translate Live. It checks the stacked transcript in portrait, both columns and microphone/voice controls in landscape, and Chat after closing the cover while still in landscape. Four PNGs and a Maestro log are saved. The script verifies native iPad support and each PNG's orientation; visually review all four images for truncation and safe-area fit. An iPad multitasking window also falls back to one column when too narrow; that case still deserves a manual check.

This is a layout smoke test only: it never touches the microphone, grants no permissions and does not claim to verify audio capture, transcription quality, iPad OS features beyond those exercised, or a physical iPad.
