import XCTest
@testable import ZMFAfterFX

final class PlannerTests: XCTestCase {
    private func asset(face:Double = 0) -> Media {
        var sample = Sample(time:0)
        sample.face = face
        return Media(file:UUID().uuidString+".png",kind:"photo",name:"Replacement",
                     duration:0,samples:[sample])
    }

    func testReconstructionUsesOnlyReplacementsAndTrimsAtOutro() throws {
        let wide = asset()
        let close = asset(face:0.42)
        var first = Shot(start:0,score:0,samples:close.samples)
        first.text = "@user"
        var second = Shot(start:2.2,score:0.34,samples:[Sample(time:2.2)])
        second.text = "A caption"
        var d = DNA(duration:5,ratio:0.8,fps:30,shots:[first,second])
        d.outro = 4
        d.rhythm.beats = [1,2,3,4]
        var o = Options()
        o.text = true
        let p = try Planner.make([wide,close],d,nil,nil,nil,Rhythm(),o)
        XCTAssertEqual(p.duration,4,accuracy:0.001)
        XCTAssertEqual(p.ratio,0.8)
        XCTAssertEqual(p.markers,[1,2,3])
        XCTAssertEqual(p.layers.map(\.file),[close.file,wide.file,""])
        XCTAssertEqual(p.layers.last?.title,"A caption")
    }

    func testHybridColorAndMotionWithIndependentTimebases() throws {
        let s = Sample(time:0)
        let first = Shot(start:0,score:0,samples:[s])
        let second = Shot(start:1,score:0.2,samples:[Sample(time:1)])
        let t = DNA(duration:3,ratio:1,fps:24,shots:[first,second])
        var c = DNA(duration:2,ratio:1,fps:30,shots:[first])
        c.shots[0].samples[0].chroma = 0
        var m = DNA(duration:5,ratio:1,fps:30,shots:[first])
        var end = Sample(time:4.9)
        end.x = 0.08
        m.shots[0].samples.append(end)
        var o = Options()
        o.color = 1
        o.movement = 1
        let p = try Planner.make([asset()],t,c,m,nil,Rhythm(),o)
        XCTAssertEqual(p.fps,24)
        XCTAssertEqual(p.layers.map(\.length),[1,2])
        for l in p.layers {
            XCTAssertEqual(l.keys.last?.value.x,0.08)
            XCTAssertEqual(l.keys.first?.value.saturation,0)
        }
    }

    func testKeywordCreationAndScopedRefinement() throws {
        let song = Media(file:UUID().uuidString+".wav",kind:"audio",name:"Song",duration:8)
        var o = Options()
        o.prompt = "Make a 4-second cinematic edit in dark blue with title “VHS”"
        var rhythm = Rhythm()
        rhythm.beats = [0,1,2,3]
        var p = try Planner.make([asset()],nil,nil,nil,song,rhythm,o)
        XCTAssertEqual(p.duration,4,accuracy:0.001)
        XCTAssertEqual(p.name,"VHS")
        XCTAssertEqual(p.layers.first?.overlay,"None")
        XCTAssertEqual(p.layers.first?.transition,"Dip")
        XCTAssertEqual(p.layers.map(\.start),[0,2,0,0])
        guard p.layers.count == 4 else { return }
        p.layers[0].locked = true
        let result = try Planner.refine(p,"VHS at 00:03")
        var expected = p
        expected.layers[1].overlay = "VHS"
        XCTAssertEqual(result,expected)
        XCTAssertThrowsError(try Planner.refine(p,"VHS at 00:00"))
        XCTAssertThrowsError(try Planner.refine(p,"unknown command"))
    }

    func testRejectsUnsafeReplacement() throws {
        var bad = asset()
        bad.file = "../something.png"
        XCTAssertThrowsError(try Planner.make([bad],nil,nil,nil,nil,Rhythm(),Options()))
    }
}
