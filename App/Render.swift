import Vision
import AVFoundation
import CoreImage
import ImageIO
import UIKit

private struct RenderFailure: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

private func clockTime(_ t: Double) -> CMTime {
    CMTime(seconds: t, preferredTimescale: 60000)
}

private let colorSpaceFX = CGColorSpace(name: CGColorSpace.sRGB)!
private let renderContext = CIContext(options: [.cacheIntermediates: false])

// Each frame is a pure function of timeline time. Preview and encoder use this same path.
// Keep only active sources, downsample large photos and avoid an unbounded decoded frame cache.
private final class FrameSource {
    let size: CGSize
    var photos = [URL: CIImage]()
    var videos = [URL: (AVAssetImageGenerator, Double, Double)]()
    init(_ size: CGSize) { self.size = size }
    var rect: CGRect { CGRect(origin: .zero, size: size) }

    func photo(_ url: URL) throws -> CIImage {
        if let frame = photos[url] { return frame }
        let options: [String: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways as String: true,
            kCGImageSourceCreateThumbnailWithTransform as String: true,
            kCGImageSourceThumbnailMaxPixelSize as String: Int(max(size.width, size.height) * 1.5)
        ]
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
        else { throw RenderFailure("Cannot decode photo \(url.lastPathComponent).") }
        let frame = CIImage(cgImage: thumbnail)
        photos[url] = frame
        return frame
    }

    func video(_ url: URL, at t: Double) throws -> CIImage {
        if videos[url] == nil {
            let asset = AVURLAsset(url: url)
            guard let track = asset.tracks(withMediaType: .video).first,
                  track.timeRange.duration.seconds > 0, track.timeRange.end.seconds.isFinite
            else { throw RenderFailure("No readable video in \(url.lastPathComponent).") }
            let decoder = AVAssetImageGenerator(asset: asset)
            decoder.appliesPreferredTrackTransform = true
            let edge = max(size.width, size.height) * 1.5
            decoder.maximumSize = CGSize(width: edge, height: edge)
            decoder.requestedTimeToleranceBefore = .zero
            decoder.requestedTimeToleranceAfter = .zero
            let interval = 1 / Double(max(1, track.nominalFrameRate > 0 ? track.nominalFrameRate : 30))
            videos[url] = (decoder, track.timeRange.start.seconds, track.timeRange.end.seconds - interval)
        }
        let (decoder, start, last) = videos[url]!
        let pos = clockTime(max(start, min(last, t)))
        return CIImage(cgImage: try decoder.copyCGImage(at: pos, actualTime: nil))
    }

    var w: CGFloat { size.width }
    var h: CGFloat { size.height }
    var unit: CGFloat { min(w,h) }
    var center: CIVector { CIVector(x: w/2, y: h/2) }
    var clear: CIImage { CIImage(color: .clear).cropped(to: rect) }
    var person = VNGeneratePersonSegmentationRequest()

