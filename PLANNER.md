# Building an edit

The local planner is a deterministic keyword fallback. It creates editable layers, markers and transform/color keys. You do not install a model. Unsupported words are ignored. Use one short instruction at a time. Review generated cuts and controls before export.

## Examples

- 25-second cinematic dark blue title "Almost home"
- 12s velocity water
- romantic hearts
- stronger shakes at 00:07
- remove text
- VHS second half

## Supported controls

| Phrase | Result |
| --- | --- |
| 25s, 25-second, 25 seconds | Original duration on creation. A timing reference takes precedence. |
| title "Name" | Animated opening title on creation. Renames targeted existing text on refinement. |
| velocity | Shorter default intervals, zoom transitions, decaying shake. Video playback speed stays unchanged. |
| cinematic | Longer default intervals, dips, vignette, contrast. |
| dreamy, romantic | Bloom, softer contrast. Romantic adds warmth and bokeh. |
| horror | Darkened shadows, dips, contrast, vignette and muted colors. |
| fantasy | Cooler tone, bloom and sparkles. |
| dark, cool, blue, warm, black and white, monochrome | Adjustment to the corresponding style values. |
| zoom, blur transition, dip, hard cut | Explicit transition choice. |
| smoother transitions | Longer fade parameter. Turns cuts into blur transitions. |
| shake, stronger shakes, weaker shakes | Set, increase or decrease shake on visual keys. |
| sparkles, VHS, bokeh, rain, snow, embers, dust, hearts, scrapbook, water | Set one overlay per layer. Scrapbook adds a frame. Water adds ripples. |
| remove text, remove overlays, remove shake | Remove on refinement. Use a separate instruction for adding effects. |

For refinements, append **first half** or **second half** to select whole layers by midpoint. Append **at 00:07** to select all unlocked layers covering that time. Duration and clip spacing apply only on creation. There is no general parsing of negation, multi-step direction or musical section names. A recognized keyword inside an unsupported instruction can still change the project.

## Reference effect detection

Analyzing a reference stores an effect estimate per shot (ShotFX) and a local shake level per frame. EditDNA files from earlier builds have no effect data. Analyze the video again to add it.

| Effect | Measured cue | Rebuilt as |
| --- | --- | --- |
| White flash | A shot edge at least 0.8 bright and 0.25 above the shot median | White flash transition |
| Dip | A shot edge at or below 0.06 brightness in a shot whose median is at least 0.12 | Dip transition. Fades do not split into extra cuts. |
| Blur, zoom blur, whip | First frame detail under half the shot median, with scale or horizontal travel deciding the variant | Blur, Zoom blur or Whip |
| Spin, zoom, punch | Over 6° rotation, or a scale change faster than the rest of the shot, in the first 0.3 s | Spin, Zoom or Punch |
| Shake | Displacement around a 0.1 s moving average, scaled to the renderer's shake | Per-key shake values |
| VHS | OCR finds PLAY, REC, clock times, AM/PM or years away from the center | VHS overlay. That text is not reused as a title. |
| Frame | Bright, uniform border ring around different content | Frame overlay |
| Sparkles | Small isolated highlights that flicker between frames | Sparkles overlay |
| Vignette | Corners darker than 0.6 of the center | Vignette on keys, scaled by color strength |
| Animated still | Content moves only as a whole | Prefers a photo replacement |

Evidence percentages are margins over each threshold, not probabilities. Footage with its own flashes, darkness, soft focus or handheld motion can be reported as an effect. Turn individual categories off in Recreate, or change any layer in Edit.

With a new song, **Snap reference cuts** moves a cut to the nearest beat within 0.15 s. Otherwise reference cuts are kept and the song supplies markers only.

## Reference matching

The timing preset supplies cut candidates rounded to the nearest output frame. Duplicate cuts collapse. The selected song supplies markers without moving reference cuts. Without a timing preset, markers guide cuts at the selected stride. Near-coincident markers are skipped. Large gaps use regular intervals.

For each segment, the planner scores media samples using face width, brightness, chroma, sharpness, available duration and a reuse penalty. A selected video moment becomes the segment midpoint where possible. Short video can hold on the final frame. This does not recognize characters, emotion, scene semantics or recurring sequences.

Hybrid matching selects a shot from each secondary preset using relative timeline position. That shot's motion or color samples are stretched to the primary segment. Per-shot displacement, rotation and scale are damped and padded to reduce exposed edges. Brightness, saturation, warmth and contrast use bounded adjustments relative to the selected replacement sample. Very dark or soft shot starts may suggest a dip or blur. These are weak cues. Footage content and camera motion can look like intentional effects. Inspect the generated keys and change transitions manually. Prompt keywords can override estimated properties.

OCR reuse is optional. Text containing @ or TikTok is skipped. Other logos or creator names can slip through. Review every text layer before sharing. Text uses estimated positions and a generated fade. Original typefaces, animation curves, masks, speed ramps and hidden source layers cannot be recovered by this planner.
