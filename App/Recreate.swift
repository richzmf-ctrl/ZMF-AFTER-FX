import SwiftUI
import PhotosUI

// Guided reference recreation: analyze a finished edit, optionally choose new audio,
// add replacement footage, choose what to copy and build an editable composition.
@MainActor struct Recreate:View {
    @ObservedObject var s:Studio
    @State private var reference = [PhotosPickerItem]()
    @State private var footage = [PhotosPickerItem]()

    private func step(_ n:Int,_ title:String,_ done:Bool) -> some View {
        HStack(spacing:10) {
            Image(systemName:done ? "checkmark.circle.fill" : "\(n).circle")
                .foregroundStyle(done ? .green : .purple).font(.title2)
            Text(title).font(.title3.bold())
        }.padding(.top,6)
    }
    private func note(_ text:String) -> some View {
        Text(text).font(.caption).foregroundStyle(.secondary)
    }
    private func load(_ items:[PhotosPickerItem],_ role:Role,_ label:String,_ clear:@escaping () -> Void) {
        guard !items.isEmpty else { return }
        s.run(label) {
            defer { clear() }
            for item in items {
                try Task.checkCancellation()
                guard let picked = try await item.loadTransferable(type:Picked.self)
                else { throw StudioError("Try saving this item to Files first.") }
                defer { try? FileManager.default.removeItem(at:picked.url.deletingLastPathComponent()) }
                try await s.receive([picked.url],role)
            }
        }
    }
    private var replacements:[Media] {
        s.media.filter { $0.kind != "audio" && s.selected.contains($0.file) && !s.sources.contains($0.file) }
    }
    private var songs:[Media] {
        s.media.filter { ($0.kind == "audio" || $0.file == s.song) && !s.sources.contains($0.file) }
    }

    var body:some View {
        Group {
            Text("Recreate an edit").font(.title2.bold())
            note("Import a finished edit. ZMF EditDNA measures its cuts, transitions, shakes, camera motion, color, text, overlays and beats, then rebuilds that structure with your own footage. Results are editable estimates, not the creator's original project.")

            step(1,"Reference edit",s.preset(s.timing) != nil)
            HStack {
                PhotosPicker(selection:$reference,maxSelectionCount:1,matching:.videos) {
                    Label("From Photos",systemImage:"film")
                }
                Button { s.request(.reference) } label:{ Label("From Files",systemImage:"folder") }
            }.buttonStyle(.bordered)
            if !s.presets.isEmpty {
                Picker("Reference",selection:$s.timing) {
                    Text("None").tag("")
                    ForEach(s.presets) { Text(s.name($0)).tag($0.id) }
                }
            }
            if let d = s.preset(s.timing) {
                Breakdown(d:d.dna)
                if let t = d.dna.outro {
                    Toggle(String(format:"Leave out the platform outro at %.2fs",t),isOn:$s.options.trim)
                }
            }

            step(2,"New audio (optional)",!s.song.isEmpty)
            Picker("Soundtrack",selection:$s.song) {
                Text("Silent").tag("")
                if let d = s.preset(s.timing), !d.source.isEmpty { Text("Reference's own audio").tag(d.source) }
                ForEach(songs) { Text($0.name).tag($0.file) }
            }
            Button { s.request(.song) } label:{ Label("Import a song from Files",systemImage:"music.note") }
                .buttonStyle(.bordered)
            if !s.song.isEmpty && s.song != s.preset(s.timing)?.source {
                Toggle("Snap reference cuts to the new song's beats",isOn:$s.options.snap)
                note("Cuts move only when a beat is within 0.15 s, so the reference rhythm is kept.")
            }
            note("Use audio you have the rights to. Without a soundtrack the export is silent.")

            step(3,"Your videos and photos",!replacements.isEmpty)
            HStack {
                PhotosPicker(selection:$footage,matching:.any(of:[.videos,.images])) {
                    Label("From Photos",systemImage:"photo.on.rectangle")
                }
                Button { s.request(.replacement) } label:{ Label("From Files",systemImage:"folder") }
            }.buttonStyle(.bordered)
            ForEach(replacements) { m in
                HStack {
                    Image(systemName:m.kind == "video" ? "video" : "photo")
                    Text(m.name).lineLimit(1)
                    Spacer()
                    Button { s.selected.remove(m.file) } label:{ Image(systemName:"xmark.circle") }
                        .accessibilityLabel("Remove \(m.name)")
                }.padding(10).background(.white.opacity(0.06),in:RoundedRectangle(cornerRadius:12))
            }
            if let d = s.preset(s.timing), !replacements.isEmpty {
                note("\(d.dna.shots.count) reference shots will be filled from \(replacements.count) replacements. Clips repeat when there are fewer replacements than shots. Close-ups, brightness and photo-versus-video shots are matched where measurable.")
            }

            step(4,"What to copy",false)
            Toggle("Transitions",isOn:$s.options.transitions)
            Toggle("Shakes",isOn:$s.options.shakes)
            Toggle("Overlays (VHS, sparkles, frames)",isOn:$s.options.overlays)
            Toggle("On-screen text",isOn:$s.options.text)
            HStack { Text("Color"); Slider(value:$s.options.color) }
            HStack { Text("Camera motion"); Slider(value:$s.options.movement) }
            TextField("Optional extra instructions, e.g. VHS second half",text:$s.options.prompt,axis:.vertical)
                .textFieldStyle(.roundedBorder)
            note("Review recognized text for creator names or watermarks before sharing.")

            Button {
                s.run("Recreating edit") { try await s.generate() }
            } label:{
                Label("Recreate with my footage",systemImage:"wand.and.stars").frame(maxWidth:.infinity)
            }
            .buttonStyle(.borderedProminent).controlSize(.large)
            .disabled(s.preset(s.timing) == nil || replacements.isEmpty)
            note("The result opens in Edit, where every cut, key, transition, overlay and text layer can be changed. Render a preview there to compare it side by side with the reference.")
        }
        .onChange(of:reference) { _,items in load(items,.reference,"Importing reference") { reference = [] } }
        .onChange(of:footage) { _,items in load(items,.replacement,"Importing footage") { footage = [] } }
    }
}