    func canvas(_ draw: (CGContext)->Void) -> CIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.preferredRange = .standard
        let image = UIGraphicsImageRenderer(size: size, format: format).image { draw($0.cgContext) }
        return CIImage(cgImage: image.cgImage!)
    }

    func fitted(_ image: CIImage) -> CIImage {
        let r = image.extent
        let scale = max(w/r.width,h/r.height)
        let m = CGAffineTransform(translationX:w/2, y:h/2)
            .scaledBy(x:scale, y:scale).translatedBy(x:-r.midX,y:-r.midY)
        return image.transformed(by:m)
    }

    func alpha(_ image: CIImage,_ amount: CGFloat) -> CIImage {
        if amount >= 1 { return image }
        return image.applyingFilter("CIColorMatrix", parameters:[
            "inputAVector": CIVector(x:0,y:0,z:0,w:max(0,amount))
        ])
    }

    func matte(_ image:CIImage,_ mask:CIImage) -> CIImage {
        image.applyingFilter("CIBlendWithMask", parameters:[
            "inputMaskImage":mask, "inputBackgroundImage":clear
        ]).cropped(to:rect)
    }

    func masked(_ image:CIImage,_ shape:String) throws -> CIImage {
        if shape == "None" { return image }
        if shape == "Person" {
            person.qualityLevel = .balanced
            person.outputPixelFormat = kCVPixelFormatType_OneComponent8
            try VNImageRequestHandler(ciImage:image.cropped(to:rect),options:[:]).perform([person])
            guard let result = person.results?.first else { throw RenderFailure("Person mask failed. Try a shape mask.") }
            let pixels = CIImage(cvPixelBuffer:result.pixelBuffer)
            let mask = pixels.transformed(by:CGAffineTransform(scaleX:w/pixels.extent.width, y:h/pixels.extent.height))
            return matte(image,mask)
        }
        let mask = canvas { c in
            c.setFillColor(UIColor.black.cgColor)
            c.fill(rect)
            c.setFillColor(UIColor.white.cgColor)
            let inset = rect.insetBy(dx:w*0.08,dy:h*0.08)
            switch shape {
            case "Ellipse": c.fillEllipse(in: inset)
            case "Circle": c.fillEllipse(in:CGRect(x:(w-unit)/2,y:(h-unit)/2,width:unit,height:unit))
            default: c.fill(inset)
            }
        }
        return matte(image,mask)
    }

    func grade(_ input: CIImage,_ s:Style) -> CIImage {
        var f = input
        if s.exposure != 0 { f = f.applyingFilter("CIExposureAdjust",parameters:["inputEV":s.exposure]) }
        if s.contrast != 1 || s.saturation != 1 {
            f = f.applyingFilter("CIColorControls",parameters:[
                "inputContrast":s.contrast, "inputSaturation":s.saturation
            ])
        }
        if s.warmth != 0 {
            let t = CGFloat(s.warmth)*0.4
            f = f.applyingFilter("CIColorMatrix",parameters:[
                "inputRVector": CIVector(x:1+t,y:0,z:0,w:0),
                "inputBVector": CIVector(x:0,y:0,z:1-t,w:0)])
        }
        if s.bloom > 0 {
            f = f.applyingFilter("CIBloom",parameters:["inputIntensity":s.bloom,"inputRadius":unit*0.033])
        }
        if s.vignette > 0 {
            f = f.applyingFilter("CIVignetteEffect",parameters:[
                "inputCenter":center, "inputRadius":unit*0.57,"inputIntensity":s.vignette])
        }
        if s.blur > 0 { f = f.applyingGaussianBlur(sigma:Double(unit)*s.blur*0.035) }
        return f
    }

    func title(_ text:String) -> CIImage {
        canvas { c in
            let style = NSMutableParagraphStyle()
            style.alignment = .center
            let attr:[NSAttributedString.Key:Any] = [
                .font:UIFont.systemFont(ofSize:unit*0.076,weight:.heavy),
                .paragraphStyle:style, .foregroundColor:UIColor.white
            ]
            let string = NSAttributedString(string:text,attributes:attr)
            let bounds = string.boundingRect(with:CGSize(width:w*0.92,height:h),options:.usesLineFragmentOrigin,context:nil)
            c.setShadow(offset:CGSize(width:0,height:unit*0.004),blur:unit*0.015,color:UIColor.black.cgColor)
            string.draw(in:CGRect(x:0.04*w,y:(h-bounds.height)/2,width:0.92*w,height:ceil(bounds.height)+1))
        }
    }

    func frame(_ p:Project,_ time:Double) throws -> CIImage {
        let t = max(0,min(time,p.duration-1e-8))
        var result = CIImage(color:.black).cropped(to:rect)
        let active = p.layers.filter { !$0.hidden && $0.kind != "audio" && $0.start <= t+1e-9 && $0.start+$0.length > t+1e-9 }
        let files = Set(active.map { root.appendingPathComponent($0.file) })
        photos = photos.filter { files.contains($0.key) }
        videos = videos.filter { files.contains($0.key) }
        for l in active {
            try Task.checkCancellation()
            let url = root.appendingPathComponent(l.file)
            let local = max(0,t-l.start)
            var f:CIImage
            switch l.kind {
            case "video": f = fitted(try video(url, at:l.offset + local*l.speed))
            case "photo": f = fitted(try photo(url))
            case "text": f = title(l.title)
            default: throw RenderFailure("Unsupported layer.")
            }
            let s = l.style(local/l.length)
            f = grade(f,s)
            if l.overlay != "None" { f = decoration(l.overlay,local).composited(over:f) }
            f = try masked(f,l.mask)
            let k = CGFloat(s.shake)
            let px = w*(0.5+CGFloat(s.x))+unit*k*CGFloat(sin(local*48)+0.4*sin(local*87))*0.026
            let py = h*(0.5-CGFloat(s.y))+unit*k*CGFloat(sin(local*53))*0.025
            let a = -CGFloat(s.rotation)*CGFloat.pi/180 + k*CGFloat(cos(local*37))*0.017
            let scale = max(0.001,CGFloat(s.scale)*(1+k*0.14))
            let m = CGAffineTransform(translationX:px,y:py).rotated(by:a)
                .scaledBy(x:scale,y:scale).translatedBy(x:-w/2,y:-h/2)
            f = f.transformed(by:m).cropped(to:rect)
            f = transition(f,l,local)
            result = alpha(f,CGFloat(s.opacity)).composited(over:result).cropped(to:rect)
        }
        return result
    }

    func decoration(_ kind:String,_ time:Double) -> CIImage {
        canvas { c in
            let white = UIColor.white.cgColor
            c.setStrokeColor(white)
            c.setFillColor(white)
            c.setLineWidth(unit*0.002)
            if kind == "Frame" {
                c.setLineWidth(unit*0.046)
                c.stroke(rect.insetBy(dx:unit*0.03,dy:unit*0.03))
                return
            }
            if kind == "VHS" {
                c.setFillColor(UIColor(white:0,alpha:0.22).cgColor)
                for j in 0..<180 {
                    c.fill(CGRect(x:0,y:h*CGFloat(j)/180,width:w,height:h/480))
                }
                let timestamp = String(format:"▶ PLAY    %02d:%02d",Int(time)/60,Int(time)%60)
                (timestamp as NSString).draw(at:CGPoint(x:w*0.06,y:h*0.07),withAttributes:[
                    .font:UIFont.monospacedSystemFont(ofSize:unit*0.039,weight:.bold),
                    .foregroundColor:UIColor.white])
                return
            }
            for i in 1...(kind == "Ripples" ? 4 : 64) {
                let n = Double(i)
                func fraction(_ v: Double) -> CGFloat { CGFloat(v-floor(v)) }
                let x = w * fraction(0.754877*n+0.012*sin(time+n))
                let speed = kind == "Rain" ? 0.93 : kind == "Snow" ? 0.14 : -0.072
                let y = h * fraction(0.56984*n + time*speed*(0.8+0.25*sin(n)))
                let pulse = CGFloat(0.5 + 0.5*sin(time*3.5+n))
                var r = unit * (0.0015 + pulse*0.004)
                c.setAlpha(pulse*0.76)
                switch kind {
                case "Rain":
                    c.move(to:CGPoint(x:x,y:y)); c.addLine(to:CGPoint(x:x,y:y+unit*0.07)); c.strokePath()
                    continue
                case "Hearts":
                    ("♥" as NSString).draw(at:CGPoint(x:x,y:y),withAttributes:[
                        .font:UIFont.boldSystemFont(ofSize:unit*0.028),.foregroundColor:UIColor.systemPink])
                    continue
                case "Ripples":
                    let a = fraction(n/4+time*0.31)
                    r = unit*a
                    c.setAlpha((1-a)*0.45)
                    c.strokeEllipse(in:CGRect(x:w/2-r,y:h/2-r,width:2*r,height:2*r))
                    continue
                case "Sparkles":
                    c.fillEllipse(in:CGRect(x:x-4*r,y:y-r/4,width:8*r,height:r/2))
                    c.fillEllipse(in:CGRect(x:x-r/4,y:y-4*r,width:r/2,height:8*r))
                case "Bokeh": r *= 11; c.setAlpha(pulse*0.12)
                case "Dust": r *= 0.36
                case "Embers": c.setFillColor(UIColor.orange.cgColor)
                default: break
                }
                c.fillEllipse(in:CGRect(x:x-r,y:y-r,width:r*2,height:r*2))
            }
        }
    }

    func transition(_ image: CIImage,_ layer:Layer,_ time:Double) -> CIImage {
        let name = layer.transition
        let span = min(layer.fade,layer.length/2)
        guard span > 0 && name != "Cut" else { return image }
        let edge = name == "Dissolve" ? time : min(time,layer.length-time)
        if edge >= span { return image }
        let p = CGFloat(max(0,edge/span))
        let a = p*p*(3-2*p)
        let b = 1-a
        func warp(_ sx:CGFloat,_ sy:CGFloat,_ radians:CGFloat=0,
                  _ x:CGFloat=0,_ y:CGFloat=0,_ mirrorEdge:Bool=false) -> CIImage {
            let m = CGAffineTransform(translationX:w*(0.5+x),y:h*(0.5+y))
                .rotated(by:radians).scaledBy(x:max(0.001,sx),y:max(0.001,sy))
                .translatedBy(x:-w/2,y:-h/2)
            return (mirrorEdge ? image.clampedToExtent() : image).transformed(by:m).cropped(to:rect)
        }
        func zoom(_ amount:CGFloat,_ angle:CGFloat=0)->CIImage {
            warp(1+amount,1+amount,angle)
        }
        func filter(_ name:String,_ params:[String:Any])->CIImage {
            image.clampedToExtent().applyingFilter(name,parameters:params).cropped(to:rect)
        }
        func wash(_ color:CIColor) -> CIImage {
            alpha(CIImage(color:color).cropped(to:rect),b).composited(over:image)
        }
        func reveal(_ draw:(CGContext)->Void)->CIImage {
            if a < 0.00001 { return clear }
            return matte(image,canvas { c in
                c.setFillColor(UIColor.black.cgColor); c.fill(rect)
                c.setFillColor(UIColor.white.cgColor); draw(c)
            })
        }
        switch name {
        case "Dissolve","Fade": return alpha(image,a)
        case "Dip": return wash(.black)
        case "White flash": return wash(.white)
        case "Amber wash": return wash(CIColor(red:1,green:0.29,blue:0.02))
        case "Blue wash": return wash(CIColor(red:0.08,green:0.21,blue:1))
        case "Zoom": return zoom(0.38*b)
        case "Punch": return zoom(b*b*1.45)
        case "Pull back": return zoom(-0.55*b)
        case "Shrink": return alpha(zoom(-0.95*b),a)
        case "Spin": return zoom(b*1.6,b*2)
        case "Reverse spin": return zoom(b*1.6,-b*2)
        case "Tilt": return zoom(0.32*b,b*0.14)
        case "Tumble": return alpha(zoom(-0.78*b,b*3.14),a)
        case "Bounce": return zoom(0.42*b*abs(cos(p*6)))
        case "Stretch": return warp(1+b*2,1)
        case "Tower": return warp(1,1+b*2)
        case "Squeeze": return warp(a,1)
        case "Collapse": return warp(1,a)
        case "Shake":
            return warp(1+b*0.24,1+b*0.24,b*0.03*sin(14*p),b*0.06*sin(21*p),b*0.04*cos(35*p))
        case "Slide left": return warp(1,1,0,-b,0)
        case "Slide right": return warp(1,1,0,b,0)
        case "Slide up": return warp(1,1,0,0,b)
        case "Slide down": return warp(1,1,0,0,-b)
        case "Whip":
            let direction:CGFloat = time < span ? 1 : -1
            return warp(1,1,0,direction*b*0.66,0,true).clampedToExtent()
                .applyingFilter("CIMotionBlur",parameters:["inputRadius":unit*b*0.1,"inputAngle":0]).cropped(to:rect)
        case "Blur": return filter("CIGaussianBlur",["inputRadius":unit*b*0.045])
        case "Zoom blur": return filter("CIZoomBlur",["inputCenter":center,"inputAmount":unit*b*0.09])
        case "Streak","Vertical streak","Diagonal streak":
            let angle = name == "Streak" ? 0.0 : name == "Vertical streak" ? Double.pi/2 : Double.pi/4
            return filter("CIMotionBlur",["inputRadius":unit*b*0.08,"inputAngle":angle])
        case "Bloom": return filter("CIBloom",["inputIntensity":b,"inputRadius":unit*b*0.047])
        case "Exposure": return filter("CIExposureAdjust",["inputEV":b*3])
        case "Dim": return filter("CIExposureAdjust",["inputEV":-b*4])
        case "Monochrome": return filter("CIColorControls",["inputSaturation":a])
        case "Sepia": return filter("CISepiaTone",["inputIntensity":b])
        case "Hue sweep": return filter("CIHueAdjust",["inputAngle":3.14*b])
        case "Negative": return alpha(image.applyingFilter("CIColorInvert"),b).composited(over:image)
        case "Pixelate": return filter("CIPixellate",["inputScale":1+unit*b*0.07,"inputCenter":center])
        case "Crystals": return filter("CICrystallize",["inputRadius":1+unit*b*0.04,"inputCenter":center])
        case "Fisheye","Pinch":
            return filter("CIBumpDistortion",["inputCenter":center,"inputRadius":unit*0.72,
                                                "inputScale":name == "Fisheye" ? b : -b])
        case "Twirl","Vortex":
            let f = name == "Twirl" ? "CITwirlDistortion" : "CIVortexDistortion"
            return filter(f,["inputCenter":center,"inputRadius":unit*0.62,"inputAngle":b*4])
        case "Wipe left": return reveal { $0.fill(CGRect(x:0,y:0,width:w*a,height:h)) }
        case "Wipe right": return reveal { $0.fill(CGRect(x:w*b,y:0,width:w*a,height:h)) }
        case "Wipe top": return reveal { $0.fill(CGRect(x:0,y:0,width:w,height:h*a)) }
        case "Wipe bottom": return reveal { $0.fill(CGRect(x:0,y:b*h,width:w,height:h*a)) }
        case "Shutter": return reveal { $0.fill(rect.insetBy(dx:0,dy:h*b/2)) }
        case "Curtain": return reveal { $0.fill(rect.insetBy(dx:w*b/2,dy:0)) }
        case "Window": return reveal { $0.fill(rect.insetBy(dx:w*b/2,dy:h*b/2)) }
        case "Circle","Iris":
            let diameter = sqrt(w*w+h*h)*(name == "Iris" ? b : a)
            return reveal { c in
                if name == "Iris" { c.fill(rect); c.setFillColor(UIColor.black.cgColor) }
                c.fillEllipse(in:CGRect(x:(w-diameter)/2,y:(h-diameter)/2,width:diameter,height:diameter))
            }
        case "Diamond":
            return reveal { c in
                c.translateBy(x:w/2,y:h/2); c.scaleBy(x:w,y:h); c.rotate(by:CGFloat.pi/4)
                let r = a*sqrt(CGFloat(0.5))
                c.fill(CGRect(x:-r,y:-r,width:r*2,height:r*2))
            }
        case "Diagonal":
            return reveal { c in
                c.move(to:.zero); c.addLine(to:CGPoint(x:w*2*a,y:0))
                c.addLine(to:CGPoint(x:0,y:h*2*a)); c.closePath(); c.fillPath()
            }
        case "Clock":
            return reveal { c in
                c.move(to:CGPoint(x:w/2,y:h/2))
                c.addArc(center:CGPoint(x:w/2,y:h/2),radius:max(w,h),startAngle:0,endAngle:2*CGFloat.pi*a,clockwise:false)
                c.closePath(); c.fillPath()
            }
        case "Blinds","Stripes","Tiles","Dots","Checker","Scatter":
            let nx:Int = name == "Blinds" ? 1 : 16
            let ny:Int = name == "Stripes" ? 1 : 16
            let dx:CGFloat = w/CGFloat(nx)
            let dy:CGFloat = h/CGFloat(ny)
            func cell(_ c:CGContext,_ i:Int,_ j:Int) {
                let box = CGRect(x:dx*CGFloat(i),y:dy*CGFloat(j),width:dx,height:dy)
                switch name {
                case "Checker":
                    let parity:CGFloat = CGFloat((i+j)%2)
                    let shrink:CGFloat = min(1,max(0,2*b-parity))
                    c.fill(box.insetBy(dx:dx*shrink/2,dy:0))
                case "Scatter":
                    let hash:Int = (i*71+j*47+i*j*17)%113
                    if CGFloat(hash) < a*113 { c.fill(box.integral) }
                case "Dots":
                    let inset:CGFloat = 0.5-a*0.71
                    c.fillEllipse(in:box.insetBy(dx:dx*inset,dy:dy*inset))
                default:
                    let ix:CGFloat = nx == 1 ? 0 : dx*b/2
                    let iy:CGFloat = ny == 1 ? 0 : dy*b/2
                    c.fill(box.insetBy(dx:ix,dy:iy))
                }
            }
            return reveal { (c:CGContext) in
                for j in 0..<ny {
                    for i in 0..<nx { cell(c,i,j) }
                }
            }
        default: return image
        }
    }
}

