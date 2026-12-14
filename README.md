# ZMF AFTER FX 0.1.0 • Development build

ZMF Technologies · Zachary Froelicher · Native SwiftUI, iOS 17 and later

See BUILD.md for the hosted iOS build, signing and installation. See PLANNER.md for supported instructions and Benchmarks/README.md for reference measurements. This development build passed simulator tests. Device performance remains unverified. No Adobe software, subscription, model download, external inference service or media upload is required by the source.

## First edit and physical iPhone test

1. Use a signed build. Download any iCloud media to the phone before going offline. Enable airplane mode and turn off Wi-Fi. Import two local photos, two distinct videos and a song through Library. For comparison, import an authorized reference and tap Analyze. Estimated boundaries and audio energy appear in Create. Check the proposed outro against the original.
2. Check only replacement footage. Pick an analyzed source for Cuts & canvas, or preset 01, 02 or 03. Bundled presets include repeat links and have no comparison media. Use a different preset for Color or Motion. Choose music explicitly. Leave estimated text off initially. Build. Check that all visible sources are replacements. With Original selected instead, try '10s cinematic cool blue zoom'.
3. In Edit scrub, step frames, split and reorder layers. Add overlapping text. Adjust a key, its outgoing curve, a transition and saturation. Compare a rendered preview. Verify undo and redo. Snapshot, relaunch, reopen and verify persistence.
4. In Export select 1080, 30 fps, H.264. Check preflight, keep the app foregrounded and render. Save to Photos or share to Files before dismissing. Verify dimensions, framing, playability, transitions and audio alignment at the beginning, middle and end. Repeat with HEVC and cancellation. Log iOS version, input formats, layer count, elapsed analysis/render time, storage delta, thermal warnings and failures. Compare cut times against benchmark event lists. Device speed and memory use have not been measured.

## Acceptance record for [build 3](https://github.com/richzmf-ctrl/ZMF-AFTER-FX/actions/runs/49187468844)

Ten simulator tests passed with zero failures. The checks below describe their scope.

|Test|Result|
|---|---|
|A native compilation|Passed simulator and arm64 device compilation|
|B manual editing|Pending device|
|C analysis|Three host-generated timelines with human-assisted boundaries, separate handset algorithm untested|
|D replacement|Planner and bundled preset assignment tests passed with synthetic metadata. Full visual reconstruction pending|
|E prompts|Keyword strategy tests passed in simulator|
|F hybrid|Independent timebase test passed in simulator|
|G manual changes|Split test passed, interactive checks pending|
|H render|1080 × 1920 audio/video and transition tests passed in simulator|
|I offline|No network backend, airplane-mode test pending|
|J IPA|Unsigned IPA generated, checksum and arm64 verified. Signing untested|
|K performance|No physical device available|

## Scope and limitations

Four workspaces consolidate import, planning, editing and export. The renderer includes 61 named edge-effect variants plus Cut, ten overlays and four mask options. Many are single-layer entrance/exit effects. Dissolve needs overlapping layers. Variants share implementations and have limited independent controls. Video is silent unless audio is added separately. Rate is constant per layer, including hold and reverse for video. Splitting approximates nonlinear interpolation and restarts edge effects. Motion and grading use sampled estimates. OCR is sparse. Review any text before sharing. Reference playback follows the export periodically and can drift. Repeated media links are annotated in the benchmark presets only.

Projects store instructions and reference local files. Back up the contents of On My iPhone / ZMF After FX together. Close the app before removing obsolete project files or unused media and associated .asset sidecars through Files. Rendered files are temporary. Undo groups rapid edits and lasts for the editing session. The app limits timelines to two hours, JSON input to 48 MB and the encoder long edge to 4096 pixels. Performance may degrade much earlier. SDR output, random video frame access and per-frame segmentation can be slow or memory intensive. No guarantee of background completion.

Missing capabilities include full source-layer recovery, automatic identification of most effects, general conversational inference, comprehensive beat and lyric analysis, advanced masks/tracking, track mattes, nesting, variable speed curves, optical flow, LUTs, imported fonts, full audio automation, batch render queue, MOV output, automated post-render inspection, histogram comparison and similarity scoring. The requested 25 departments, 25 strategies and downloadable model manager are not implemented.

## Models

Vision supplies system face detection, OCR and person segmentation. The planner is deterministic. No downloadable model is used. Qwen3-0.6B is a candidate for future structured editing commands ([model card](https://huggingface.co/Qwen/Qwen3-0.6B), Apache 2.0). At 600 million parameters and four bits per weight, nominal storage alone is approximately 300 MB before metadata, buffers and context cache. iOS runtime compatibility, actual memory, accuracy and throughput have not been verified. Do not install it for this build.