// Summary and event list of what analysis found in a reference.
struct Breakdown:View {
    var d:DNA
    private func stamp(_ t:Double) -> String {
        String(format:"%d:%05.2f",Int(t)/60,t.truncatingRemainder(dividingBy:60))
    }
    private func counted(_ names:[String]) -> String {
        let groups = Dictionary(grouping:names,by:{$0}).map { ($0.key,$0.value.count) }
        return groups.sorted { $0.1 > $1.1 || ($0.1 == $1.1 && $0.0 < $1.0) }
            .map { "\($0.0) ×\($0.1)" }.joined(separator:", ")
    }
    private func line(_ shot:Shot) -> String {
        let fx = shot.fx
        var line = stamp(shot.start) + "  " + (fx?.transition ?? "Cut")
        if let fx, fx.transition != "Cut" { line += String(format:" %.2fs (%.0f%%)",fx.fade,fx.evidence*100) }
        if let fx, fx.shake > 0 { line += String(format:"  shake %.2f",fx.shake) }
        if let fx, fx.overlay != "None" { line += "  " + fx.overlay }
        if fx?.still == true { line += "  still" }
        if shot.repeatOf != nil { line += "  repeat" }
        if !shot.text.isEmpty { line += "  “" + shot.text + "”" }
        return line
    }
    var body:some View {
        let effects = d.shots.compactMap(\.fx)
        let transitions = effects.map(\.transition).filter { $0 != "Cut" }
        let overlays = effects.map(\.overlay).filter { $0 != "None" }
        let shakes = effects.filter { $0.shake > 0 }.count
        let texts = d.shots.filter { !$0.text.isEmpty }.count
        let stills = effects.filter(\.still).count
        let vignette = effects.filter { $0.vignette > 0 }.count
        VStack(alignment:.leading,spacing:6) {
            Text(String(format:"%.2fs  •  %.0f fps  •  %d shots  •  %@",d.duration,d.fps,d.shots.count,
                        d.rhythm.bpm > 0 ? String(format:"~%.0f BPM",d.rhythm.bpm) : "tempo unknown"))
            if effects.isEmpty {
                Text("This preset has cuts, color and motion only. Analyze the video again in this version to detect transitions, shakes and overlays.")
                    .foregroundStyle(.orange)
            } else {
                Text("Transitions: " + (transitions.isEmpty ? "hard cuts only" : counted(transitions)))
                Text("Shakes: \(shakes) of \(d.shots.count) shots")
                Text("Overlays: " + (overlays.isEmpty ? "none detected" : counted(overlays)))
                Text("Text: \(texts) shots  •  Vignette: \(vignette) shots  •  Animated stills: \(stills)")
            }
            DisclosureGroup("Event timeline") {
                ForEach(d.shots.indices,id:\.self) { i in Text(line(d.shots[i])) }
                Text("Percentages are evidence margins from frame measurements, not probabilities. Footage that moves or changes light by itself can look like an effect.")
            }
        }
        .font(.caption.monospaced())
        .padding().frame(maxWidth:.infinity,alignment:.leading)
        .background(.black.opacity(0.4),in:RoundedRectangle(cornerRadius:14))
    }
}