private func encode(_ asset: AVAsset, preset: String, mix: AVAudioMix? = nil,
                    to url: URL, type: AVFileType) async throws {
    guard let session = AVAssetExportSession(asset: asset, presetName: preset)
    else { throw RenderFailure("This media cannot be exported.") }
    session.audioMix = mix
    session.outputURL = url
    session.outputFileType = type
    try Task.checkCancellation()
    await withTaskCancellationHandler(operation: {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            session.exportAsynchronously { continuation.resume() }
            if Task.isCancelled { session.cancelExport() }
        }
    }, onCancel: { session.cancelExport() })
    try Task.checkCancellation()
    guard session.status == .completed else {
        throw session.error ?? RenderFailure("Could not export sound or attach it to the picture.")
    }
}

private func mux(picture: URL, sound: URL, into result: URL) async throws {
    let av = AVMutableComposition()
    for (kind, url) in [(AVMediaType.video, picture), (AVMediaType.audio, sound)] {
        let source = AVURLAsset(url: url)
        guard let from = source.tracks(withMediaType: kind).first,
              let to = av.addMutableTrack(withMediaType: kind, preferredTrackID: kCMPersistentTrackID_Invalid)
        else { throw RenderFailure("Could not read rendered track.") }
        var span = from.timeRange
        if kind == .audio && span.end > av.duration {
            span.duration = CMTimeSubtract(av.duration, span.start)
        }
        try to.insertTimeRange(span, of: from, at: span.start)
    }
    try await encode(av, preset: AVAssetExportPresetPassthrough, to: result, type: .mp4)
}

