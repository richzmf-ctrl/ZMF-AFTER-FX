import SwiftUI

private func stamp(_ seconds: Double) -> String {
    String(format: "%.3f s", seconds)
}

struct Timeline: View {
    @Binding var p: Project
    @Binding var time: Double
    var media: [Media]

    @State private var selected: UUID?
    @State private var zoom: CGFloat = 1
    @GestureState private var pinch: CGFloat = 1

    private var frameStep: Double { 1 / Double(p.fps) }
    private var duration: Double { max(frameStep, p.duration) }
    private var layerIndex: Int? { p.layers.firstIndex { $0.id == selected } }

    private func name(_ l: Layer) -> String {
        if l.kind == "text" { return l.title }
        return media.first { $0.file == l.file }?.name ?? l.kind.capitalized
    }
    private func tint(_ kind: String) -> Color {
        switch kind {
        case "audio": return .mint
        case "text": return .orange
        case "photo": return .purple
        default: return .blue
        }
    }
    private func select(_ l: Layer, _ at: Double) {
        selected = l.id
        time = max(l.start, min(at, l.start + l.length - frameStep * 0.01))
    }
    private func add(_ m: Media?, kind: String) {
        var l = Layer(kind: kind)
        l.file = m?.file ?? ""
        l.title = kind == "text" ? "Your title" : ""
        l.start = min(time, 7200 - frameStep)
        if kind == "audio" || kind == "video" {
            l.length = max(frameStep, m?.duration ?? 3)
        }
        l.length = min(7200 - l.start, l.length)
        p.layers.append(l)
        select(l, l.start)
    }
    private func split() {
        guard let j = layerIndex, let pieces = p.layers[j].divided(at: time) else { return }
        p.layers.replaceSubrange(j...j, with:[pieces.0,pieces.1])
        select(pieces.1,time)
    }
    private var addMenu: some View {
        Menu {
            Button("Text") { add(nil, kind: "text") }
            ForEach(["video", "photo", "audio"], id: \.self) { kind in
                let files = media.filter { $0.kind == kind || (kind == "audio" && $0.kind == "video") }
                if !files.isEmpty {
                    Menu(kind.capitalized) {
                        ForEach(files, id: \.file) { m in
                            Button(m.name) { add(m, kind: kind) }
                        }
                    }
                }
            }
        } label: {
            Label("Layer", systemImage: "plus")
        }.buttonStyle(.bordered)
    }
    private var transport: some View {
        HStack {
            Button { time = max(0, (ceil(time / frameStep - 1e-6) - 1) * frameStep) } label: {
                Image(systemName: "backward.frame.fill")
            }.accessibilityLabel("Previous frame")
            Slider(value: $time, in: 0...duration).accessibilityLabel("Playhead")
            Button { time = min(duration, (floor(time / frameStep + 1e-6) + 1) * frameStep) } label: {
                Image(systemName: "forward.frame.fill")
            }.accessibilityLabel("Next frame")
            Menu {
                Button("Insert marker here") {
                    if !p.markers.contains(time) {
                        p.markers.append(time)
                        p.markers.sort()
                    }
                }
                if let near = p.markers.min(by: { abs(time-$0) < abs(time-$1) }) {
                    Button("Delete nearest · " + stamp(near), role: .destructive) {
                        p.markers.removeAll { $0 == near }
                    }
                }
                if let prev = p.markers.filter({ $0 < time }).max() {
                    Button("Previous marker") { time = prev }
                }
                if let next = p.markers.filter({ $0 > time && $0 <= duration }).min() {
                    Button("Next marker") { time = next }
                }
            } label: {
                Image(systemName: "bookmark.fill").foregroundStyle(.mint)
            }.accessibilityLabel("Markers")
        }
    }
    private func track(_ l: Layer, _ w: CGFloat) -> some View {
        let size = max(3, w * CGFloat(l.length / duration))
        let active = selected == l.id
        return ZStack(alignment: .leading) {
            Color.white.opacity(active ? 0.12 : 0.04)
            RoundedRectangle(cornerRadius: 5)
                .fill(tint(l.kind).opacity(l.hidden ? 0.22 : 0.65))
                .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(active ? Color.white : .clear, lineWidth: 2))
                .overlay(alignment: .topLeading) {
                    Text(name(l)).font(.caption.bold()).lineLimit(1).padding(5)
                }
                .overlay {
                    Canvas { ctx, bounds in
                        if l.kind != "audio" {
                            for k in l.keys {
                                let point = CGPoint(x: 4 + CGFloat(k.t) * max(0,bounds.width - 8), y: bounds.height - 8)
                                ctx.draw(Text("◆").font(.system(size:8)), at: point)
                            }
                        }
                    }
                }
                .frame(width: size).clipped()
                .offset(x: w * CGFloat(l.start / duration))
        }.frame(width: w, height: 36)
            .contentShape(Rectangle())
            .onTapGesture(coordinateSpace: .local) { tap in
                select(l, Double(tap.x / w) * duration)
            }
    }
    private func ruler(_ w: CGFloat) -> some View {
        Canvas { ctx, bounds in
            let n = max(2, Int(w / 68))
            for tick in 0..<n {
                let f = Double(tick) / Double(n)
                let text = Text(String(format:"%.2f", f * duration)).font(.caption2.monospacedDigit())
                ctx.draw(text, at: CGPoint(x:w * CGFloat(f) + 3, y:8), anchor: .leading)
            }
            var marks = Path()
            for m in p.markers where m <= duration {
                let x = w * CGFloat(m / duration)
                marks.addRect(CGRect(x:x, y:20, width:2, height:8))
            }
            ctx.fill(marks, with: .color(.mint))
        }
        .frame(width:w, height:30)
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance:0).onChanged { g in
            time = max(0, min(duration, duration * Double(g.location.x / w)))
        })
    }
    private var tracks: some View {
        let rows = CGFloat(min(p.layers.count, 5) * 39)
        return GeometryReader { geo in
            let w = max(1,geo.size.width) * max(1, min(16, zoom * pinch))
            ScrollView(.horizontal) {
                VStack(spacing:0) {
                    ruler(w)
                    ScrollView(.vertical) {
                        LazyVStack(spacing:3) {
                            ForEach(Array(p.layers.reversed())) { l in track(l, w) }
                        }
                    }.frame(width:w, height:rows)
                }
                .overlay(alignment:.leading) {
                    Rectangle().fill(.white).frame(width:2)
                        .offset(x:min(w-2, w * CGFloat(time/duration)))
                        .allowsHitTesting(false)
                }
            }.simultaneousGesture(MagnificationGesture()
                .updating($pinch) { v, state, _ in state = v }
                .onEnded { zoom = max(1, min(16, zoom * $0)) })
        }.frame(height:rows+36)
    }
    private func inspector(_ i: Int) -> some View {
        let l = p.layers[i]
        let binding = Binding<Layer>(
            get: { p.layers.first(where: { $0.id == l.id }) ?? l },
            set: { v in
                if let j = p.layers.firstIndex(where: { $0.id == l.id }) { p.layers[j] = v }
            })
        return VStack(alignment:.leading, spacing:10) {
            HStack {
                Text(name(l)).font(.subheadline.bold()).lineLimit(1)
                Spacer()
                Button { binding.wrappedValue.locked.toggle() } label: {
                    Image(systemName:l.locked ? "lock.fill" : "lock.open")
                }
                Button { binding.wrappedValue.hidden.toggle() } label: {
                    Image(systemName:l.hidden ? "eye.slash" : "eye")
                }.disabled(l.locked)
                Menu {
                    Button("Raise one level") {
                        if let j = layerIndex, j+1 < p.layers.count { p.layers.swapAt(j,j+1) }
                    }.disabled(i == p.layers.count-1)
                    Button("Lower one level") {
                        if let j = layerIndex, j>0 { p.layers.swapAt(j,j-1) }
                    }.disabled(i == 0)
                    Button("Split at playhead") { split() }
                        .disabled(time-l.start < 0.001 || l.start+l.length-time < 0.001)
                    Button("Duplicate above") {
                        var copy = binding.wrappedValue
                        copy.id = UUID()
                        if let j = layerIndex {
                            p.layers.insert(copy, at:j+1)
                            select(copy,time)
                        }
                    }
                    Button("Delete layer",role:.destructive) {
                        p.layers.removeAll { $0.id == l.id }
                        selected = nil
                    }
                } label: { Image(systemName:"ellipsis.circle") }.disabled(l.locked)
            }.buttonStyle(.bordered)
            LayerControls(l:binding, time:$time, media:media, frameStep:frameStep)
                .disabled(l.locked).id(l.id)
        }.padding(12).background(Color.white.opacity(0.055), in:RoundedRectangle(cornerRadius:14))
    }

    var body: some View {
        VStack(alignment:.leading,spacing:8) {
            HStack {
                Menu {
                    ForEach(Array(p.layers.reversed())) { l in
                        Button(stamp(l.start) + " · " + name(l)) { select(l,l.start) }
                    }
                } label: {
                    Label("Stack",systemImage:"square.stack.3d.up")
                }.disabled(p.layers.isEmpty)
                Spacer()
                Text(stamp(time)).font(.subheadline.monospacedDigit())
                Spacer()
                addMenu
            }
            if !p.layers.isEmpty {
                transport
                tracks
                if let i = layerIndex { inspector(i) }
                else { Text("Tap a row to edit. Drag the ruler to scrub. Pinch to zoom.").font(.caption) }
            } else {
                Text("Import media or add a text layer to begin. New layers start at the playhead.").font(.caption)
            }
        }.onChange(of:p.duration) { _, end in time = min(time,end) }
    }
}

