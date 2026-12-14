import AVFoundation
import AudioToolbox
import CoreImage
import ImageIO
import Vision
import Foundation

// All analysis is local. Pixel measurements and motion fits describe what
// is visible in a flattened frame. They cannot distinguish a source camera
// move from an effect applied later.
private struct ScanFailure: LocalizedError {
    var errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

private struct PulseWindow {
    let time: Double
    let rms: Double
    let bass: Double
    let high: Double
}

private enum AudioScan {
    static func windows(_ asset: AVAsset) throws -> [PulseWindow] {
        guard let track = asset.tracks(withMediaType: .audio).first else { return [] }
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsNonInterleaved: false
        ])
        guard reader.canAdd(output) else { throw ScanFailure("Audio format unavailable.") }
        reader.add(output)
        guard reader.startReading() else { throw reader.error ?? ScanFailure("Could not read audio.") }
        defer { reader.cancelReading() }

        var bins = [PulseWindow]()
        var low = 0.0, previous = 0.0
        var energy = 0.0, bass = 0.0, high = 0.0
        var count = 0, index = -1
        func flush() {
            guard count > 0 else { return }
            let n = Double(count)
            bins.append(PulseWindow(time: Double(index)*0.02, rms: sqrt(energy/n),
                                    bass: sqrt(bass/n), high: sqrt(high/n)))
            count = 0
            energy = 0
            bass = 0
            high = 0
        }
        while let sample = output.copyNextSampleBuffer() {
            try Task.checkCancellation()
            guard let buffer = CMSampleBufferGetDataBuffer(sample),
                  let format = CMSampleBufferGetFormatDescription(sample),
                  let spec = CMAudioFormatDescriptionGetStreamBasicDescription(format)?.pointee
            else { throw ScanFailure("PCM samples unavailable.") }
            let rate = spec.mSampleRate
            let channels = Int(spec.mChannelsPerFrame)
            let time = CMSampleBufferGetPresentationTimeStamp(sample).seconds
            guard rate >= 1, channels > 0, time.isFinite else { throw ScanFailure("Invalid audio timebase.") }
            let bytes = CMBlockBufferGetDataLength(buffer)
            guard bytes > 0, bytes % (4*channels) == 0 else { throw ScanFailure("Invalid PCM data.") }
            var data = [Float](repeating: 0, count: bytes / 4)
            let status = data.withUnsafeMutableBytes {
                CMBlockBufferCopyDataBytes(buffer, atOffset: 0, dataLength: bytes, destination: $0.baseAddress!)
            }
            guard status == noErr else { throw ScanFailure("Could not decode audio buffer.") }
            let coefficient = 1 - exp(-2 * Double.pi * 160 / rate)
            for i in stride(from: 0, to: data.count, by: channels) {
                let t = time + Double(i / channels) / rate
                guard t >= 0 else { continue }
                let target = Int(t * 50)
                if target > index {
                    flush()
                    if target > index + 1 {
                        low = 0
                        previous = 0
                    }
                    index = target
                }
                var x = 0.0
                for c in 0..<channels {
                    let v = Double(data[i+c])
                    guard v.isFinite else { continue }
                    x += v / Double(channels)
                    energy += (v*v) / Double(channels)
                }
                low += coefficient * (x - low)
                bass += low*low
                high += (x-previous)*(x-previous)
                previous = x
                count += 1
            }
        }
        guard reader.status == .completed else { throw reader.error ?? ScanFailure("Incomplete audio analysis.") }
        flush()
        return bins
    }
}

private struct Fit {
    var x = 0.0, y = 0.0, zoom = 1.0, angle = 0.0
    var error = 0.0
}

