import SwiftUI
import AVFoundation
import ImageIO

struct Preset:Identifiable {
    let url:URL
    let dna:DNA
    var id:String {url.lastPathComponent}
    var source:String {
        let stem = url.deletingPathExtension().lastPathComponent
        return safeName(stem) ? stem : ""
    }
}

func writeJSON<T:Encodable>(_ item:T,_ url:URL) throws {
    try JSONEncoder().encode(item).write(to:url,options:.atomic)
}
func readJSON<T:Decodable>(_ url:URL) throws -> T {
    guard (try url.resourceValues(forKeys:[.fileSizeKey]).fileSize ?? Int.max) < 48_000_000
    else { throw StudioError("Editing file too large.") }
    return try JSONDecoder().decode(T.self,from:Data(contentsOf:url))
}

@MainActor final class Studio:ObservableObject {
    @Published var p = Project()
    @Published var media = [Media]()
    @Published var presets = [Preset]()
    @Published var projects = [Project]()
    @Published var selected = Set<String>()
    @Published var timing = ""
    @Published var grade = ""
    @Published var motion = ""
    @Published var song = ""
    @Published var page = 0
    @Published var time = 0.0
    @Published var options = Options()
    @Published var problem = ""
    @Published var stage = ""
    @Published var progress = 0.0
    @Published var playback:Playback?
    @Published var past = [Project]()
    @Published var future = [Project]()
    var task:Task<Void,Never>?
    private var last = Date.distantPast
    private var saver:Task<Void,Never>?
    var sources:Set<String> { Set(presets.map(\.source)) }
    func preset(_ id:String)->Preset? {presets.first{$0.id == id}}
    func name(_ d:Preset)->String {
        media.first{$0.file == d.source}?.name ?? d.url.deletingPathExtension().lastPathComponent
    }
    init() {
        do {
            let files = try FileManager.default.contentsOfDirectory(at:root,includingPropertiesForKeys:nil)
            let builtins = Bundle.main.urls(forResourcesWithExtension:"editdna",subdirectory:nil) ?? []
            for u in files + builtins {
                do {
                    switch u.pathExtension {
                    case "asset":
                        let m:Media = try readJSON(u)
                        if safeName(m.file), m.url.appendingPathExtension("asset") == u,
                           (0...86400).contains(m.duration) {media.append(m)}
                    case "zmfx":
                        let a:Project = try readJSON(u)
                        try a.check()
                        if a.url == u {projects.append(a)}
                    case "editdna": try addPreset(u)
                    default: break
                    }
                } catch {problem = "\(u.lastPathComponent) • \(error.localizedDescription)"}
            }
            if let a = projects.first(where:{$0.id.uuidString == UserDefaults.standard.string(forKey:"current")}) {p = a}
        } catch {problem = error.localizedDescription}
    }
    func addPreset(_ u:URL) throws {
        let d:DNA = try readJSON(u)
        try d.check()
        presets.removeAll{$0.id == u.lastPathComponent}
        presets.append(Preset(url:u,dna:d))
    }
    func save() throws {
        saver?.cancel()
        try p.check()
        try writeJSON(p,p.url)
        projects.removeAll{$0.id==p.id}
        projects.insert(p,at:0)
        UserDefaults.standard.set(p.id.uuidString,forKey:"current")
    }
    func flush() {
        do {try save()} catch {problem = error.localizedDescription}
    }
    func open(_ a:Project) throws {
        try a.check()
        if !p.layers.isEmpty || projects.contains(where:{$0.id == p.id}) {try save()}
        p = a; time = 0; past = []; future = []; last = .distantPast
        try save()
        page = 2
    }
    func change(_ a:Project, separate:Bool = false) {
        guard a != p else {return}
        do {try a.check()} catch {problem = error.localizedDescription; return}
        if separate || Date().timeIntervalSince(last)>0.35 {
            past.append(p)
            if past.count>40 {past.removeFirst()}
        }
        last = separate ? .distantPast : Date()
        future = []
        p = a
        time = min(time,a.duration)
        saver?.cancel()
        saver = Task {
            try? await Task.sleep(for:.milliseconds(350))
            if !Task.isCancelled {flush()}
        }
    }
    func history(_ redo:Bool) {
        if redo, let a = future.popLast() {past.append(p); p = a}
        if !redo, let a = past.popLast() {future.append(p); p = a}
        time = min(time,p.duration); last = .distantPast; flush()
    }
    func run(_ label:String,_ body:@escaping @MainActor () async throws -> Void) {
        guard task == nil else {return}
        progress = 0; stage = label
        task = Task {
            defer {stage = ""; task = nil}
            do {try await body()} catch {
                if !Task.isCancelled {problem = error.localizedDescription}
            }
        }
    }
    func background<T>(_ work:@escaping @Sendable () throws -> T) async throws -> T {
        let job = Task.detached(priority:.userInitiated,operation:{try work()})
        return try await withTaskCancellationHandler(operation:{try await job.value},onCancel:{job.cancel()})
    }
    func ingest(_ u:URL) async throws {
        let scoped = u.startAccessingSecurityScopedResource()
        defer {if scoped {u.stopAccessingSecurityScopedResource()}}
        let ext = u.pathExtension.lowercased()
        if ext == "zmfx" {
            var a:Project = try readJSON(u)
            a.id = UUID(); try open(a); return
        }
        if ext == "editdna" {
            let dna:DNA = try readJSON(u)
            try dna.check()
            let dest = root.appendingPathComponent("Preset-\(UUID().uuidString.prefix(8)).editdna")
            try writeJSON(dna,dest); try addPreset(dest)
            timing = dest.lastPathComponent; page = 1; return
        }
        let m = try await background { () throws -> Media in
            let file = UUID().uuidString+"."+ext
            guard safeName(file), ext != "asset" else {throw StudioError("Unknown file extension.")}
            let dest = root.appendingPathComponent(file)
            try FileManager.default.copyItem(at:u,to:dest)
            do {
                var item = Media(file:file,kind:"photo",name:u.lastPathComponent,duration:0)
                if CGImageSourceCreateWithURL(dest as CFURL,nil) == nil {
                    let asset = AVURLAsset(url:dest)
                    item.duration = asset.duration.seconds
                    guard item.duration>0, item.duration<=86400 else {throw StudioError("Unreadable or unsupported media.")}
                    item.kind = asset.tracks(withMediaType:.video).isEmpty ? "audio" : "video"
                }
                try writeJSON(item,dest.appendingPathExtension("asset"))
                return item
            } catch {try? FileManager.default.removeItem(at:dest); throw error}
        }
        media.append(m)
        if m.kind == "audio" {song = m.file} else {selected.insert(m.file)}
    }
    func analyze(_ m:Media) {
        run("EditDNA • Frames & sound") {
            let dna = try await self.background {
                try Analysis.reference(m.url) {v in Task { @MainActor in self.progress = v }}
            }
            try Task.checkCancellation()
            try dna.check()
            let u = m.url.appendingPathExtension("editdna")
            try writeJSON(dna,u); try self.addPreset(u)
            self.selected.remove(m.file); self.timing = u.lastPathComponent; self.page = 1
        }
    }
    func generate() async throws {
        let music = media.first{$0.file == song}
        let base = preset(timing)
        var rhythm = base?.dna.rhythm ?? Rhythm()
        if let music {rhythm = try await background {try Analysis.audio(music.url)}}
        var assets = [Media]()
        for i in media.indices where selected.contains(media[i].file) && !sources.contains(media[i].file) {
            try Task.checkCancellation()
            stage = "Framing • \(media[i].name)"
            if media[i].samples.isEmpty {
                let url = media[i].url
                let samples = try await background {try Analysis.footage(url)}
                media[i].samples = samples
                try writeJSON(media[i],url.appendingPathExtension("asset"))
            }
            assets.append(media[i])
        }
        stage = "Building keyframes"
        let colors = preset(grade)?.dna, movement = preset(motion)?.dna
        let settings = options, replacements = assets, beats = rhythm
        var result = try await background {
            try Planner.make(replacements,base?.dna,colors,movement,music,beats,settings)
        }
        result.reference = base?.source ?? ""
        try Task.checkCancellation()
        try open(result)
    }
    func render(_ size:Int,_ hevc:Bool) async throws {
        try save()
        let u = try await Render.export(p,size,hevc) {v in Task { @MainActor in self.progress = v }}
        playback = Playback(url:u,reference:p.reference)
    }
}
struct Playback:Identifiable {
    let id = UUID()
    let url:URL
    let reference:String
}
