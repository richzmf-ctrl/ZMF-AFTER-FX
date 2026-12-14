import AVFoundation
import UIKit
import XCTest
@testable import ZMFAfterFX

final class AnalysisTests: XCTestCase {
    func testTransientTimesAndTempo() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".caf")
        defer { try? FileManager.default.removeItem(at:url) }
        try autoreleasepool {
            let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate:48000,channels:1))
            let pcm = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat:format,frameCapacity:192000))
            pcm.frameLength = pcm.frameCapacity
            let channel = try XCTUnwrap(pcm.floatChannelData)[0]
            for i in 0..<192000 {
                let j = i % 24000
                channel[i] = (4800..<7680).contains(j) ? Float(0.5*sin(Double(j)*Double.pi/240)) : 0
            }
            let writer = try AVAudioFile(forWriting:url,settings:format.settings)
            try writer.write(from:pcm)
        }
        let rhythm = try Analysis.audio(url)
        XCTAssertEqual(rhythm.beats.count,8)
        XCTAssertEqual(try XCTUnwrap(rhythm.beats.first),0.1,accuracy:0.04)
        XCTAssertEqual(rhythm.bpm,120,accuracy:4)
        XCTAssertEqual(try XCTUnwrap(rhythm.wave.max()),1,accuracy:0.001)
    }

    func testStillColor() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        defer { try? FileManager.default.removeItem(at:url) }
        let rect = CGRect(x:0,y:0,width:80,height:80)
        let image = UIGraphicsImageRenderer(size:rect.size).image { context in
            UIColor.blue.setFill()
            context.fill(rect)
        }
        try XCTUnwrap(image.pngData()).write(to:url)
        let samples = try Analysis.footage(url)
        let sample = try XCTUnwrap(samples.first)
        XCTAssertEqual(samples.count,1)
        XCTAssertGreaterThan(sample.chroma,0.7)
        XCTAssertLessThan(sample.warmth,-0.7)
    }
}