private struct Thumbnail {
    static let n = 48
    var y = [Double]()
    var histogram = [Double](repeating: 0, count: 24)
    var luma = 0.0, chroma = 0.0, warmth = 0.0, contrast = 0.0, detail = 0.0
    init(_ image: CGImage) throws {
        let n = Self.n
        let area = Double(n * n)
        var bytes = [UInt8](repeating: 0, count: n*n*4)
        try bytes.withUnsafeMutableBytes { ptr in
            guard let canvas = CGContext(data: ptr.baseAddress, width: n, height: n,
                bitsPerComponent: 8, bytesPerRow: 4*n, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue)
            else { throw ScanFailure("Thumbnail allocation failed.") }
            canvas.interpolationQuality = .medium
            canvas.draw(image, in: CGRect(x: 0, y: 0, width: n, height: n))
        }
        y.reserveCapacity(n*n)
        var yy = 0.0
        for i in 0..<(n*n) {
            let r = Double(bytes[4*i])/255
            let g = Double(bytes[4*i+1])/255
            let b = Double(bytes[4*i+2])/255
            let v = 0.299*r + 0.587*g + 0.114*b
            for c in 0..<3 {
                histogram[8*c + Int(bytes[4*i+c])/32] += 1 / (3*area)
            }
            y.append(v)
            luma += v/area
            yy += v*v/area
            chroma += (max(r,g,b)-min(r,g,b))/area
            warmth += (r-b)/area
            if i >= n { detail += abs(y[i-n]-v)/area }
            if i % n != 0 { detail += abs(y[i-1]-v)/area }
        }
        contrast = sqrt(max(0, yy-luma*luma))
    }

    // Corner, center and border statistics used for vignette and frame estimates.
    func extra() -> FrameExtra {
        let n = Self.n
        var e = FrameExtra()
        var corner = 0.0, center = 0.0, ring = [Double](), inner = 0.0, innerCount = 0.0
        for j in 0..<n {
            for i in 0..<n {
                let v = y[j*n+i]
                if (i < 8 || i >= n-8) && (j < 8 || j >= n-8) { corner += v/256 }
                if (16..<32).contains(i) && (16..<32).contains(j) { center += v/256 }
                if i < 2 || j < 2 || i >= n-2 || j >= n-2 { ring.append(v) }
                else if (6..<(n-6)).contains(i) && (6..<(n-6)).contains(j) { inner += v; innerCount += 1 }
            }
        }
        let mean = ring.reduce(0,+)/Double(ring.count)
        e.corner = corner
        e.center = center
        e.border = mean
        e.borderSpread = sqrt(ring.map { ($0-mean)*($0-mean) }.reduce(0,+)/Double(ring.count))
        e.interior = inner/max(1,innerCount)
        return e
    }

    // Fraction of small isolated highlights, such as sparkles or glitter, in a 96 px frame.
    static func specks(_ image: CGImage) throws -> Double {
        let n = 96
        var bytes = [UInt8](repeating: 0, count: n*n*4)
        try bytes.withUnsafeMutableBytes { ptr in
            guard let canvas = CGContext(data: ptr.baseAddress, width: n, height: n,
                bitsPerComponent: 8, bytesPerRow: 4*n, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue)
            else { throw ScanFailure("Thumbnail allocation failed.") }
            canvas.draw(image, in: CGRect(x: 0, y: 0, width: n, height: n))
        }
        var luma = [Double](repeating: 0, count: n*n)
        for i in 0..<(n*n) {
            luma[i] = (0.299*Double(bytes[4*i]) + 0.587*Double(bytes[4*i+1]) + 0.114*Double(bytes[4*i+2]))/255
        }
        var count = 0.0
        for j in 2..<(n-2) {
            for i in 2..<(n-2) {
                let v = luma[j*n+i]
                guard v > 0.85 else { continue }
                let around = (luma[j*n+i-2] + luma[j*n+i+2] + luma[(j-2)*n+i] + luma[(j+2)*n+i])/4
                if v - around > 0.3 { count += 1 }
            }
        }
        return count / Double((n-4)*(n-4))
    }

