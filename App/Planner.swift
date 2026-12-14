import Foundation

struct Options {
    var prompt = "", duration = 20.0, color = 0.7, movement = 0.7
    var text = false, trim = true, stride = 2
    // Copy estimated reference effects. Prompt keywords applied afterwards can still override them.
    var transitions = true, shakes = true, overlays = true
    var snap = false // move reference cuts to nearby beats of a newly selected song
}

private struct PlanError: LocalizedError {
    let message:String
    var errorDescription:String? { message }
    init(_ message:String) { self.message = message }
}

private func limit(_ x:Double, _ low:Double, _ high:Double) -> Double {
    min(high, max(low, x))
}

// Local keyword fallback. No model output or user script is executed.
private struct Brief {
    var words:String
    var title:String?
    var tokens = Set<String>()
    init(_ raw:String) {
        var clean = raw.replacingOccurrences(of:"“", with:"\"").replacingOccurrences(of:"”", with:"\"")
        if let r = clean.range(of:#"(?i)\btitle\s+"[^"]+""#, options:.regularExpression) {
            let span = clean[r]
            let sections = String(span).components(separatedBy:"\"")
            if sections.count >= 3 { title = String(sections[1].prefix(120)) }
            clean.removeSubrange(r)
        }
        words = " " + clean.lowercased().replacingOccurrences(
            of:#"[^a-z0-9.:]+"#, with:" ", options:.regularExpression) + " "
        let parts = words.split { $0 == " " || $0 == "." }
        for i in parts.indices {
            for n in 1...min(3,parts.count-i) {
                tokens.insert(parts[i..<(i+n)].joined(separator:" "))
            }
        }
    }
    func has(_ token:String) -> Bool {
        tokens.contains(token)
    }
    var duration:Double? {
        guard let r = words.range(of:#"\b\d+(?:\.\d+)?(?=\s*(?:seconds?|secs?|s)\b)"#,
                                  options:.regularExpression) else { return nil }
        return Double(words[r])
    }
    func targets(_ l:Layer, _ total:Double) -> Bool {
        let mid = l.start + l.length/2
        if has("first half") { return mid < total/2 }
        if has("second half") { return mid >= total/2 }
        if let r = words.range(of:#"\b\d+:\d{2}(?:\.\d+)?\b"#, options:.regularExpression) {
            let parts = words[r].split(separator:":")
            guard let m = Double(parts[0]), let s = Double(parts[1]), s < 60 else { return false }
            let at = m*60 + s
            return l.start <= at && at < l.start + l.length
        }
        return !words.contains(":")
    }
    var removing:Bool { has("remove") || has("no") || has("without") }
    var shaking:Bool { has("shake") || has("shakes") }
    var overlay:String? {
        let pairs = [("sparkles","Sparkles"),("vhs","VHS"),("bokeh","Bokeh"),("rain","Rain"),
                     ("snow","Snow"),("embers","Embers"),("dust","Dust"),("hearts","Hearts"),
                     ("scrapbook","Frame"),("water","Ripples")]
        return pairs.first { has($0.0) }?.1
    }
    func apply(_ layer:inout Layer) {
        let cinematic = has("cinematic")
        let fast = has("velocity")
        let soft = has("dreamy") || has("romantic")
        let scary = has("horror")
        let magic = has("fantasy")
        if !removing {
            if soft { layer.transition = "Bloom" }
            if cinematic || scary { layer.transition = "Dip" }
            if fast || has("zoom") { layer.transition = "Zoom" }
            if has("blur transition") { layer.transition = "Blur" }
            if has("dip") { layer.transition = "Dip" }
            if has("hard cut") { layer.transition = "Cut" }
            if has("smoother") && (has("transition") || has("transitions")) {
                if layer.transition == "Cut" { layer.transition = "Blur" }
                layer.fade = min(2, min(layer.length/2, layer.fade*1.4 + 0.03))
            }
            if magic { layer.overlay = "Sparkles" }
            if has("romantic") { layer.overlay = "Bokeh" }
            if let choice = overlay { layer.overlay = choice }
        } else if has("overlays") || has("overlay") || layer.overlay == overlay {
            layer.overlay = "None"
        }
        for index in layer.keys.indices {
            var v = layer.keys[index].value
            if !removing {
                if cinematic || scary {
                    v.contrast = scary ? 1.35 : 1.14
                    v.vignette = scary ? 0.6 : 0.28
                }
                if soft || magic { v.bloom = 0.35 }
                if soft { v.contrast = 0.91 }
                if scary { v.saturation = 0.58 }
                if scary || has("dark") { v.exposure = -0.65 }
                if has("cool") || has("blue") || magic { v.warmth = -0.48 }
                if has("warm") || has("romantic") { v.warmth = 0.42 }
                if has("black and white") || has("monochrome") { v.saturation = 0; v.warmth = 0 }
                if fast { v.shake = 0.36 * (1 - layer.keys[index].t) }
            }
            if shaking {
                if removing { v.shake = 0 }
                else if has("stronger") { v.shake = min(1,v.shake + 0.2) }
                else if has("weaker") { v.shake = max(0,v.shake - 0.2) }
                else { v.shake = 0.32 }
            }
            layer.keys[index].value = v
        }
    }
}

enum Planner {
    private struct Pick {
        var asset:Media
        var sample:Sample
        var offset:Double
        var cost:Double
    }
    private static func choose(_ media:[Media], _ used:[String:Int], _ last:String?,
                               _ length:Double, _ target:Sample?, _ still:Bool? = nil) -> Pick {
        var best = Pick(asset:media[0], sample:Sample(time:0), offset:0, cost:Double.infinity)
        for item in media {
            let isVideo = item.kind == "video"
            let visits = used[item.file, default:0]
            var base = 0.13 * Double(visits)
            if last == item.file { base += 0.32 }
            if isVideo && item.duration < length { base += 0.5 * (1 - item.duration/length) }
            // An animated still in the reference prefers a photo, live footage prefers video.
            if let still { base += still == isVideo ? 0.12 : 0 }
            let samples = item.samples.isEmpty ? [Sample(time:0)] : item.samples
            for i in samples.indices {
                let s = samples[(i + visits) % samples.count]
                let start = isVideo ? limit(s.time-length/2, 0, max(0,item.duration-length)) : 0
                var cost = base - min(0.10,s.sharp)
                if let want = target {
                    cost += abs(want.face - s.face) * 1.7
                    cost += abs(want.light - s.light) * 0.25
                    cost += abs(want.chroma - s.chroma) * 0.18
                } else {
                    cost -= min(0.15,s.face)
                }
                if cost < best.cost {
                    best = Pick(asset:item,sample:s,offset:start,cost:cost)
                }
            }
        }
        return best
    }

