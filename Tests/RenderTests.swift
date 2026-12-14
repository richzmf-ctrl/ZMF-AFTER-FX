import XCTest
import UIKit
import AVFoundation
@testable import ZMFAfterFX

final class RenderTests: XCTestCase {
    private func checker() throws -> URL {
        let url = root.appendingPathComponent(UUID().uuidString + ".png")
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let data = UIGraphicsImageRenderer(size:CGSize(width:180,height:180),format:format).pngData { draw in
            for i in 0..<10 {
                for j in 0..<10 {
                    let hue = CGFloat((i*3 + j*7)%13)/13
                    let color = UIColor(hue:hue,saturation:0.75,brightness:i<4 ? 0.5 : 1,alpha:1)
                    draw.cgContext.setFillColor(color.cgColor)
                    draw.cgContext.fill(CGRect(x:i*18,y:j*18,width:18,height:18))
                }
            }
        }
        try data.write(to:url)
        return url
    }

    func testTransitionPreviewChanges() throws {
        let photo = try checker()
        defer { try? FileManager.default.removeItem(at:photo) }
        var p = Project()
        p.ratio = 1
        p.layers = [Layer(kind:"photo",file:photo.lastPathComponent)]
        let before = try XCTUnwrap(Render.still(p,0.1).pngData())
        for name in Render.transitions where name != "Cut" {
            p.layers[0].transition = name
            try autoreleasepool {
                let data = try XCTUnwrap(Render.still(p,0.1).pngData())
                XCTAssertTrue(before != data, "Inert transition: "+name)
            }
        }
    }

    private func tone(_ url:URL) throws {
        let format = AVAudioFormat(standardFormatWithSampleRate:44100,channels:1)!
        let file = try AVAudioFile(forWriting:url,settings:format.settings)
        let samples = AVAudioPCMBuffer(pcmFormat:format,frameCapacity:44100)!
        samples.frameLength = 44100
        for i in 0..<44100 {
            samples.floatChannelData![0][i] = Float(0.1*sin(Double(i)*0.063))
        }
        try file.write(from:samples)
    }

    func test1080PortraitExportAndReimport() async throws {
        let photo = try checker()
        let music = root.appendingPathComponent(UUID().uuidString + ".caf")
        let movie = root.appendingPathComponent(UUID().uuidString + ".mp4")
        defer { for file in [photo,music,movie] { try? FileManager.default.removeItem(at:file) } }
        try tone(music)
        var p = Project()
        var layer = Layer(kind:"photo",file:photo.lastPathComponent,length:0.5)
        layer.keys[1].value.scale = 1.2
        layer.transition = "Zoom"
        p.layers = [layer, Layer(kind:"text",length:0.5,title:"TEST"),
                    Layer(kind:"audio",file:music.lastPathComponent,length:0.5)]
        let out = try await Render.export(p,1080,false) { _ in }
        try FileManager.default.moveItem(at:out,to:movie)
        let asset = AVURLAsset(url:movie)
        XCTAssertTrue(asset.isPlayable)
        XCTAssertEqual(asset.tracks(withMediaType:.video).first?.naturalSize,CGSize(width:1080,height:1920))
        XCTAssertEqual(asset.tracks(withMediaType:.audio).count,1)
        p.layers = [Layer(kind:"video",file:movie.lastPathComponent,length:0.5)]
        let a = try Render.still(p,0)
        let b = try Render.still(p,0.25)
        XCTAssertTrue(a.pngData() != b.pngData())
    }
}