    // Align the interior of two thumbnails using a sparse grid, bilinear
    // sampling and coarse-to-fine coordinate descent. Ignore DC offsets.
    func align(to next: Thumbnail, ratio: Double) -> Fit {
        let n = Self.n
        // Gain compensation keeps fades and flashes from reading as content changes.
        let gain = min(4, max(0.25, next.contrast/max(contrast, 0.001)))
        func cost(_ f: Fit) -> Double {
            var sum = 0.0
            let cosine = f.zoom*cos(f.angle), sine = f.zoom*sin(f.angle)
            for j in stride(from: 7, through: 40, by: 3) {
                for i in stride(from: 7, through: 40, by: 3) {
                    let u = Double(i)-23.5, v = Double(j)-23.5
                    let a = min(46.99,max(0,u*cosine - v*sine/ratio + 23.5 + f.x))
                    let b = min(46.99,max(0,v*cosine + u*sine*ratio + 23.5 + f.y))
                    let dy = b - floor(b)
                    let dx = a - floor(a)
                    let k = Int(b)*n + Int(a)
                    let top = next.y[k]*(1-dx) + next.y[k+1]*dx
                    let lower = next.y[k+n]*(1-dx) + next.y[k+n+1]*dx
                    let value = top*(1-dy) + lower*dy
                    sum += abs((y[j*n+i] - luma)*gain - value + next.luma)
                }
            }
            return sum / 144
        }
        var best = Fit()
        best.error = cost(best)
        if best.error < 0.002 { return best }
        for step in [2.0, 1, 0.5, 0.25, 0.125] {
            for axis in 0..<4 {
                let center = best
                for sign in [-1.0, 1] {
                    var f = center
                    switch axis {
                    case 0: f.x += sign*step
                    case 1: f.y += sign*step
                    case 2: f.zoom += sign*step*0.035
                    default: f.angle += sign*step*0.03
                    }
                    f.error = cost(f)
                    if f.error + 0.0002 < best.error { best = f }
                }
            }
        }
        best.x /= Double(n)
        best.y /= Double(n)
        return best
    }
}

enum Analysis {
    static func audio(_ url: URL) throws -> Rhythm {
        let asset = AVURLAsset(url: url)
        let bins = try AudioScan.windows(asset)
        guard !bins.isEmpty else { return Rhythm() }
        let duration = asset.duration.seconds
        guard duration.isFinite, duration > 0 else { throw ScanFailure("Invalid duration.") }
        var rhythm = Rhythm()
        let size = min(1024,bins.count)
        rhythm.wave = [Double](repeating:0, count:size)
        var flux = [Double]()
        var prior = [0.0, 0.0, 0.0]
        for bin in bins {
            let j = min(size-1,Int(Double(size)*bin.time/duration))
            rhythm.wave[j] = max(rhythm.wave[j],bin.rms)
            let bands = [bin.rms,bin.bass,bin.high*2]
            var change = 0.0
            for k in 0..<3 {
                let level = log(1 + 40*bands[k])
                change += max(0,level-prior[k])
                prior[k] = level
            }
            flux.append(change)
        }
        let peak = max(0.001,rhythm.wave.max() ?? 0)
        rhythm.wave = rhythm.wave.map{$0/peak}
        // Positive energy flux peaks are synchronization candidates. These
        // times are actual transients, not an extrapolated metronome.
        var histogram = [Double](repeating:0,count:201)
        for i in flux.indices {
            if i % 500 == 0 { try Task.checkCancellation() }
            let context = flux[max(0,i-24)...min(i+24,flux.count-1)]
            let floor = context.reduce(0,+)/Double(context.count)
            guard flux[i] > 1.6*floor + 0.10,
                  flux[i] == flux[max(0,i-5)...min(i+5,flux.count-1)].max(),
                  bins[i].time - (rhythm.beats.last ?? -1) >= 0.14 else { continue }
            for t in rhythm.beats.suffix(4) {
                var tempo = 60/(bins[i].time-t)
                guard tempo > 20 else { continue }
                while tempo > 175 { tempo /= 2 }
                while tempo < 78 { tempo *= 2 }
                for offset in -5...5 {
                    histogram[Int(tempo.rounded())+offset] += 1 - Double(abs(offset))/6
                }
            }
            rhythm.beats.append(bins[i].time)
        }
        if rhythm.beats.count >= 4, let votes = histogram.max(), votes >= 3,
           let tempo = histogram.firstIndex(of:votes) {
            rhythm.bpm = Double(tempo)
        }
        return rhythm
    }

    private static func generator(_ asset: AVAsset) -> AVAssetImageGenerator {
        let source = AVAssetImageGenerator(asset:asset)
        source.appliesPreferredTrackTransform = true
        source.maximumSize = CGSize(width:800,height:800)
        source.requestedTimeToleranceBefore = .zero
        source.requestedTimeToleranceAfter = .zero
        return source
    }

    private static func faceWidth(_ image:CGImage) -> Double {
        let faces = VNDetectFaceRectanglesRequest()
        try? VNImageRequestHandler(cgImage:image, options:[:]).perform([faces])
        return Double(faces.results?.map{$0.boundingBox.width}.max() ?? 0)
    }