    // Index into a second reference by normalized editorial time. Retain that shot's
    // internal motion envelope even if the primary and secondary cuts don't coincide.
    private struct Span {
        var shot:Shot
        var length:Double
        func at(_ u:Double) -> Sample? {
            let t = shot.start + length*u
            return shot.samples.min { abs($0.time-t) < abs($1.time-t) }
        }
        // Motion averaged over 0.12 s so copied camera paths do not pick up shake twice.
        func smooth(_ u:Double) -> Sample? {
            let t = shot.start + length*u
            let near = shot.samples.filter { abs($0.time-t) <= 0.12 }
            guard var s = at(u), near.count > 1 else { return at(u) }
            let n = Double(near.count)
            s.x = near.map(\.x).reduce(0,+)/n
            s.y = near.map(\.y).reduce(0,+)/n
            s.scale = near.map(\.scale).reduce(0,+)/n
            s.rotation = near.map(\.rotation).reduce(0,+)/n
            s.shake = near.compactMap(\.shake).max()
            return s
        }
    }
    private static func end(_ d:DNA, _ trim:Bool) -> Double {
        if trim, let t = d.outro, t > 0 { return min(d.duration,t) }
        return d.duration
    }
    private static func span(_ d:DNA?, _ u:Double, _ trim:Bool) -> Span? {
        guard let d, !d.shots.isEmpty else { return nil }
        let stop = end(d, trim)
        var i = 0, upper = d.shots.count
        while upper-i > 1 {
            let mid = (upper+i)/2
            if d.shots[mid].start <= stop*u { i = mid } else { upper = mid }
        }
        let next = i+1 < d.shots.count ? d.shots[i+1].start : stop
        var shot = d.shots[i]
        if next > stop || stop < d.duration { shot.samples.removeAll { $0.time >= stop } }
        return Span(shot:shot,length:max(0.001,min(next,stop)-shot.start))
    }

