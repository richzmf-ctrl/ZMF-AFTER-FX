import XCTest
import UIKit
@testable import ZMFAfterFX

final class RecreateTests: XCTestCase {
    private func samples(_ count:Int, light:Double = 0.5, sharp:Double = 0.05,
                         from start:Double = 0) -> [Sample] {
        (0..<count).map { Sample(time:start + Double($0)/30, light:light, sharp:sharp) }
    }

    func testBoundaryEffects() {
        var head = samples(15, from:1)
        let body = head + samples(30, from:1.5)
        head[0].light = 0.97
        head[1].light = 0.8
        XCTAssertEqual(Detect.boundary(tail:samples(15), head:head, body:body).name, "White flash")

        head = samples(15, from:1)
        head[0].light = 0.01
        head[1].light = 0.1
        let dip = Detect.boundary(tail:samples(15), head:head, body:body)
        XCTAssertEqual(dip.name, "Dip")
        XCTAssertGreaterThan(dip.evidence, 0.5)

        head = samples(15, from:1)
        for i in 0..<5 { head[i].sharp = 0.004*Double(i+1); head[i].scale = 1 + 0.03*Double(i) }
        XCTAssertEqual(Detect.boundary(tail:[], head:head, body:head + samples(30, from:1.5)).name, "Zoom blur")

        XCTAssertEqual(Detect.boundary(tail:samples(15), head:samples(15, from:1), body:body).name, "Cut")
    }

    func testShakeLevelsMatchRendererScale() {
        // Reproduce the renderer's level 0.5 displacement for a square canvas.
        var shaky = samples(60)
        for i in shaky.indices {
            let t = shaky[i].time
            shaky[i].x = 0.5*0.026*(sin(t*48) + 0.4*sin(t*87))
            shaky[i].y = -0.5*0.025*sin(t*53)
        }
        let level = Detect.median(Detect.shake(shaky, ratio:1))
        XCTAssertEqual(level, 0.5, accuracy:0.2)

        var pan = samples(60)
        for i in pan.indices { pan[i].x = 0.004*Double(i) }
        XCTAssertEqual(Detect.shake(pan, ratio:1).max(), 0)
    }

    func testVHSTextAndOverlays() {
        XCTAssertTrue(Detect.vhsText("PLAY ▶"))
        XCTAssertTrue(Detect.vhsText("JAN 05 1998"))
        XCTAssertTrue(Detect.vhsText("12:04 AM"))
        XCTAssertFalse(Detect.vhsText("I miss you"))
        XCTAssertEqual(Detect.overlay([FrameExtra](), vhs:true), "VHS")
        let framed = (0..<5).map { _ in FrameExtra(border:0.95, borderSpread:0.01, interior:0.4) }
        XCTAssertEqual(Detect.overlay(framed, vhs:false), "Frame")
        let twinkle = (0..<6).map { FrameExtra(specks:$0.isMultiple(of:2) ? 0.004 : 0.0016) }
        XCTAssertEqual(Detect.overlay(twinkle, vhs:false), "Sparkles")
        XCTAssertEqual(Detect.overlay((0..<6).map { _ in FrameExtra() }, vhs:false), "None")
        let dark = (0..<5).map { _ in FrameExtra(corner:0.1, center:0.5) }
        XCTAssertGreaterThan(Detect.vignette(dark), 0.5)
    }

    private func dna() -> DNA {
        var a = Shot(start:0, score:0, samples:samples(30))
        a.fx = ShotFX()
        var b = Shot(start:1, score:0.5, samples:samples(30, from:1))
        for i in b.samples.indices { b.samples[i].shake = 0.6 }
        b.fx = ShotFX(transition:"Zoom blur", fade:0.25, evidence:0.8, shake:0.6,
                      overlay:"VHS", vignette:0.4, still:false)
        var d = DNA(duration:2, ratio:9.0/16, fps:30, shots:[a,b])
        d.rhythm.beats = [0.5, 1.1, 1.5]
        return d
    }
    private func media(_ kind:String) -> Media {
        Media(file:UUID().uuidString + (kind == "video" ? ".mov" : ".png"), kind:kind,
              name:kind, duration:kind == "video" ? 10 : 0, samples:[Sample(time:0)])
    }

    func testPlannerCopiesDetectedEffects() throws {
        var o = Options()
        o.color = 1
        let p = try Planner.make([media("photo"), media("video")], dna(), nil, nil, nil, Rhythm(), o)
        XCTAssertEqual(p.layers.count, 2)
        XCTAssertEqual(p.layers[0].transition, "Cut")
        let b = p.layers[1]
        XCTAssertEqual(b.start, 1, accuracy:1e-9)
        XCTAssertEqual(b.transition, "Zoom blur")
        XCTAssertEqual(b.fade, 0.25, accuracy:1e-9)
        XCTAssertEqual(b.overlay, "VHS")
        XCTAssertTrue(b.keys.allSatisfy { $0.value.shake > 0.5 })
        XCTAssertTrue(b.keys.allSatisfy { abs($0.value.vignette - 0.4) < 1e-9 })

        o.transitions = false
        o.overlays = false
        o.shakes = false
        let plain = try Planner.make([media("photo"), media("video")], dna(), nil, nil, nil, Rhythm(), o)
        XCTAssertEqual(plain.layers[1].overlay, "None")
        XCTAssertNotEqual(plain.layers[1].transition, "Zoom blur")
        XCTAssertTrue(plain.layers[1].keys.allSatisfy { $0.value.shake == 0 })
    }

