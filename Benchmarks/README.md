# Benchmark measurements

The three presets contain measurements of the supplied clips in assignment order. They carry no audio, video, images, copied credits, watermarks or text. They were generated on the development host with a reference-specific, human-assisted extractor. This documents reference analysis only. It does not validate the separate on-device analyzer or rendering fidelity.

| Preset | Video size | Video seconds | Frames decoded | Segments including outro | Samples saved | Audio onset candidates | Tempo candidate (BPM) | Platform card starts (s) |
|---|---|---:|---:|---:|---:|---:|---:|---:|
|01|512 × 512|17.333|520|23|211|35|65.9|13.333|
|02|512 × 640|22.633|679|23|251|43|96.8|none identified|
|03|512 × 512|43.268|1297|32|488|71|95.2|39.233|

Each stream has a nominal 30 FPS. Times in the presets use decoded video timestamps. Reference 01 has 17.365 seconds of audio. The presets stop at video end. The optional outro time marks a suggested trim. Audio above −60 dBFS continues into both platform cards, so a cut there may need an audio fade.

## Findings

Frame indices are zero-based, with end indices excluded.

- **01** opens with a localized reveal of a house, then tracking footage and a central caption. Frame 142 starts a rapid montage. The nine boundaries starting there recur 110–113 frames later. Mean absolute RGB difference at a fixed lag of 111 over frames 142–250 is 0.049 on a 0–1 scale. A few offset frames suggest the repeated passage is not perfectly aligned. The low-light hold begins at frame 362 (12.067 s), well before the platform card at 400. The next strongest tempo candidate is 130.4 BPM.
- **02** repeats at exactly 300 frames (10 s) across the detected boundaries from frame 79. Mean difference over frames 79–378 at that lag is 0.030. Low-chroma intervals [86,106) and [235,254) recur at [386,406) and [535,554). A horizontal smear interrupts the same scene around 4.47 s. Darkening at the end retains subject detail. Do not remove four seconds automatically.
- **03 contains strong flashing.** White [556,559), dark [559,565), then white [565,588) separate repeated passages. Another flash appears at [1154,1156). For a reduced-flash version, omit those brightness swings and use gentle fades. The first series of tilted cards on a light field passes through monochrome at [253,277), then changes to a wide inset with playback graphics. Mean difference over frames 4–555 compared with frames 591–1142 is 0.016 at a lag of 587 frames. The closing heart-and-script graphic precedes the platform outro. Trim around 38.1 s to omit that sequence too. Competing tempo candidates of 127.7 and 63.8 BPM are nearly as strong as 95.2.

## Reproduce

From this directory, with FFmpeg, ffprobe, Python 3, NumPy and SciPy installed, run the command below with paths to the same three files. The script writes all three presets here. It has manually chosen thresholds and boundaries specific to these files.

```sh
python extract.py "$REF1" "$REF2" "$REF3"
```

The extractor processes every frame at 96 pixels wide. It detects peaks in mean absolute RGB change, then adds or merges boundaries around reviewed card changes, flashes, smear effects and outros. Segments can represent effect changes within one source shot. Score is raw change magnitude. Mean luma below 0.035 identifies dark frames and above 0.90 identifies white frames. Gray intervals require mean RGB channel range below 0.025 and mean luma above 0.10. Color statistics describe the flattened frame, including borders and overlays.

Samples store these measurements about every third frame and at boundaries and large changes. Motion is a least-squares estimate from adjacent image gradients, reset per segment. Camera, subject and compositing motion are confounded. The estimate can drift by an entire frame width during a fast pan. Start with weak motion matching, review framing and adjust manually. Face width zero indicates no face measurement. No OCR, masks, original keyframes, exact effects, overlay layers or speed curves are inferred by this tool.

Audio measurements use 16 kHz mono PCM. Wave stores normalized RMS in roughly 50 ms bins. Beats stores peaks of positive spectral change on a 10 ms grid. These can include vocals and subdivisions or miss quiet beats. BPM uses the strongest local autocorrelation peak at 0.32–1.00 seconds. Neither measure establishes downbeat timing. No listening or ground-truth tempo validation is claimed.
