import XCTest
@testable import ZMFAfterFX

final class PresetTests:XCTestCase {
    func testBundledPresetsUseReplacementMediaAndRepeatAssignments() throws {
        let assets = (1...5).map { Media(file:UUID().uuidString+".png",kind:"photo",name:String($0),duration:0) }
        for name in ["01","02","03"] {
            let url = try XCTUnwrap(Bundle.main.url(forResource:name,withExtension:"editdna"))
            let dna:DNA = try readJSON(url)
            try dna.check()
            let p = try Planner.make(assets,dna,nil,nil,nil,Rhythm(),Options())
            try p.check()
            XCTAssertEqual(p.duration,dna.outro ?? dna.duration,accuracy:1.0/30)
            var previous = [Double:String]()
            for (shot,l) in zip(dna.shots,p.layers) {
                XCTAssertEqual(shot.start,l.start,accuracy:1.0/30)
                XCTAssertTrue(assets.contains{$0.file == l.file})
                if let t = shot.repeatOf {XCTAssertEqual(previous[t],l.file)}
                previous[shot.start] = l.file
            }
            let restored = try JSONDecoder().decode(Project.self,from:JSONEncoder().encode(p))
            XCTAssertEqual(restored,p)
        }
    }
}