private struct LayerControls: View {
    @Binding var l: Layer
    @Binding var time: Double
    let media: [Media]
    let frameStep: Double
    @State private var selected = 0
    @State private var property = 2
    @State private var copied: Key?
    @State private var showSpeed = false
    private let properties = ["Position X","Position Y","Scale","Rotation","Opacity","Saturation",
                              "Exposure","Contrast","Warmth","Blur","Bloom","Vignette","Shake"]
    private var path: WritableKeyPath<Style,Double> { Style.ranges[property].0 }
    private var index: Int { max(0,min(l.keys.count-1,selected)) }
    private var normalized: Double { max(0,min(1,(time-l.start)/l.length)) }

    private func seek(_ t: Double) {
        time = l.start + min(t*l.length, max(0,l.length-1e-7))
    }
    private func choose(_ j: Int) {
        guard l.keys.indices.contains(j) else { return }
        selected = j
        seek(l.keys[j].t)
    }
    private func insert(paste: Bool) {
        let t = normalized
        var k = Key(t:t, value:l.style(t))
        if paste, let copy = copied { k = copy; k.t = t }
        if let j = l.keys.firstIndex(where:{ abs($0.t-t)*l.length < 1e-5 }) {
            if paste {
                k.t = l.keys[j].t
                l.keys[j] = k
            }
            choose(j)
            return
        }
        let j = l.keys.firstIndex { $0.t > t } ?? l.keys.count
        l.keys.insert(k, at:j)
        choose(j)
    }
    private var key: Binding<Key> {
        Binding(get:{ l.keys.isEmpty ? Key(t:0) : l.keys[index] },
                set:{ value in
                    guard !l.keys.isEmpty else { return }
                    l.keys[index] = value
                    seek(value.t)
                })
    }