enum Render {
    static let transitions = [
        "Cut","Dissolve","Fade","Dip","White flash","Amber wash","Blue wash","Zoom",
        "Punch","Pull back","Shrink","Spin","Reverse spin","Tilt","Tumble","Bounce",
        "Stretch","Tower","Squeeze","Collapse","Shake","Slide left","Slide right","Slide up",
        "Slide down","Whip","Blur","Zoom blur","Streak","Vertical streak","Diagonal streak","Bloom",
        "Exposure","Dim","Monochrome","Sepia","Hue sweep","Negative","Pixelate","Crystals",
        "Fisheye","Pinch","Twirl","Vortex","Wipe left","Wipe right","Wipe top","Wipe bottom",
        "Shutter","Curtain","Window","Circle","Iris","Diamond","Diagonal","Clock",
        "Blinds","Stripes","Tiles","Dots","Checker","Scatter",
    ]
    static let overlays = ["None","Sparkles","VHS","Frame","Rain","Snow","Embers","Hearts","Ripples","Bokeh","Dust"]
    static let masks = ["None","Rectangle","Ellipse","Circle","Person"]

    static func dimensions(_ ratio:Double,_ edge:Int) -> CGSize {
        func even(_ n:Double) -> CGFloat { CGFloat(round(n*0.5)*2) }
        return CGSize(width:even(Double(edge)*max(1,ratio)),height:even(Double(edge)*max(1,1/ratio)))
    }