    private static func tone(_ style:inout Style, _ source:Sample, _ goal:Sample, _ strength:Double) {
        let exposure = log2(max(0.02,goal.light)/max(0.06,source.light))
        style.exposure = strength * limit(exposure,-3,1.25)
        let saturation = goal.chroma < 0.025 ? 0.0 : limit(goal.chroma/max(0.08,source.chroma),0.35,1.6)
        style.saturation = 1 + strength*(saturation-1)
        style.warmth = goal.chroma < 0.025 ? 0 : strength * limit(2*(goal.warmth-source.warmth),-1,1)
        let ratio = goal.contrast/max(0.08,source.contrast)
        style.contrast = 1 + strength*(limit(ratio,0.76,1.28)-1)
    }

    private static func animate(_ l:inout Layer, _ source:Sample, _ grade:Span?, _ motion:Span?,
                                _ o:Options, _ ratio:Double, _ index:Int) {
        let movement = limit(o.movement,0,1)
        var ts:Set<Double> = [0,1]
        for candidate in [grade,motion] {
            guard let s = candidate else { continue }
            let samples = s.shot.samples
            for i in stride(from:0,to:samples.count,by:max(1,(samples.count+19)/20)) {
                let u = (samples[i].time-s.shot.start)/s.length
                if u > 0.015 && u < 0.985 { ts.insert((u*100).rounded()/100) }
            }
        }
        var zoom = 1.0
        l.keys = ts.sorted().map { u in
            var v = Style()
            if let c = grade?.at(u) { tone(&v,source,c,limit(o.color,0,1)) }
            if let m = motion?.smooth(u) {
                if o.shakes { v.shake = min(1,m.shake ?? 0) }
                v.x = limit(m.x,-0.09,0.09)*movement
                v.y = limit(m.y,-0.09,0.09)*movement
                v.rotation = limit(m.rotation,-8,8)*movement
                v.scale = 1 + limit(m.scale-1,-0.2,0.35)*movement
                // Conservative padding for rotation and translation of full-bleed clips.
                let pad = 1 + 2*max(abs(v.x),abs(v.y))
                let spin = 1 + abs(v.rotation)*Double.pi/180 * max(ratio,1/ratio)
                zoom = max(zoom,pad*spin/v.scale)
            } else if motion == nil {
                v.scale = 1 + 0.14 * movement * (index.isMultiple(of:2) ? u : 1-u)
            }
            if let vignette = grade?.shot.fx?.vignette { v.vignette = limit(vignette*limit(o.color,0,1),0,1) }
            return Key(t:u,value:v,curve:motion == nil ? "Smooth" : "Linear")
        }
        for i in l.keys.indices { l.keys[i].value.scale *= zoom }
        if let m = motion, m.shot.fx == nil, movement > 0, let first = m.at(0), let mid = m.at(0.5) {
            if first.light < 0.055 && mid.light > 0.13 { l.transition = "Dip" }
            else if first.sharp > 0 && first.sharp < mid.sharp*0.4 { l.transition = "Blur" }
            l.fade *= movement
        }
    }

    private static func label(_ content:String, _ start:Double, _ length:Double,
                              _ x:Double = 0, _ y:Double = 0.26) -> Layer {
        var l = Layer(kind:"text")
        l.title = String(content.prefix(160))
        l.start = start
        l.length = length
        var center = Style()
        center.x = limit(x,-0.45,0.45)
        center.y = limit(y,-0.45,0.45)
        var edge = center
        edge.opacity = 0
        edge.scale = 0.94
        l.keys = [Key(t:0,value:edge),Key(t:0.14,value:center),
                  Key(t:0.88,value:center),Key(t:1,value:edge)]
        return l
    }

