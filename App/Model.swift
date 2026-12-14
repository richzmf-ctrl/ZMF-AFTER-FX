import Foundation

struct Style: Codable, Equatable {
    var x = 0.0, y = 0.0, scale = 1.0, rotation = 0.0, opacity = 1.0
    var saturation = 1.0, exposure = 0.0, contrast = 1.0, warmth = 0.0
    var blur = 0.0, bloom = 0.0, vignette = 0.0, shake = 0.0
}
struct Key: Codable, Equatable {
    var t: Double // normalized 0...1
    var value = Style()
    var curve = "Smooth" // outgoing
    var a = 0.0, b = 1.0
}
struct Layer: Codable, Equatable, Identifiable {
    var id = UUID()
    var kind: String // video photo audio text
    var file = "" // UUID.ext relative to root
    var start = 0.0, length = 3.0, offset = 0.0, speed = 1.0
    var title = "", transition = "Cut", overlay = "None", mask = "None"
    var fade = 0.25, volume = 1.0
    var hidden = false, locked = false
    var keys = [Key(t:0), Key(t:1)]
    // func style(_ t:Double)->Style normalized
}
struct Project: Codable, Equatable, Identifiable {
    var id = UUID()
    var name = "Untitled", ratio = 9.0/16, fps = 30
    var layers = [Layer]() // back to front
    var markers = [Double]()
    var reference = ""
    var bitrate = 0
    var duration:Double { layers.map{$0.start+$0.length}.max() ?? 0 }
}
struct Sample: Codable {
    var time:Double // absolute seconds
    var light = 0.5, chroma = 0.2, warmth = 0.0, contrast = 0.2 // mean luma, max-min rgb, r-b, std luma
    var x = 0.0, y = 0.0, scale = 1.0, rotation = 0.0 // cumulative per shot, fractions right/down, degrees clockwise
    var face = 0.0 // face width fraction
    var sharp = 0.0
    var shake:Double? // estimated renderer shake level 0...1 from local frame jitter
}
// Effects estimated for one reference shot. Optional in Shot so older EditDNA files still load.
struct ShotFX: Codable, Equatable {
    var transition = "Cut" // renderer transition that best matches the shot boundary
    var fade = 0.0 // seconds of visible boundary effect
    var evidence = 0.0 // 0...1 heuristic margin, not a probability
    var shake = 0.0 // peak estimated shake level 0...1
    var overlay = "None"
    var vignette = 0.0
    var still = false // content moves only as a whole, like an animated photo
}
struct Shot: Codable {
    var start:Double, score:Double // raw change score
    var samples:[Sample]
    var text = "", tx = 0.0, ty = 0.0 // center offsets
    var repeatOf:Double?
    var fx:ShotFX?
}
struct Rhythm: Codable {
    var beats = [Double](), wave = [Double](), bpm = 0.0
}
struct DNA: Codable {
    var duration:Double, ratio:Double, fps:Double
    var shots:[Shot]
    var rhythm = Rhythm()
    var outro:Double?
}

let root = FileManager.default.urls(for:.documentDirectory, in:.userDomainMask)[0]

struct Media: Codable, Identifiable {
    var file:String, kind:String, name:String, duration:Double
    var samples = [Sample]()
    var id:String {file}
    var url:URL {root.appendingPathComponent(file)}
}

struct StudioError: LocalizedError {
    let message:String
    init(_ message:String) { self.message = message }
    var errorDescription:String? {message}
}

extension Style {
    static let ranges: [(WritableKeyPath<Style,Double>,ClosedRange<Double>)] = [
        (\.x,-1...1),(\.y,-1...1),(\.scale,0.1...5),(\.rotation,-360...360),
        (\.opacity,0...1),(\.saturation,0...3),(\.exposure,-3...3),(\.contrast,0...3),
        (\.warmth,-1...1),(\.blur,0...1),(\.bloom,0...1),(\.vignette,0...1),(\.shake,0...1)]
}