    static func still(_ p:Project,_ time:Double) throws -> UIImage {
        try p.check()
        let sources = FrameSource(dimensions(p.ratio,360))
        let image = try sources.frame(p,time)
        guard let cg = renderContext.createCGImage(image,from:sources.rect,format:.RGBA8,colorSpace:colorSpaceFX)
        else { throw RenderFailure("Cannot render preview.") }
        return UIImage(cgImage:cg)
    }

    private static func audio(_ layers:[Layer],to url:URL) async throws {
        let composition = AVMutableComposition()
        var params = [AVAudioMixInputParameters]()
        for layer in layers {
            try Task.checkCancellation()
            let asset = AVURLAsset(url:root.appendingPathComponent(layer.file))
            guard let input = asset.tracks(withMediaType:.audio).first,
                  let track = composition.addMutableTrack(withMediaType:.audio,preferredTrackID:kCMPersistentTrackID_Invalid)
            else { throw RenderFailure("Missing audio in \(layer.title).") }
            let requested = CMTimeRange(start:clockTime(layer.offset),duration:clockTime(layer.length))
            let available = CMTimeRange(start:max(requested.start,input.timeRange.start),end:min(requested.end,input.timeRange.end))
            guard available.duration.seconds > 0 else { throw RenderFailure("Audio trim is outside the file.") }
            let start = clockTime(layer.start+available.start.seconds-layer.offset)
            try track.insertTimeRange(available,of:input,at:start)
            let item = AVMutableAudioMixInputParameters(track:track)
            let level = Float(min(1,layer.volume))
            let half = floor(available.duration.seconds*30000)/60000
            let fade = clockTime(min(layer.fade,half))
            if fade > .zero {
                item.setVolumeRamp(fromStartVolume:0,toEndVolume:level,timeRange:CMTimeRange(start:start,duration:fade))
                let release = CMTimeSubtract(CMTimeAdd(start,available.duration),fade)
                item.setVolumeRamp(fromStartVolume:level,toEndVolume:0,timeRange:CMTimeRange(start:release,duration:fade))
            } else {
                item.setVolume(level,at:start)
            }
            params.append(item)
        }
        let mix = AVMutableAudioMix()
        mix.inputParameters = params
        try await encode(composition,preset:AVAssetExportPresetAppleM4A,mix:mix,to:url,type:.m4a)
    }