    static func make(_ assets:[Media], _ timing:DNA?, _ grade:DNA?, _ motion:DNA?,
                     _ song:Media?, _ rhythm:Rhythm, _ options:Options) throws -> Project {
        let visual = assets.filter { $0.kind == "photo" || ($0.kind == "video" && $0.duration > 0) }
        guard !visual.isEmpty else { throw PlanError("Select replacement photos or videos.") }
        let brief = Brief(options.prompt)
        let requested = timing.map { end($0,options.trim) } ?? brief.duration ?? options.duration
        guard requested > 0, requested <= 7200 else { throw PlanError("Duration must be over zero and within two hours.") }
        var p = Project()
        if let t = timing {
            p.ratio = limit(t.ratio,0.25,4)
            p.fps = [24,25,30,60].min { abs(Double($0)-t.fps) < abs(Double($1)-t.fps) } ?? 30
        }
        let fps = Double(p.fps)
        let total = max(1,(requested*fps).rounded())/fps
        let beats = song == nil ? (timing?.rhythm.beats ?? rhythm.beats) : rhythm.beats
        p.markers = beats.filter { $0 >= 0 && $0 < total }.sorted()
        let interval = brief.has("velocity") ? 0.72 : (brief.has("cinematic") ? 3.0 : 2.0)
        var candidates = [Double]()
        if let t = timing {
            candidates = t.shots.map { $0.start }
        } else {
            var last = 0.0
            for i in p.markers.indices where i.isMultiple(of:max(1,options.stride)) {
                let beat = p.markers[i]
                if beat-last < 0.18 || total-beat < 0.18 { continue }
                while beat-last > max(5,2*interval) { last += interval; candidates.append(last) }
                candidates.append(beat)
                last = beat
            }
            while total-last > interval*1.3 { last += interval; candidates.append(last) }
        }
        if options.snap, song != nil, timing != nil, !p.markers.isEmpty {
            candidates = candidates.map { c in
                let beat = p.markers.min { abs($0-c) < abs($1-c) } ?? c
                return abs(beat-c) <= 0.15 ? beat : c
            }
        }
        var cuts:Set<Double> = [0,total]
        for c in candidates where c > 0 && c < total { cuts.insert((c*fps).rounded()/fps) }
        let times = cuts.sorted()
        var used = [String:Int]()
        var previousPicks = [Double:Pick]()
        var labels = [Layer]()
        for i in 1..<times.count {
            try Task.checkCancellation()
            let start = times[i-1], length = times[i]-start
            let u = (start + length/2)/total
            let target = span(timing,u,options.trim)
            let color = span(grade,u,options.trim) ?? target
            let path = span(motion,u,options.trim) ?? target
            let repeatTime = target?.shot.repeatOf
            let fx = target?.shot.fx
            let pick = repeatTime.flatMap { previousPicks[$0] }
                ?? choose(visual,used,p.layers.last?.file,length,target?.at(0.5),fx?.still)
            if let shot = target?.shot { previousPicks[shot.start] = pick }
            var l = Layer(kind:pick.asset.kind)
            l.start = start
            l.length = length
            l.file = pick.asset.file
            l.offset = pick.offset
            l.fade = min(0.22,length*0.22)
            animate(&l,pick.sample,color,path,options,p.ratio,i-1)
            if let fx, abs((target?.shot.start ?? -1) - start) < 0.6/fps + 0.15 {
                if options.transitions {
                    l.transition = fx.transition
                    l.fade = min(length/2, max(0.05, fx.fade))
                }
                if options.overlays && fx.overlay != "None" { l.overlay = fx.overlay }
            }
            if brief.targets(l,total) { brief.apply(&l) }
            p.layers.append(l)
            used[l.file,default:0] += 1
            if options.text, let s = target?.shot, !s.text.isEmpty,
               !s.text.contains("@"), !s.text.lowercased().contains("tiktok") {
                labels.append(label(s.text,start,length,s.tx,s.ty))
            }
        }
        p.layers += labels
        if let title = brief.title { p.layers.append(label(title,0,min(total,3))) }
        if let song, song.duration > 0 {
            var audio = Layer(kind:"audio")
            audio.file = song.file
            audio.length = min(total,song.duration)
            p.layers.append(audio)
        }
        p.name = brief.title ?? (timing == nil ? "Original edit" : "Reference edit")
        try p.check()
        return p
    }

    static func refine(_ p:Project, _ prompt:String) throws -> Project {
        let b = Brief(prompt)
        let total = p.duration
        var result = p
        result.layers = p.layers.compactMap { original in
            guard !original.locked, b.targets(original,total) else { return original }
            var next = original
            if original.kind == "text" {
                if b.removing && b.has("text") { return nil }
                if let title = b.title { next.title = title }
            }
            if original.kind == "photo" || original.kind == "video" { b.apply(&next) }
            return next
        }
        guard result != p else { throw PlanError("No unlocked layers changed. Try ‘stronger shakes’ or ‘dark blue’.") }
        try result.check()
        return result
    }
}
