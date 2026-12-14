# ZMF AFTER FX 0.1.0 • Development build

ZMF Technologies · Zachary Froelicher · Native SwiftUI, iOS 17 and later

See BUILD.md for the hosted iOS build, signing and installation. See PLANNER.md for supported instructions and Benchmarks/README.md for reference measurements. This is an unverified development build. No Adobe software, subscription, model download, external inference service or media upload is required by the source.

## Recreate an edit with your own footage

The Recreate tab opens first.

1. **Reference edit.** Pick a finished edit from Photos or Files. ZMF EditDNA measures every frame for cuts, transitions, shakes, camera motion, color, vignette, on-screen text, VHS/frame/sparkle overlays, animated stills and beats. The breakdown shows counts and an event timeline. Each event has an evidence percentage.
2. **New audio (optional).** Keep it silent, reuse the reference's own sound or import a song from Files. With a new song you can snap reference cuts to beats within 0.15 s.
3. **Your videos and photos.** Add replacements from Photos or Files. Each reference shot gets the best-matching replacement by face size, brightness, color and photo-versus-video. Clips repeat when there are fewer replacements than shots.
4. **What to copy.** Switch transitions, shakes, overlays and text on or off. Set color and camera-motion strength and add optional keyword instructions. Tap **Recreate with my footage**.

The result opens in Edit as ordinary layers and keys, so every detected value can be changed. Render a preview to see it beside the reference. Detection is heuristic. It maps what it measures onto the closest of the app's own effects and cannot recover the creator's original project, fonts or effect settings. See PLANNER.md for what each detector looks for.

## First edit and physical iPhone test

1. Use a signed build. Download any iCloud media to the phone before going offline. Enable airplane mode and turn off Wi-Fi. Import two local photos, two distinct videos and a song through Library. For comparison, import an authorized reference and tap Analyze. Estimated boundaries and audio energy appear in Create. Check the proposed outro against the original.
2. Check only replacement footage. Pick an analyzed source for Cuts & canvas, or preset 01, 02 or 03. Bundled presets include repeat links and have no comparison media. Use a different preset for Color or Motion. Choose music explicitly. Leave estimated text off initially. Build. Check that all visible sources are replacements. With Original selected instead, try '10s cinematic cool blue zoom'.
3. In Edit scrub, step frames, split and reorder layers. Add overlapping text. Adjust a key, its outgoing curve, a transition and saturation. Compare a rendered preview. Verify undo and redo. Snapshot, relaunch, reopen and verify persistence.
4. In Export select 1080, 30 fps, H.264. Check preflight, keep the app foregrounded and render. Save to Photos or share to Files before dismissing. Verify dimensions, framing, playability, transitions and audio alignment at the beginning, middle and end. Repeat with HEVC and cancellation. Log iOS version, input formats, layer count, elapsed analysis/render time, storage delta, thermal warnings and failures. Compare cut times against benchmark event lists. Device speed and memory use have not been measured.

## Acceptance record

Recorded from GitHub Actions run 49187535311 (macos-15 runner, Xcode 16.4, iPhoneSimulator 18.5 SDK, commit 97e98e8). Simulator results do not prove device behavior.

|Test|Result|
|---|---|
|A native compilation|Passed. The app and its test target compile. The Release arm64 iPhoneOS archive succeeded.|
|B manual editing|Pending device|
|C analysis|Three host-generated timelines with human-assisted boundaries. The audio onset/tempo and photo color analysis tests passed on the simulator. In run 49194534137 (commit 6c60c01), a round-trip test rendered a dip and a level 0.7 shake. Analysis on the simulator found the dip at 1.50 s (0.23 s versus 0.30 s rendered) and shake 0.73. Real TikTok references on a device are untested.|
|D replacement|Planner and bundled preset XCTests passed on the simulator|
|E prompts|Keyword strategy and scoped refinement tests passed on the simulator|
|F hybrid|Independent timebase test passed on the simulator|
|G manual changes|Split test passed. Interactive checks pending.|
|H render|The 1080 × 1920 audio/video export and transition preview tests passed on the simulator. Hardware encoder on a device is untested.|
|I offline|No network backend. Airplane-mode test pending.|
|J IPA|Unsigned ZMFAfterFX-V0.1.0.ipa built, checked (arm64, bundle ID, version, presets, ZIP integrity, SHA-256) and uploaded as the ZMFAfterFX-unsigned artifact. Signing and installation are untested.|
|K performance|No physical device available|

## Scope and limitations

Five workspaces cover guided recreation, import, planning, editing and export. The renderer includes 61 named edge-effect variants plus Cut, ten overlays and four mask options. Many are single-layer entrance/exit effects. Dissolve needs overlapping layers. Variants share implementations and have limited independent controls. Video is silent unless audio is added separately. Rate is constant per layer, including hold and reverse for video. Splitting approximates nonlinear interpolation and restarts edge effects. Motion and grading use sampled estimates. OCR is sparse. Review any text before sharing. Reference playback follows the export periodically and can drift. Repeated media links are annotated in the benchmark presets only.

Projects store instructions and reference local files. Back up the contents of On My iPhone / ZMF After FX together. Close the app before removing obsolete project files or unused media and associated .asset sidecars through Files. Rendered files are temporary. Undo groups rapid edits and lasts for the editing session. The app limits timelines to two hours, JSON input to 48 MB and the encoder long edge to 4096 pixels. Performance may degrade much earlier. SDR output, random video frame access and per-frame segmentation can be slow or memory intensive. No guarantee of background completion.

Effect detection covers white flash, dip to black, blur, zoom blur, whip, spin, zoom/punch, shake, VHS text, white frames, sparkles, vignette and animated stills. Dissolves, slides, wipes, masks, glitches, color flashes, particle types other than sparkles, text animation styles and speed ramps are not identified. Missing capabilities include full source-layer recovery, general conversational inference, comprehensive beat and lyric analysis, advanced masks/tracking, track mattes, nesting, variable speed curves, optical flow, LUTs, imported fonts, full audio automation, batch render queue, MOV output, automated post-render inspection, histogram comparison and similarity scoring. The requested 25 departments, 25 strategies and downloadable model manager are not implemented.

## Models

Vision supplies system face detection, OCR and person segmentation. The planner is deterministic. No downloadable model is used. Qwen3-0.6B is a candidate for future structured editing commands ([model card](https://huggingface.co/Qwen/Qwen3-0.6B), Apache 2.0). At 600 million parameters and four bits per weight, nominal storage alone is approximately 300 MB before metadata, buffers and context cache. iOS runtime compatibility, actual memory, accuracy and throughput have not been verified. Do not install it for this build.