    private func numeric(_ title: String, _ field: Binding<Double>, _ range: ClosedRange<Double>,
                         slider: Bool = true) -> some View {
        let safe = Binding<Double>(get:{ field.wrappedValue }, set:{ v in
            if v.isFinite { field.wrappedValue = min(range.upperBound,max(range.lowerBound,v)) }
        })
        return VStack(spacing:0) {
            HStack {
                Text(title)
                Spacer()
                TextField(title, value:safe, format:.number.precision(.fractionLength(0...5)))
                    .keyboardType(.numbersAndPunctuation)
                    .multilineTextAlignment(.trailing)
                    .font(.body.monospacedDigit())
                    .textFieldStyle(.roundedBorder).frame(maxWidth:118)
            }
            if slider && range.lowerBound < range.upperBound {
                Slider(value:safe,in:range).accessibilityLabel(title)
            }
        }
    }
    private func menu(_ label: String, _ selection: Binding<String>, _ options: [String]) -> some View {
        HStack {
            Text(label)
            Spacer()
            Picker(label,selection:selection) {
                ForEach(options,id:\.self) { Text($0).tag($0) }
            }.pickerStyle(.menu)
        }
    }
    private var timing: some View {
        DisclosureGroup("Timing & source") {
            VStack(spacing:10) {
                numeric("Start (s)", $l.start, 0...max(0,7200-l.length),slider:false)
                numeric("Length (s)", $l.length, 0.001...max(0.001,7200-l.start),slider:false)
                HStack {
                    Button("Start here") { l.start = min(time,max(0,7200-l.length)) }
                    Button("End here") { l.length = time - l.start }.disabled(time <= l.start)
                }.buttonStyle(.bordered)
                if l.kind != "text" {
                    Menu("Change source") {
                        ForEach(media.filter { ($0.kind != "photo" && l.kind == "audio") ||
                                                ($0.kind != "audio" && l.kind != "audio") }) { m in
                            Button(m.name) {
                                if l.kind != "audio" { l.kind = m.kind }
                                l.file = m.file
                                l.offset = l.speed < 0 ? min(86400,m.duration) : 0
                            }
                        }
                    }
                }
                if l.kind == "audio" || l.kind == "video" {
                    let limit = media.first(where:{$0.file == l.file})?.duration ?? 86400
                    numeric("Source in (s)",$l.offset,0...min(86400,max(limit,l.offset)))
                }
                if l.kind == "video" {
                    numeric("Speed ×",$l.speed,-6...6)
                    Text("Use zero for freeze. For reverse, choose a later source in and a negative speed. Video is silent. Add its sound as a separate audio layer.").font(.caption)
                }
            }.padding(.vertical,8)
        }
    }
    private var effects: some View {
        DisclosureGroup("Transitions & effects") {
            menu("Transition",$l.transition,Render.transitions)
            if l.transition != "Cut" { numeric("Edge time (s)",$l.fade,0...2) }
            menu("Overlay",$l.overlay,Render.overlays)
            menu("Mask",$l.mask,Render.masks.filter { l.kind != "text" || $0 != "Person" })
            Text("For dissolve, overlap this layer with one below. Flash and glitch effects can flicker. Choose Cut and None to reduce flashing.").font(.caption)
        }
    }