    private static func measure(_ frame: Thumbnail, _ t:Double) -> Sample {
        Sample(time:t, light:frame.luma, chroma:frame.chroma, warmth:frame.warmth,
               contrast:frame.contrast, sharp:frame.detail)
    }

    static func footage(_ url:URL) throws -> [Sample] {
        func sample(_ image:CGImage, _ t:Double) throws -> Sample {
            var s = measure(try Thumbnail(image), t)
            s.face = faceWidth(image)
            return s
        }
        if let source = CGImageSourceCreateWithURL(url as CFURL,nil) {
            let options: [CFString:Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways:true,
                kCGImageSourceCreateThumbnailWithTransform:true,
                kCGImageSourceThumbnailMaxPixelSize:800
            ]
            if let image = CGImageSourceCreateThumbnailAtIndex(source,0,options as CFDictionary) {
                return [try sample(image,0)]
            }
        }
        let asset = AVURLAsset(url:url)
        guard let track = asset.tracks(withMediaType:.video).first else { throw ScanFailure("No video or photo.") }
        let source = generator(asset)
        let range = track.timeRange
        guard range.duration.seconds > 0, range.duration.seconds.isFinite else { throw ScanFailure("Invalid video duration.") }
        let count = Int(min(16,ceil(range.duration.seconds*2)))
        var samples = [Sample]()
        for i in 0..<count {
            try Task.checkCancellation()
            try autoreleasepool {
                let t = range.start.seconds + range.duration.seconds*Double(i)/Double(count)
                var pts = CMTime.zero
                if let frame = try? source.copyCGImage(at:CMTime(seconds:t,preferredTimescale:60000),actualTime:&pts) {
                    samples.append(try sample(frame,pts.seconds))
                }
            }
        }
        guard !samples.isEmpty else { throw ScanFailure("No decodable video frames.") }
        return samples
    }

    private static func readTitle(_ shot:inout Shot, _ image:CGImage) -> (outro:Bool, vhs:Bool) {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = false
        try? VNImageRequestHandler(cgImage:image,options:[:]).perform([request])
        var outro = false, vhs = false, largest = 0.0
        for line in request.results ?? [] {
            guard let candidate = line.topCandidates(1).first else { continue }
            let text = candidate.string
            let box = line.boundingBox
            let x = Double(box.midX)-0.5, y = 0.5-Double(box.midY)
            let identifier = text.lowercased().filter{$0.isLetter}
            if identifier.contains("tiktok") {
                if abs(x) < 0.2 && abs(y) < 0.3 { outro = true }
                continue
            }
            if Detect.vhsText(text) && (abs(x) >= 0.25 || abs(y) >= 0.3) {
                vhs = true
                continue
            }
            let height = Double(box.height)
            guard candidate.confidence >= 0.45, abs(x) < 0.36, abs(y) < 0.40,
                  height > largest, !text.contains("@"), !identifier.contains("capcut") else { continue }
            largest = height
            shot.text = text
            shot.tx = x
            shot.ty = y
        }
        if outro { shot.text = "" }
        return (outro, vhs)
    }

