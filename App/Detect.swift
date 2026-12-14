import Foundation

// Per-frame measurements that are not stored in EditDNA but feed effect estimates.
struct FrameExtra {
    var specks = 0.0 // fraction of small isolated highlights at 96 px
    var corner = 0.0, center = 0.0 // mean luma of corner blocks and central block
    var border = 0.0, borderSpread = 0.0, interior = 0.0 // outer ring mean, ring std, inner mean
    var residual = 0.0 // alignment error after the global motion fit, 0 for the first frame
}

// Pure heuristics over measured frames. Each result names the closest effect the renderer
// can reproduce. A flattened video cannot reveal the original effect stack, so these are
// estimates. Camera motion and lighting inside the footage can look like an applied effect.
enum Detect {
    static func median(_ values:[Double]) -> Double {
        guard !values.isEmpty else { return 0 }
        let v = values.sorted()
        let m = v.count/2
        return v.count.isMultiple(of:2) ? (v[m-1]+v[m])/2 : v[m]
    }

    private static func range(_ values:[Double]) -> Double {
        (values.max() ?? 0) - (values.min() ?? 0)
    }

    private static func smooth(_ samples:[Sample], _ i:Int, _ radius:Double,
                               _ value:(Sample)->Double) -> Double {
        let t = samples[i].time
        var sum = 0.0, n = 0.0
        for s in samples where abs(s.time-t) <= radius {
            sum += value(s)
            n += 1
        }
        return n > 0 ? sum/n : value(samples[i])
    }

    // Local shake level per sample on the renderer's 0...1 scale. Residual displacement
    // around a 0.1 s moving average is converted to short-edge units. At 30 fps the renderer's
    // level 1 shake leaves about 0.031 short-edge RMS around that average. Levels below 0.15
    // are treated as alignment noise.
    static func shake(_ samples:[Sample], ratio:Double) -> [Double] {
        guard samples.count >= 5 else { return [Double](repeating:0, count:samples.count) }
        let ux = max(1,ratio), uy = max(1,1/ratio)
        var residual = [Double]()
        for i in samples.indices {
            let dx = (samples[i].x - smooth(samples,i,0.1,{$0.x})) * ux
            let dy = (samples[i].y - smooth(samples,i,0.1,{$0.y})) * uy
            residual.append(dx*dx + dy*dy)
        }
        return samples.indices.map { i in
            let t = samples[i].time
            var sum = 0.0, n = 0.0
            for j in samples.indices where abs(samples[j].time-t) <= 0.25 {
                sum += residual[j]
                n += 1
            }
            let level = sqrt(sum/max(1,n)) / 0.031
            return level < 0.15 ? 0 : min(1,(level*100).rounded()/100)
        }
    }

    // Estimate the effect at the start of a shot from the end of the previous shot (tail),
    // the first half second of this shot (head) and the shot as a whole (body).
    static func boundary(tail:[Sample], head:[Sample], body:[Sample])
        -> (name:String, fade:Double, evidence:Double) {
        guard let first = head.first else { return ("Cut",0,0) }
        let start = first.time
        let light = median(body.map(\.light))
        let sharp = median(body.map(\.sharp))
        func span(_ inside:(Sample)->Bool) -> Double {
            var end = start
            for s in head { if inside(s) { end = s.time } else { break } }
            var begin = start
            for s in tail.reversed() { if inside(s) { begin = s.time } else { break } }
            return min(0.6, max(0.08, end-begin + 1.0/30))
        }
        func clamp(_ x:Double) -> Double { min(1,max(0,(x*100).rounded()/100)) }

        let peak = max(first.light, tail.last?.light ?? 0)
        if peak >= 0.8 && peak-light >= 0.25 {
            return ("White flash", span { $0.light > light+0.12 }, clamp((peak-light)/0.5))
        }
        let low = min(first.light, tail.last?.light ?? 1)
        if low <= 0.06 && light >= 0.12 {
            return ("Dip", span { $0.light < light*0.9 }, clamp((light-low)/0.2))
        }
        if sharp > 0.015 && first.sharp < 0.5*sharp {
            let evidence = clamp(1 - first.sharp/(0.5*sharp) + 0.3)
            let fade = span { $0.sharp < 0.7*sharp }
            if range(head.map(\.scale)) > 0.05 { return ("Zoom blur",fade,evidence) }
            if range(head.map(\.x)) > 0.06 { return ("Whip",fade,evidence) }
            return ("Blur",fade,evidence)
        }
        let quick = head.filter { $0.time - start <= 0.3 }
        let spin = range(quick.map(\.rotation))
        if spin > 6 { return ("Spin", 0.3, clamp(spin/20)) }
        let zoom = range(quick.map(\.scale))
        let duration = max(0.1,(body.last?.time ?? start)-start)
        let pace = range(body.map(\.scale))/duration*0.3
        if zoom > 0.08 && zoom > 2*pace {
            return (zoom > 0.25 ? "Punch" : "Zoom", 0.3, clamp(zoom/0.3))
        }
        return ("Cut",0,0)
    }