extension Layer {
    func style(_ t:Double) -> Style {
        guard let i = keys.lastIndex(where:{$0.t <= t}) else {return keys.first?.value ?? Style()}
        let k = keys[i]
        guard i+1 < keys.count else {return k.value}
        let n = keys[i+1]
        let u = (t-k.t)/(n.t-k.t), v = 1-u
        let w:Double
        switch k.curve {
        case "Hold": return k.value
        case "In": w = u*u
        case "Out": w = 1-v*v
        case "Smooth": w = u*u*(3-2*u)
        case "Custom": w = 3*v*u*(v*k.a+u*k.b)+u*u*u
        default: w = u
        }
        var result = k.value
        for (path,_) in Style.ranges {
            result[keyPath:path] += w*(n.value[keyPath:path]-k.value[keyPath:path])
        }
        return result
    }
}

func safeName(_ file:String) -> Bool {
    let parts = file.components(separatedBy: ".")
    return parts.count == 2 && UUID(uuidString:parts[0]) != nil &&
        parts[1].range(of:"^[a-zA-Z0-9]{1,12}$",options:.regularExpression) != nil
}

extension Project {
    var url:URL {root.appendingPathComponent(id.uuidString+".zmfx")}
    func check() throws {
        guard (0.25...4).contains(ratio), [24,25,30,60].contains(fps),
              (0...200).contains(bitrate), reference.isEmpty || safeName(reference),
              markers.allSatisfy({(0...7200).contains($0)}),
              Set(layers.map(\.id)).count == layers.count else { throw StudioError("Invalid composition.") }
        for l in layers {
            guard ["photo","video","audio","text"].contains(l.kind),
                  l.kind == "text" ? l.file.isEmpty : safeName(l.file),
                  l.start >= 0, l.length > 0, l.start+l.length <= 7200.001,
                  (0...86400).contains(l.offset), (-6...6).contains(l.speed),
                  (0...1).contains(l.volume), (0...2).contains(l.fade),
                  Render.transitions.contains(l.transition), Render.overlays.contains(l.overlay),
                  Render.masks.contains(l.mask), !l.keys.isEmpty, l.title.count <= 4096
            else {throw StudioError("Unsupported layer or timing. Check media, duration and effects.")}
            var last = -1.0
            for k in l.keys {
                guard k.t > last, (0...1).contains(k.t), (0...1).contains(k.a), (0...1).contains(k.b),
                      ["Linear","Smooth","Hold","In","Out","Custom"].contains(k.curve),
                      Style.ranges.allSatisfy({$0.1.contains(k.value[keyPath:$0.0])})
                else {throw StudioError("Invalid animation key.")}
                last = k.t
            }
        }
    }
}
extension DNA {
    func check() throws {
        let error = StudioError("Invalid or unsupported EditDNA file.")
        guard duration > 0, duration <= 7200, fps > 0, fps <= 1000,
              (0.25...4).contains(ratio), shots.first?.start == 0,
              (outro ?? duration) > 0, (outro ?? duration) <= duration,
              (0...1000).contains(rhythm.bpm),
              rhythm.wave.allSatisfy({abs($0) <= 10}),
              rhythm.beats.allSatisfy({(0...7200).contains($0)}) else {throw error}
        var previous = -1.0
        for shot in shots {
            guard shot.start > previous, shot.start < duration, !shot.samples.isEmpty,
                  abs(shot.tx)<=1, abs(shot.ty)<=1, abs(shot.score)<1e6 else {throw error}
            previous = shot.start
            if let fx = shot.fx {
                guard Render.transitions.contains(fx.transition), Render.overlays.contains(fx.overlay),
                      (0...2).contains(fx.fade), (0...1).contains(fx.evidence),
                      (0...1).contains(fx.shake), (0...1).contains(fx.vignette) else {throw error}
            }
            for s in shot.samples {
                let numbers = [s.time,s.light,s.chroma,s.warmth,s.contrast,s.x,s.y,s.scale,s.rotation,s.face,s.sharp]
                guard numbers.allSatisfy({abs($0)<1e6}), (0...1).contains(s.shake ?? 0) else {throw error}
            }
        }
    }
}