    static func reference(_ url:URL, _ progress:@escaping (Double)->Void) throws -> DNA {
        progress(0)
        let asset = AVURLAsset(url:url)
        guard let track = asset.tracks(withMediaType:.video).first else { throw ScanFailure("Select a video reference.") }
        let duration = CMTimeRangeGetEnd(track.timeRange).seconds
        let transform = track.preferredTransform
        let bounds = CGRect(origin:.zero,size:track.naturalSize).applying(transform)
        let ratio = Double(bounds.width / bounds.height)
        guard duration.isFinite, duration > 0, ratio.isFinite, ratio > 0 else { throw ScanFailure("Invalid reference format.") }
        var dna = DNA(duration:duration,ratio:ratio,fps:Double(track.nominalFrameRate),shots:[])
        let reader = try AVAssetReader(asset:asset)
        let output = AVAssetReaderTrackOutput(track:track,outputSettings:[
            kCVPixelBufferPixelFormatTypeKey as String:kCVPixelFormatType_32BGRA
        ])
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { throw ScanFailure("Unsupported video codec.") }
        reader.add(output)
        guard reader.startReading() else { throw reader.error ?? ScanFailure("Could not decode video.") }
        defer { reader.cancelReading() }
        let ci = CIContext(options:[.cacheIntermediates:false])
        let orientation = CGAffineTransform(a:transform.a,b:-transform.b,c:-transform.c,d:transform.d,tx:0,ty:0)
        var previous:Thumbnail?
        var shot = Shot(start:0,score:0,samples:[])
        var frameCount = 0
        var extras = [[FrameExtra]](), current = [FrameExtra]()
        var lastStep = 0.0
        while let buffer = output.copyNextSampleBuffer() {
            try Task.checkCancellation()
            let time = CMSampleBufferGetPresentationTimeStamp(buffer).seconds
            guard time >= 0, (time < duration), time > (shot.samples.last?.time ?? -1),
                  let pixels = CMSampleBufferGetImageBuffer(buffer) else { continue }
            let (frame, specks) = try autoreleasepool { () throws -> (Thumbnail, Double) in
                var image = CIImage(cvPixelBuffer:pixels).transformed(by:orientation)
                let e = image.extent
                image = image.transformed(by:CGAffineTransform(translationX:-e.minX,y:-e.minY))
                image = image.transformed(by:CGAffineTransform(scaleX:96/e.width,y:96/e.height))
                guard let cg = ci.createCGImage(image,from:CGRect(x:0,y:0,width:96,height:96))
                else { throw ScanFailure("Could not measure frame.") }
                return (try Thumbnail(cg), try Thumbnail.specks(cg))
            }
            var s = measure(frame,time)
            var extra = frame.extra()
            extra.specks = specks
            if let last = previous, let p = shot.samples.last {
                let fit = last.align(to:frame,ratio:ratio)
                var colorDistance = 0.0
                for i in frame.histogram.indices {
                    colorDistance += abs(frame.histogram[i]-last.histogram[i])*0.5
                }
                let score = fit.error + 0.10*colorDistance + 0.45*abs(frame.luma-last.luma)
                // A steady brightness ramp with matching structure is a fade, not a cut.
                let step = frame.luma - last.luma
                let fading = fit.error < 0.05 && step*lastStep > 0 && abs(step) > 0.004
                lastStep = step
                if score >= 0.16 && time-shot.start >= 0.09 && !fading {
                    dna.shots.append(shot)
                    extras.append(current)
                    current = []
                    shot = Shot(start:time,score:score,samples:[])
                } else {
                    extra.residual = fit.error
                    s.scale = p.scale
                    s.x = p.x
                    s.y = p.y
                    s.rotation = p.rotation
                    if fit.error < 0.065 && min(last.detail,frame.detail) > 0.01 {
                        s.scale = min(2,max(0.5,p.scale*fit.zoom))
                        s.x = min(0.5,max(-0.5,p.x+fit.x))
                        s.y = min(0.5,max(-0.5,p.y+fit.y))
                        s.rotation = min(60,max(-60,p.rotation + fit.angle*180/Double.pi))
                    }
                }
            }
            previous = frame
            shot.samples.append(s)
            current.append(extra)
            frameCount += 1
            if frameCount % 10 == 0 { progress(0.70*time/duration) }
        }
        guard reader.status == .completed else { throw reader.error ?? ScanFailure("Incomplete video analysis.") }
        guard frameCount > 0 else { throw ScanFailure("Reference has no readable frames.") }
        dna.shots.append(shot)
        extras.append(current)
        if !dna.fps.isFinite || dna.fps <= 0 { dna.fps = Double(frameCount)/duration }

        let source = generator(asset)
        var vhs = [Bool](repeating:false, count:dna.shots.count)
        for i in dna.shots.indices {
            try Task.checkCancellation()
            autoreleasepool {
                let count = dna.shots[i].samples.count
                let t = dna.shots[i].samples[count/2].time
                guard let image = try? source.copyCGImage(at:CMTime(seconds:t,preferredTimescale:60000),actualTime:nil)
                else { return }
                let width = faceWidth(image)
                for j in 0..<count { dna.shots[i].samples[j].face = width }
                let found = readTitle(&dna.shots[i], image)
                vhs[i] = found.vhs
                if found.outro && dna.shots[i].start > max(0,duration-7) && dna.outro == nil {
                    dna.outro = dna.shots[i].start
                }
            }
            progress(0.70 + 0.20*Double(i+1)/Double(dna.shots.count))
        }
        Detect.annotate(&dna.shots, extras:extras, vhs:vhs, ratio:ratio)
        dna.rhythm = try audio(url)
        progress(1)
        return dna
    }
}