    static func overlay(_ extras:[FrameExtra], vhs:Bool) -> String {
        if vhs { return "VHS" }
        guard extras.count >= 3 else { return "None" }
        let border = median(extras.map(\.border))
        if border >= 0.85 && median(extras.map(\.borderSpread)) < 0.06
            && abs(median(extras.map(\.interior))-border) > 0.15 { return "Frame" }
        let specks = extras.map(\.specks)
        let mean = specks.reduce(0,+)/Double(specks.count)
        let spread = sqrt(specks.map { ($0-mean)*($0-mean) }.reduce(0,+)/Double(specks.count))
        if median(specks) >= 0.0015 && spread >= 0.3*mean { return "Sparkles" }
        return "None"
    }

    static func vignette(_ extras:[FrameExtra]) -> Double {
        let ratios = extras.filter { $0.center > 0.12 }.map { $0.corner/$0.center }
        guard ratios.count >= 3 else { return 0 }
        let r = median(ratios)
        return r < 0.6 ? min(0.8,((0.75-r)*1.6*100).rounded()/100) : 0
    }

    static func still(_ extras:[FrameExtra]) -> Bool {
        extras.count >= 6 && median(extras.dropFirst().map(\.residual)) < 0.012
    }

    static func vhsText(_ text:String) -> Bool {
        let upper = text.uppercased()
        if ["PLAY","REC","PAUSE","SP ","VHS"].contains(where:{ upper.contains($0) }) { return true }
        return upper.range(of:#"\b\d{1,2}:\d{2}(:\d{2})?\b|\b(AM|PM)\b|\b\d{4}\b"#,options:.regularExpression) != nil
    }

    // Fill shot.fx and per-sample shake for every shot. Extras and VHS hints are per shot.
    static func annotate(_ shots:inout [Shot], extras:[[FrameExtra]], vhs:[Bool], ratio:Double) {
        for i in shots.indices {
            let body = shots[i].samples
            let levels = shake(body,ratio:ratio)
            for j in shots[i].samples.indices { shots[i].samples[j].shake = levels[j] }
            let start = body.first?.time ?? shots[i].start
            let head = body.filter { $0.time - start <= 0.5 }
            var tail = [Sample]()
            if i > 0, let end = shots[i-1].samples.last?.time {
                tail = shots[i-1].samples.filter { end - $0.time <= 0.5 }
            }
            let edge = boundary(tail:tail, head:head, body:body)
            let e = i < extras.count ? extras[i] : []
            shots[i].fx = ShotFX(transition:edge.name, fade:edge.fade, evidence:edge.evidence,
                                 shake:levels.max() ?? 0,
                                 overlay:overlay(e, vhs:i < vhs.count && vhs[i]),
                                 vignette:vignette(e), still:still(e))
        }
    }
}