    static func export(_ p:Project,_ size:Int,_ hevc:Bool,
                       _ progress:@escaping (Double)->Void) async throws -> URL {
        try p.check()
        guard p.layers.contains(where:{ !$0.hidden && $0.kind != "audio" }), size >= 64, size <= 2160
        else { throw RenderFailure("Choose a supported size and add a visible layer.") }
        let sources = FrameSource(dimensions(p.ratio,size))
        let w = Int(sources.w), h = Int(sources.h)
        guard max(w,h)<=4096 else { throw RenderFailure("Long edge exceeds 4096 pixels. Choose a smaller size.") }
        let fm = FileManager.default
        func temp(_ ext:String)->URL {
            fm.temporaryDirectory.appendingPathComponent("FX-"+UUID().uuidString+"."+ext)
        }
        let video = temp("mp4"), mix = temp("m4a"), result = temp("mp4")
        var success = false
        defer {
            try? fm.removeItem(at:video)
            try? fm.removeItem(at:mix)
            if !success { try? fm.removeItem(at:result) }
        }
        let writer = try AVAssetWriter(outputURL:video,fileType:.mp4)
        let codec:AVVideoCodecType = hevc ? .hevc : .h264
        var settings:[String:Any] = [AVVideoCodecKey:codec, AVVideoWidthKey:w, AVVideoHeightKey:h]
        if p.bitrate > 0 {
            settings[AVVideoCompressionPropertiesKey] = [AVVideoAverageBitRateKey:p.bitrate*1000000]
        }
        guard writer.canApply(outputSettings:settings,forMediaType:.video)
        else { throw RenderFailure("This encoder configuration is not supported.") }
        let input = AVAssetWriterInput(mediaType:.video,outputSettings:settings)
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput:input,sourcePixelBufferAttributes:[
            kCVPixelBufferPixelFormatTypeKey as String:kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String:w, kCVPixelBufferHeightKey as String:h,
            kCVPixelBufferIOSurfacePropertiesKey as String:[String:Any]()
        ])
        guard writer.canAdd(input) else { throw RenderFailure("Cannot start encoder.") }
        writer.add(input)
        func failure() -> Error { writer.error ?? RenderFailure("Video encoding failed.") }
        guard writer.startWriting() else { throw failure() }
        defer { if writer.status == .writing { writer.cancelWriting() } }
        writer.startSession(atSourceTime:.zero)
        let count = max(1,Int(ceil(p.duration*Double(p.fps)-1e-8)))
        func frameTime(_ i:Int) -> CMTime { CMTime(value:Int64(i),timescale:Int32(p.fps)) }
        for i in 0..<count {
            try Task.checkCancellation()
            let stall = Date()
            while !input.isReadyForMoreMediaData {
                guard writer.status == .writing, Date().timeIntervalSince(stall)<60 else { throw failure() }
                try await Task.sleep(nanoseconds:5_000_000)
            }
            try autoreleasepool {
                var pixel:CVPixelBuffer?
                guard let pool = adaptor.pixelBufferPool,
                      CVPixelBufferPoolCreatePixelBuffer(nil,pool,&pixel) == kCVReturnSuccess,
                      let target = pixel else { throw RenderFailure("Cannot allocate frame. Try a smaller size.") }
                let pts = frameTime(i)
                let image = try sources.frame(p,pts.seconds)
                renderContext.render(image,to:target,bounds:sources.rect,colorSpace:colorSpaceFX)
                guard adaptor.append(target,withPresentationTime:pts) else { throw failure() }
            }
            if i % 3 == 0 { progress(0.92*Double(i+1)/Double(count)) }
        }
        writer.endSession(atSourceTime:frameTime(count))
        input.markAsFinished()
        await writer.finishWriting()
        guard writer.status == .completed else { throw failure() }
        try Task.checkCancellation()
        let music = p.layers.filter { $0.kind == "audio" && !$0.hidden }
        if music.isEmpty {
            try fm.moveItem(at:video,to:result)
        } else {
            progress(0.94)
            try await audio(music,to:mix)
            progress(0.97)
            try await mux(picture:video,sound:mix,into:result)
        }
        try Task.checkCancellation()
        let probe = AVURLAsset(url:result)
        guard let track = probe.tracks(withMediaType:.video).first, track.naturalSize == sources.size,
              abs(track.timeRange.duration.seconds-frameTime(count).seconds)<1.5/Double(p.fps),
              music.isEmpty || !probe.tracks(withMediaType:.audio).isEmpty
        else { throw RenderFailure("Output track verification failed.") }
        success = true
        progress(1)
        return result
    }
}
