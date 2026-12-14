import SwiftUI
import AVKit
import Photos

struct Details:View {
    var d:Preset
    var body:some View {
        VStack(alignment:.leading,spacing:12) {
            Text(String(format:"%.2fs   •   %.2f fps   •   %d segments",d.dna.duration,d.dna.fps,d.dna.shots.count))
            Canvas {ctx,size in
                let wave = d.dna.rhythm.wave
                let w = size.width/CGFloat(max(1,wave.count))
                for (i,v) in wave.enumerated() {
                    let h = CGFloat(min(1,abs(v)))*size.height
                    ctx.fill(Path(CGRect(x:w*CGFloat(i),y:(size.height-h)/2,width:w+0.1,height:h)),with:.color(.purple))
                }
                for shot in d.dna.shots {
                    let x = CGFloat(shot.start/d.dna.duration)*size.width
                    ctx.fill(Path(CGRect(x:x,y:0,width:1,height:size.height)),with:.color(.cyan))
                }
            }.frame(height:48)
            Text(String(format:"Energy • Cyan cut candidates • Tempo estimate %.0f BPM (0 unknown)",d.dna.rhythm.bpm))
            DisclosureGroup("Inspect events") {
                ForEach(d.dna.shots.indices,id:\.self){i in
                    let a = d.dna.shots[i]
                    Text(String(format:"%6.2fs  Δ %.2f  %d samples",a.start,a.score,a.samples.count)+" "+a.text)
                }
                Text("Δ is a detector-specific change score. It is not a probability.")
            }
            ShareLink("Share EditDNA",item:d.url)
        }.font(.caption.monospaced()).padding().background(.black.opacity(0.4),in:RoundedRectangle(cornerRadius:14))
    }
}
private struct Cursor:Equatable {
    let p:Project
    let t:Double
}
struct Monitor:View {
    var p:Project
    var time:Double
    @State private var frame:UIImage?
    @State private var source:UIImage?
    @State private var message = ""
    var body:some View {
        VStack {
            HStack {
                if let source {Image(uiImage:source).resizable().scaledToFit()}
                if let frame {Image(uiImage:frame).resizable().scaledToFit()}
            }.frame(maxWidth:.infinity).frame(height:190).background(.black)
            if source != nil {Text("Reference    /    Composition").font(.caption)}
            if !message.isEmpty {Text(message).font(.caption).foregroundStyle(.orange)}
        }.task(id:Cursor(p:p,t:time)) {
            let a = p, t = min(max(0,p.duration-0.0001),time)
            do {
                try await Task.sleep(for:.milliseconds(70))
                let pair = try await Task.detached { () throws -> (UIImage?,UIImage?) in
                    var ref:UIImage?
                    if !a.reference.isEmpty {
                        let g = AVAssetImageGenerator(asset:AVURLAsset(url:root.appendingPathComponent(a.reference)))
                        g.appliesPreferredTrackTransform = true
                        g.maximumSize = CGSize(width:480,height:480)
                        g.requestedTimeToleranceBefore = CMTime(seconds:0.05,preferredTimescale:600)
                        g.requestedTimeToleranceAfter = .zero
                        if let cg = try? g.copyCGImage(at:CMTime(seconds:t,preferredTimescale:60000),actualTime:nil) {ref = UIImage(cgImage:cg)}
                    }
                    return (try Render.still(a,t),ref)
                }.value
                try Task.checkCancellation()
                (frame,source) = pair; message = ""
            } catch {
                if !Task.isCancelled {message = error.localizedDescription; frame = nil; source = nil}
            }
        }
    }
}

struct Diagnostics:View {
    var p:Project
    var media:[Media]
    var findings:[String] {
        var warnings = [String]()
        var end = 0.0
        let active = p.layers.filter{!$0.hidden}.sorted{$0.start<$1.start}
        for l in active {
            let at = String(format:"%.2fs • ",l.start)
            if l.kind != "text" && !FileManager.default.fileExists(atPath:root.appendingPathComponent(l.file).path) {
                warnings.append(at+"Missing media")
            }
            if let m = media.first(where:{$0.file == l.file}), m.duration>0 {
                let to = l.offset+l.length*l.speed
                if to > m.duration+0.04 || to < 0 {warnings.append(at+"Layer extends beyond source")}
            }
            if l.kind == "audio" {continue}
            if l.start>end+0.001 {warnings.append(at+"Gap before layer")}
            end = max(end,l.start+l.length)
            if l.keys.contains(where:{abs($0.value.x)>0.45 || abs($0.value.y)>0.45 || ($0.value.scale<1 && l.kind != "text")}) {
                warnings.append(at+"Check cropping or exposed borders")
            }
        }
        if end<p.duration {warnings.append("No visible layer at end")}
        return warnings
    }
    var body:some View {
        let rows = findings
        DisclosureGroup("Preflight • \(rows.count) warnings") {
            Text("Checks file presence, timing gaps, source ranges and extreme framing only.")
            ForEach(rows.indices,id:\.self){Text(rows[$0])}
        }.font(.caption)
    }
}

struct Screen:View {
    var item:Playback
    @State private var player = AVPlayer()
    @State private var ref = AVPlayer()
    @State private var status = ""
    @Environment(\.dismiss) private var dismiss
    var body:some View {
        VStack {
            HStack {
                Button("Done"){dismiss()}
                Spacer()
                ShareLink(item:item.url)
                Button("Save to Photos") {
                    Task {
                        let auth = await PHPhotoLibrary.requestAuthorization(for:.addOnly)
                        guard auth == .authorized || auth == .limited else {status = "Photos permission required"; return}
                        do {
                            try await PHPhotoLibrary.shared().performChanges {
                                _ = PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL:item.url)
                            }
                            status = "Saved"
                        } catch {status = error.localizedDescription}
                    }
                }
            }.padding()
            HStack {
                if !item.reference.isEmpty {VideoPlayer(player:ref).allowsHitTesting(false)}
                VideoPlayer(player:player)
            }
            Text(status).font(.caption)
            HStack {
                Button("½ speed"){player.rate = 0.5}
                Button("Play"){player.play()}
                Button("Pause"){player.pause()}
            }.buttonStyle(.bordered)
        }.task {
            player.replaceCurrentItem(with:AVPlayerItem(url:item.url))
            if !item.reference.isEmpty {
                ref.replaceCurrentItem(with:AVPlayerItem(url:root.appendingPathComponent(item.reference)))
                ref.isMuted = true
                while !Task.isCancelled {
                    if abs(player.currentTime().seconds-ref.currentTime().seconds)>0.08 {
                        _ = await ref.seek(to:player.currentTime(),toleranceBefore:.zero,toleranceAfter:.zero)
                    }
                    if ref.rate != player.rate {ref.rate = player.rate}
                    try? await Task.sleep(for:.milliseconds(120))
                }
            }
        }.onDisappear {player.pause(); ref.pause()}
    }
}