    func testStillShotsPreferPhotos() throws {
        var d = dna()
        d.shots[1].fx?.still = true
        let photo = media("photo"), video = media("video")
        let p = try Planner.make([video, photo], d, nil, nil, nil, Rhythm(), Options())
        XCTAssertEqual(p.layers[1].file, photo.file)
    }

    func testSnapCutsToNewSongBeats() throws {
        let song = Media(file:UUID().uuidString + ".m4a", kind:"audio", name:"Song", duration:5)
        var rhythm = Rhythm()
        rhythm.beats = [0.5, 1.12, 1.6]
        var o = Options()
        o.snap = true
        let p = try Planner.make([media("photo")], dna(), nil, nil, song, rhythm, o)
        XCTAssertEqual(p.layers[1].start, 1.133, accuracy:0.001) // 1.12 rounded to a 30 fps frame
        XCTAssertEqual(p.layers.last?.kind, "audio")
        o.snap = false
        let kept = try Planner.make([media("photo")], dna(), nil, nil, song, rhythm, o)
        XCTAssertEqual(kept.layers[1].start, 1, accuracy:1e-9)
    }

    func testOlderEditDNAStillDecodes() throws {
        let json = #"{"duration":2,"ratio":1,"fps":30,"rhythm":{"beats":[],"wave":[],"bpm":0},"shots":[{"start":0,"score":0,"text":"","tx":0,"ty":0,"samples":[{"time":0,"light":0.5,"chroma":0.2,"warmth":0,"contrast":0.2,"x":0,"y":0,"scale":1,"rotation":0,"face":0,"sharp":0}]}]}"#
        let d = try JSONDecoder().decode(DNA.self, from:Data(json.utf8))
        try d.check()
        XCTAssertNil(d.shots[0].fx)
        XCTAssertNil(d.shots[0].samples[0].shake)
    }

    // Round trip: render an edit with a known dip and shake, analyze the movie as a
    // reference and check that both are recovered.
    func testAnalysisRecoversRenderedDipAndShake() async throws {
        func card(_ hueShift:Int) throws -> URL {
            let url = root.appendingPathComponent(UUID().uuidString + ".png")
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            let data = UIGraphicsImageRenderer(size:CGSize(width:240,height:240),format:format).pngData { draw in
                for i in 0..<12 {
                    for j in 0..<12 {
                        let hue = CGFloat((i*5 + j*7 + hueShift)%17)/17
                        draw.cgContext.setFillColor(UIColor(hue:hue,saturation:0.8,brightness:0.55 + 0.04*CGFloat((i+j)%10),alpha:1).cgColor)
                        draw.cgContext.fill(CGRect(x:i*20,y:j*20,width:20,height:20))
                    }
                }
            }
            try data.write(to:url)
            return url
        }
        let a = try card(0), b = try card(9)
        let movie = root.appendingPathComponent(UUID().uuidString + ".mp4")
        defer { for f in [a,b,movie] { try? FileManager.default.removeItem(at:f) } }
        var p = Project()
        p.ratio = 1
        var first = Layer(kind:"photo", file:a.lastPathComponent, length:1.5)
        first.fade = 0
        var second = Layer(kind:"photo", file:b.lastPathComponent, start:1.5, length:1.5)
        second.transition = "Dip"
        second.fade = 0.3
        for k in second.keys.indices { second.keys[k].value.shake = 0.7 }
        p.layers = [first, second]
        let out = try await Render.export(p, 240, false) { _ in }
        try FileManager.default.moveItem(at:out, to:movie)

        let d = try Analysis.reference(movie) { _ in }
        try d.check()
        let report = d.shots.map { s in
            String(format:"%.2f %@ fade %.2f ev %.2f shake %.2f still %@", s.start, s.fx?.transition ?? "-",
                   s.fx?.fade ?? 0, s.fx?.evidence ?? 0, s.fx?.shake ?? 0, (s.fx?.still ?? false) ? "yes" : "no")
        }.joined(separator:"\n")
        print("Detected reference events:\n" + report)
        XCTAssertTrue(d.shots.allSatisfy { $0.fx != nil })
        XCTAssertEqual(d.shots[0].fx?.shake, 0, report)
        let dip = try XCTUnwrap(d.shots.first { $0.fx?.transition == "Dip" }, report)
        XCTAssertEqual(dip.start, 1.5, accuracy:0.12, report)
        let later = d.shots.filter { $0.start >= 1.4 }
        XCTAssertGreaterThan(later.compactMap(\.fx?.shake).max() ?? 0, 0.2, report)
    }
}
