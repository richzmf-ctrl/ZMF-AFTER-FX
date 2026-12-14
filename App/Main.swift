import SwiftUI
import PhotosUI
import CoreTransferable
import UniformTypeIdentifiers
import AVKit

@main struct AfterFX:App {
    var body:some Scene { WindowGroup { Desk().preferredColorScheme(.dark).tint(.cyan) } }
}

struct Picked:Transferable {
    let url:URL
    static func copy(_ item:ReceivedTransferredFile) throws -> Picked {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        let dest = folder.appendingPathComponent(item.file.lastPathComponent)
        try FileManager.default.copyItem(at:item.file,to:dest)
        return Picked(url:dest)
    }
    static var transferRepresentation:some TransferRepresentation {
        FileRepresentation(importedContentType:.movie) {try copy($0)}
        FileRepresentation(importedContentType:.image) {try copy($0)}
    }
}

@MainActor struct Desk:View {
    @StateObject private var s = Studio()
    @State private var files = false
    @State private var picked = [PhotosPickerItem]()
    @State private var command = ""
    @State private var size = 1080
    @State private var hevc = false
    @Environment(\.scenePhase) private var phase
    var project:Binding<Project> {Binding(get:{s.p},set:{s.change($0)})}
    var body:some View {
        VStack(spacing:8) {
            HStack {
                Image(systemName:"square.stack.3d.up.fill").foregroundStyle(.cyan)
                Text("ZMF  /  AFTER FX").font(.headline.bold())
                Spacer()
                Text("LOCAL   •   0.1").font(.caption.monospaced()).foregroundStyle(.secondary)
            }
            Picker("Workspace",selection:$s.page) {
                Text("Library").tag(0); Text("Create").tag(1)
                Text("Edit").tag(2); Text("Export").tag(3)
            }.pickerStyle(.segmented)
            ScrollView {
                VStack(alignment:.leading,spacing:18) {
                    switch s.page {
                    case 0: library
                    case 1: create
                    case 2: edit
                    default: exportPanel
                    }
                }.padding(.vertical)
            }.id(s.page).scrollDismissesKeyboard(.interactively)
        }
        .padding(.horizontal)
        .background(LinearGradient(colors:[Color(red:0.13,green:0.08,blue:0.24),Color(white:0.055),.black],startPoint:.topLeading,endPoint:.bottomTrailing).ignoresSafeArea())
        .disabled(!s.stage.isEmpty)
        .overlay {
            if !s.stage.isEmpty {
                VStack(spacing:16) {
                    Text(s.stage).font(.headline)
                    if s.progress>0 {ProgressView(value:min(1,s.progress))} else {ProgressView()}
                    Button("Cancel") {s.task?.cancel()}
                }.padding(32).background(.regularMaterial,in:RoundedRectangle(cornerRadius:24)).padding()
            }
        }
        .fileImporter(isPresented:$files,allowedContentTypes:[.image,.movie,.audio,.json],allowsMultipleSelection:true) {result in
            s.run("Importing files") {
                for url in try result.get() {try Task.checkCancellation(); try await s.ingest(url)}
            }
        }
        .onChange(of:picked) {_,items in
            guard !items.isEmpty else {return}
            s.run("Importing Photos") {
                defer {picked = []}
                for item in items {
                    try Task.checkCancellation()
                    guard let source = try await item.loadTransferable(type:Picked.self)
                    else {throw StudioError("Try saving this item to Files first.")}
                    defer {try? FileManager.default.removeItem(at:source.url.deletingLastPathComponent())}
                    try await s.ingest(source.url)
                }
            }
        }
        .sheet(item:$s.playback) {Screen(item:$0)}
        .alert("Studio notice",isPresented:Binding(get:{!s.problem.isEmpty},set:{if !$0 {s.problem = ""}})) {
            Button("OK"){s.problem = ""}
        } message:{Text(s.problem)}
        .onChange(of:phase) {_,v in if v != .active && !s.p.layers.isEmpty {s.flush()}}
    }
    func heading(_ label:String)->some View {Text(label).font(.title2.bold())}
    func note(_ label:String)->some View {Text(label).font(.caption).foregroundStyle(.secondary)}
    func open(_ p:Project) {do {try s.open(p)} catch {s.problem = error.localizedDescription}}
    var library:some View {
        Group {
            heading("Source library")
            HStack {
                PhotosPicker(selection:$picked,matching:.any(of:[.videos,.images])) {Label("Photos",systemImage:"photo")}
                Button {files = true} label:{Label("Files",systemImage:"folder")}
            }.buttonStyle(.bordered)
            note("Check replacements for Create. Analyze a video to reserve it as a reference. Imports are copied to On My iPhone. Use only media you may edit.")
            ForEach(s.media) {m in
                HStack {
                    if m.kind != "audio" && !s.sources.contains(m.file) {
                        Button {
                            if s.selected.contains(m.file) {s.selected.remove(m.file)}
                            else {s.selected.insert(m.file)}
                        } label:{Image(systemName:s.selected.contains(m.file) ? "checkmark.circle.fill":"circle")}
                    }
                    VStack(alignment:.leading) {
                        Text(m.name).lineLimit(1)
                        note(s.sources.contains(m.file) ? "Reference":m.kind)
                    }
                    Spacer()
                    if m.kind == "video" {Button("Analyze"){s.analyze(m)}}
                }.padding(12).background(.white.opacity(0.06),in:RoundedRectangle(cornerRadius:14))
            }
            Button("Create with \(s.selected.count) replacements →"){s.page = 1}
            Divider()
            heading("Projects")
            Button("New blank composition"){open(Project())}
            ForEach(s.projects) {a in
                Button {open(a.id == s.p.id ? s.p : a)} label:{
                    HStack {Text(a.name); Spacer(); note(String(format:"%d layers  •  %.2fs",a.layers.count,a.duration))}
                }
            }
        }
    }
    func choose(_ title:String,_ value:Binding<String>,_ fallback:String)->some View {
        HStack {
            Text(title); Spacer()
            Picker(title,selection:value) {
                Text(fallback).tag("")
                ForEach(s.presets){d in Text(s.name(d)).tag(d.id)}
            }
        }
    }
    var create:some View {
        Group {
            heading("Compose with EditDNA")
            choose("Cuts & canvas",$s.timing,"Original")
            if let d = s.preset(s.timing) {
                Details(d:d)
                if let t = d.dna.outro {
                    Toggle(String(format:"Trim possible outro at %.2fs",t),isOn:$s.options.trim)
                }
                Toggle("Include estimated text",isOn:$s.options.text)
                note("Review OCR for unwanted words and creator marks before sharing.")
            } else {
                Stepper("Length • \(Int(s.options.duration))s",value:$s.options.duration,in:1...300)
                Picker("Onset spacing",selection:$s.options.stride) {
                    ForEach([1,2,4],id:\.self){Text("Every \($0)").tag($0)}
                }.pickerStyle(.segmented)
            }
            Group {
                choose("Color",$s.grade,"Follow cuts")
                Slider(value:$s.options.color).accessibilityLabel("Color match strength")
                choose("Motion",$s.motion,"Follow cuts")
                Slider(value:$s.options.movement).accessibilityLabel("Motion match strength")
                note("Sliders control match strength. Motion can come from a subject or camera. Cuts, effects and grading are estimates.")
                Picker("Soundtrack",selection:$s.song) {
                    Text("Silent").tag("")
                    ForEach(s.media.filter{$0.kind != "photo"}) {Text($0.name).tag($0.file)}
                }
                note("Choose authorized audio only. Video layers are silent. Reference cuts take priority over new song timing.")
            }
            heading("Creative instructions")
            TextField("25s cinematic cool blue zoom",text:$s.options.prompt,axis:.vertical).textFieldStyle(.roundedBorder)
            note("Rule-based • Try velocity, dreamy, dark, shake, sparkles, VHS or title \"Midnight\". Unsupported wording may be ignored. No model download.")
            Button("Build new composition"){s.run("BeatSync • Audio"){try await s.generate()}}
                .buttonStyle(.borderedProminent).disabled(s.selected.isEmpty)
            if s.selected.isEmpty {note("Select replacement photos or videos in Library.")}
        }
    }
    var edit:some View {
        Group {
            HStack {
                TextField("Project name",text:project.name)
                Button {s.history(false)} label:{Image(systemName:"arrow.uturn.backward")}.disabled(s.past.isEmpty)
                Button {s.history(true)} label:{Image(systemName:"arrow.uturn.forward")}.disabled(s.future.isEmpty)
                Button("Snapshot") {
                    var a = s.p; a.id = UUID(); a.name += " copy"; open(a)
                }
            }
            HStack {
                Menu(String(format:"Canvas %.2f",s.p.ratio)) {
                    ForEach(["9:16","16:9","1:1","4:5","5:4"],id:\.self) {label in
                        Button(label) {
                            let pair = label.split(separator:":").compactMap{Double($0)}
                            project.ratio.wrappedValue = pair[0]/pair[1]
                        }
                    }
                }
                Spacer()
                Button("Render preview"){s.run("Preview • 480"){try await s.render(480,false)}}.disabled(s.p.layers.isEmpty)
            }
            Monitor(p:s.p,time:s.time)
            Timeline(p:project,time:$s.time,media:s.media.filter{!s.sources.contains($0.file)})
            Divider()
            note("Rule-based refinement • Try stronger shakes, remove text, cool blue second half or VHS at 00:07. Review changes with Undo.")
            HStack {
                TextField("Refine layers",text:$command).textFieldStyle(.roundedBorder)
                Button("Apply") {
                    do {s.change(try Planner.refine(s.p,command),separate:true)}
                    catch {s.problem = error.localizedDescription}
                }
            }
        }
    }
    var exportPanel:some View {
        Group {
            heading(s.p.name)
            Picker("Short edge",selection:$size) {
                ForEach([480,720,1080,1440,2160],id:\.self){Text(String($0)).tag($0)}
            }.pickerStyle(.segmented)
            Picker("Frame rate",selection:project.fps) {
                ForEach([24,25,30,60],id:\.self){Text("\($0) fps").tag($0)}
            }.pickerStyle(.segmented)
            Toggle("HEVC • Off uses H.264",isOn:$hevc)
            Stepper("Mbps • \(s.p.bitrate == 0 ? "Auto":String(s.p.bitrate))",value:project.bitrate,in:0...100)
            Diagnostics(p:s.p,media:s.media)
            note("Rapid cuts, flashes and shakes may affect photosensitive viewers. Review before sharing. Keep the app open during export. Large canvases may exceed encoder limits.")
            Button("Reduce flashes on unlocked layers") {
                var a = s.p
                for i in a.layers.indices where !a.layers[i].locked && a.layers[i].kind != "audio" {
                    a.layers[i].transition = "Cut"
                    a.layers[i].overlay = "None"
                    for j in a.layers[i].keys.indices {
                        a.layers[i].keys[j].value.exposure = 0
                        a.layers[i].keys[j].value.bloom = 0
                        a.layers[i].keys[j].value.contrast = 1
                    }
                }
                s.change(a,separate:true)
            }
            note("Clears transitions and overlays, resets exposure, contrast and bloom. Source flashes and rapid cuts can remain. Undo in Edit.")
            Button("Render MP4"){s.run("RenderFX • MP4"){try await s.render(size,hevc)}}.buttonStyle(.borderedProminent).disabled(s.p.layers.isEmpty)
            ShareLink("Share project instructions",item:s.p.url).onAppear{s.flush()}
            note("Projects reference local media by filename. Copy those files separately to restore elsewhere.")
        }
    }
}