    private func measure(_ t:Double) -> Double {
        if !showSpeed { return l.style(t)[keyPath:path] }
        let a = max(0,t-0.005), b = min(1,t+0.005)
        let delta = l.style(b)[keyPath:path] - l.style(a)[keyPath:path]
        return delta / max(1e-8,(b-a)*l.length)
    }
    private var plot: some View {
        let points = (0...100).map { measure(Double($0)/100) }
        let dots = l.keys.map { measure($0.t) }
        let low = (points+dots).min() ?? 0
        let high = (points+dots).max() ?? 1
        return VStack(spacing:4) {
            HStack {
                Text(String(format:"%.3g  →  %.3g",low,high)).font(.caption.monospacedDigit())
                Spacer()
                Picker("Graph",selection:$showSpeed) {
                    Text("Value").tag(false)
                    Text("Rate / s").tag(true)
                }.pickerStyle(.segmented).frame(maxWidth:160)
            }
            GeometryReader { geo in
                Canvas { ctx, size in
                    func point(_ t: Double,_ y: Double) -> CGPoint {
                        let fraction = high == low ? 0.5 : (high-y)/(high-low)
                        return CGPoint(x:10+CGFloat(t)*(size.width-20), y:12+CGFloat(fraction)*(size.height-24))
                    }
                    var trace = Path()
                    trace.move(to:point(0,points[0]))
                    for j in 1...100 { trace.addLine(to:point(Double(j)/100,points[j])) }
                    ctx.stroke(trace,with:.color(.cyan),lineWidth:2)
                    let x = point(normalized,low).x
                    ctx.fill(Path(CGRect(x:x,y:0,width:1,height:size.height)),with:.color(.white.opacity(0.5)))
                    for (j,k) in l.keys.enumerated() where j < dots.count {
                        let c = point(k.t,dots[j])
                        let shape = Path(ellipseIn:CGRect(x:c.x-5,y:c.y-5,width:10,height:10))
                        ctx.fill(shape,with:.color(index == j ? .white : .purple))
                    }
                }
                .background(Color.black.opacity(0.45),in:RoundedRectangle(cornerRadius:8))
                .contentShape(Rectangle())
                .onTapGesture(coordinateSpace:.local) { tap in
                    let t = Double((tap.x-10)/max(1,geo.size.width-20))
                    if let j = l.keys.indices.min(by:{ abs(l.keys[$0].t-t) < abs(l.keys[$1].t-t) }) {
                        choose(j)
                    }
                }
            }.frame(height:100)
        }
    }
    private var keyControls: some View {
        HStack {
            Button { choose(index-1) } label: { Image(systemName:"chevron.left") }.disabled(index == 0)
            Text("\(index+1)/\(l.keys.count)").font(.caption.monospacedDigit())
            Button { choose(index+1) } label: { Image(systemName:"chevron.right") }.disabled(index+1 == l.keys.count)
            Spacer()
            Button { insert(paste:false) } label: { Image(systemName:"plus") }
                .accessibilityLabel("Add key at playhead")
            Menu {
                Button("Copy key") { copied = key.wrappedValue }
                Button("Paste at playhead") { insert(paste:true) }.disabled(copied == nil)
                Button("Apply this value to all keys") {
                    let v = key.wrappedValue.value[keyPath:path]
                    for i in l.keys.indices { l.keys[i].value[keyPath:path] = v }
                }
                Button("Delete key", role:.destructive) {
                    if l.keys.count > 1 {
                        l.keys.remove(at:index)
                        choose(index)
                    }
                }.disabled(l.keys.count < 2)
            } label: { Image(systemName:"ellipsis") }
        }.buttonStyle(.bordered)
    }
    private var parameters: some View {
        let path = self.path
        let prop = Binding<Double>(get:{key.wrappedValue.value[keyPath:path]},
                                   set:{key.wrappedValue.value[keyPath:path] = $0})
        let at = Binding<Double>(get:{key.wrappedValue.t*l.length},set:{ v in
            let t = v/l.length
            if index > 0 && t <= l.keys[index-1].t { return }
            if index+1 < l.keys.count && t >= l.keys[index+1].t { return }
            key.wrappedValue.t = min(1,max(0,t))
        })
        return VStack {
            numeric("Key in layer (s)",at,0...l.length,slider:false)
            numeric(properties[property],prop,Style.ranges[property].1)
            if index+1 < l.keys.count {
                menu("Outgoing ease", key.curve, ["Linear","Smooth","Hold","In","Out","Custom"])
                if key.wrappedValue.curve == "Custom" {
                    numeric("Control 1 Y",key.a,0...1)
                    numeric("Control 2 Y",key.b,0...1)
                }
            }
        }
    }
    private var animationPanel: some View {
        DisclosureGroup("Motion & color graph") {
            VStack(spacing:10) {
                Picker("Property",selection:$property) {
                    ForEach(properties.indices,id:\.self) { Text(properties[$0]).tag($0) }
                }.pickerStyle(.menu)
                plot
                keyControls
                parameters
                Text("Tap a point to select a key. The plus adds one at the playhead. Keep times between neighboring keys. Each key stores all properties. The rate graph is approximate.").font(.caption)
            }
        }
    }
    var body: some View {
        VStack(spacing:12) {
            if l.kind == "text" {
                TextField("Title",text:$l.title,axis:.vertical)
                    .lineLimit(1...5).textFieldStyle(.roundedBorder)
            }
            timing
            if l.kind == "audio" {
                numeric("Volume",$l.volume,0...1)
                numeric("Fade (s)",$l.fade,0...2)
            } else {
                effects
                if !l.keys.isEmpty { animationPanel }
            }
        }.font(.subheadline)
    }
}


extension Layer {
    // Splitting preserves the sampled boundary value. Nonlinear easing on
    // either side of a new key is approximate and edge effects restart.
    func divided(at time: Double) -> (Layer,Layer)? {
        let head = time-start
        guard !locked, head >= 0.001, length-head >= 0.001 else { return nil }
        let cut = head/length
        var first = self, second = self
        first.length = head
        second.id = UUID()
        second.start = time
        second.length = length-head
        if kind == "video" || kind == "audio" {
            second.offset = min(86400,max(0,offset + head * (kind == "video" ? speed : 1)))
        }
        var boundary = keys.last(where: { $0.t <= cut }) ?? Key(t:cut)
        boundary.value = style(cut)
        first.keys = keys.filter{$0.t < cut-1e-10}.map { original in
            var key = original
            key.t = original.t/cut
            return key
        }
        second.keys = keys.filter{$0.t > cut+1e-10}.map { original in
            var key = original
            key.t = (original.t-cut)/(1-cut)
            return key
        }
        boundary.t = 1
        first.keys.append(boundary)
        boundary.t = 0
        second.keys.insert(boundary,at:0)
        return (first,second)
    }
}
