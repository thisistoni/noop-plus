import ImageIO
import PhotosUI
import StrandAnalytics
import SwiftUI
import UniformTypeIdentifiers
import WhoopStore

/// A picture to share: one workout, half a year of them, a night, or a day's three rings. 1080 × 1920 pixels, for a story.
enum Poster: Identifiable {
    /// The rings carry only the scores the day has, so a missing one is never drawn as empty.
    case workout(Workout, WorkoutDetail), squares([Workout]), night(Day), rings(Day, [Num: Int])
    var id: String { switch self { case .workout(let w, _): w.id; case .squares: "squares"; case .night(let d): "night \(d.key)"; case .rings(let d, _): "rings \(d.key)" } }

    /// On black, or in white or dark text over a photo: see-through to lay on one elsewhere, or on the photo chosen here.
    /// White can't be read on a bright photo, and a shadow big enough to help shows as a grey cloud.
    enum Ink: String, CaseIterable {
        case black, light, dark
        var clear: Bool { self != .black }
        var label: String { switch self { case .black: "Black"; case .light: "White text"; case .dark: "Dark text" } }
        func file(_ photo: Bool) -> String { switch self { case .black: ""; case .light: photo ? " on your photo" : " see-through"; case .dark: photo ? " on your photo dark" : " see-through dark" } }
        private static let night = Color(hex: 0x0C0E12)
        var main: Color { self == .dark ? Self.night : .white }
        var soft: Color { switch self { case .black: C.sub; case .light: .white.opacity(0.92); case .dark: Self.night.opacity(0.7) } }
        /// On a photo chosen here the dark text's quiet lines are darker: under them is the photo itself, not a page.
        func soft(_ photo: Bool) -> Color { photo && self == .dark ? Self.night.opacity(0.82) : soft }
        /// The heart rate line's colours. Its two quiet zones are grey and white, which a bright photo swallows: in dark text they are dark.
        var zones: [Color] { self == .dark ? [Self.night.opacity(0.55), Self.night] + C.zones[2...] : C.zones }
        /// The squares: see-through ones let the photo through, less the more was done.
        var tone: [Color] {
            switch self {
            case .black: Squares.fills
            case .light: [0.16, 0.4, 0.6, 0.8, 1].map { Color.white.opacity($0) }
            case .dark: [0.1, 0.32, 0.52, 0.74, 0.94].map { Self.night.opacity($0) }
            }
        }
    }

    /// A day's rings, with the scores it has. None at all: nil, and nothing to share.
    @MainActor static func day(_ d: Day, _ store: DayStore) -> Poster? {
        var v: [Num: Int] = [:]
        v[.recovery] = d.recovery; v[.sleep] = d.sleepScore.map { Int($0.rounded()) }; v[.strain] = store.strain(d).map { Int($0.rounded()) }
        return v.isEmpty ? nil : .rings(d, v)
    }

    /// Drawn at a phone's size and three times as sharp.
    static let size = CGSize(width: 360, height: 640), scale: CGFloat = 3

    /// The numbers a picture can show: a workout's, a night's, and the rings (strain is the workout's and the ring's).
    /// All but a workout's time can be left off, as long as one stays.
    enum Num: String, CaseIterable { case time, strain, distance, pace, average, highest, score, deep, fell, woke, recovery, sleep }
    typealias Cell = (key: Num, value: String, unit: String, name: String)

    /// What the person changed: their photo behind the white or dark text, and the numbers they left off.
    struct Look: Equatable {
        var photo: Photo?, off: Set<Num> = []
    }

    /// Someone's photo, made just big enough to fill the picture, with the veils and the text colour that suit it.
    struct Photo: Equatable {
        let image: UIImage, light: Bool, veil: (light: Double, dark: Double), contrasts: (white: Double, dark: Double), busy: Double
        /// Sideways, from the left edge (-1) through the middle (0) to the right edge (1) of what is cropped off.
        var shift: CGFloat = 0
        private let id = UUID()
        static func == (a: Photo, b: Photo) -> Bool { a.id == b.id && a.shift == b.shift }

        /// How much wider than the picture it is once it fills it, in the picture's points.
        var slack: CGFloat { max(0, Poster.size.height * image.size.width / max(1, image.size.height) - Poster.size.width) }

        init?(_ data: Data) {
            guard let src = CGImageSourceCreateWithData(data as CFData, nil), let p = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
                  var w = p[kCGImagePropertyPixelWidth] as? CGFloat, var h = p[kCGImagePropertyPixelHeight] as? CGFloat, w > 0, h > 0 else { return nil }
            if let o = p[kCGImagePropertyOrientation] as? Int, o >= 5 { swap(&w, &h) }
            // Never more pixels than the picture needs: a phone's photo is ten times that.
            let s = min(1, max(Poster.size.width * Poster.scale / w, Poster.size.height * Poster.scale / h))
            let o: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: Int((max(w, h) * s).rounded(.up))]
            guard let c = CGImageSourceCreateThumbnailAtIndex(src, 0, o as CFDictionary) else { return nil }
            let (l, across) = Self.brightness(c), busy = PosterInk.busy(l, across: across)
            let few = stride(from: 0, to: l.count, by: 7).map { l[$0] }      // plenty to tell how bright it is
            image = UIImage(cgImage: c); light = PosterInk.light(few, busy: busy); veil = (PosterInk.veil(light: few, busy: busy), PosterInk.veil(dark: few, busy: busy))
            contrasts = PosterInk.contrasts(few, busy: busy); self.busy = busy
        }

        /// The photo's light, linear, a sample for each point of the picture (fine enough to see lights at night, which are as fine
        /// as the letters), in rows: the band from the top of the text to the bottom of the mark, across the photo's whole width so
        /// moving it sideways changes nothing.
        private static func brightness(_ c: CGImage) -> ([Double], across: Int) {
            let a = CGFloat(c.width) / CGFloat(max(1, c.height))
            let w = min(2000, Int(max(Poster.size.width, Poster.size.height * a).rounded())), h = max(1, Int((CGFloat(w) / a).rounded()))
            guard let g = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w, space: CGColorSpace(name: CGColorSpace.linearGray)!, bitmapInfo: CGImageAlphaInfo.none.rawValue),
                  let d = { g.interpolationQuality = .medium; g.draw(c, in: CGRect(x: 0, y: 0, width: w, height: h)); return g.data }() else { return ([], w) }
            let shown = min(1, CGFloat(c.width) * 16 / 9 / CGFloat(c.height)), top = (1 - shown) / 2      // a tall photo shows its middle
            let rows = Int((CGFloat(h) * (top + shown * 0.12)).rounded())..<Int((CGFloat(h) * (top + shown * 0.94)).rounded())
            let px = d.assumingMemoryBound(to: UInt8.self)
            return (rows.flatMap { r in (0..<w).map { Double(px[r * w + $0]) / 255 } }, w)      // the first row in memory is the top
        }

        @ViewBuilder func view(_ ink: Ink) -> some View {
            let W = Poster.size.width, H = Poster.size.height, a = image.size.width / max(1, image.size.height)
            let fw = max(W, H * a), fh = max(H, W / a)
            Image(uiImage: image).resizable().interpolation(.high).frame(width: fw, height: fh).offset(x: shift * (fw - W) / 2)
                .frame(width: W, height: H).clipped()
                .overlay(ink == .dark ? Color.white.opacity(veil.dark) : Color.black.opacity(veil.light))
        }
    }

    var name: String {
        switch self {
        case .workout(let w, _): "\(w.name) \(Fmt.string(w.start, "yyyy-MM-dd"))"
        case .squares: "26 weeks of training"
        case .night(let d): "Night \(Fmt.string(d.date, "yyyy-MM-dd"))"
        case .rings(let d, _): "Day \(Fmt.string(d.date, "yyyy-MM-dd"))"
        }
    }

    /// What's on it, for VoiceOver.
    var say: String { say([]) }
    func say(_ off: Set<Num>) -> String {
        switch self {
        case .workout(let w, let x): return ([w.name, Fmt.string(w.start, "EEEE d MMMM")] + (x.line.count > 2 ? ["the heart rate as a line"] : []) + WorkoutArt.numbers(w, off: off).map { "\($0.name) \($0.value) \($0.unit)" }).joined(separator: ", ")
        case .squares(let all):
            let d = WorkoutSquares.days(all, last: Repository.localDayKey(Date()))
            return "26 weeks of training, a square a day. \(d.sum), \(Fmt.span(d.days.values.joined().reduce(0) { $0 + $1.minutes })) in all"
        case .night(let d):
            return (["Night to \(Fmt.string(d.date, "EEEE d MMMM"))", "\(Fmt.span(NightArt.asleep(d))) asleep", "the night as columns, the deeper the sleep the longer"]
                    + NightArt.numbers(d, off: off).map { "\($0.name) \($0.value) \($0.unit)" }).joined(separator: ", ")
        case .rings(let d, let v):
            return ([Fmt.string(d.date, "EEEE d MMMM")] + RingsArt.items(d, v, off: off).map { "\($0.name) \($0.value), \($0.note)" }).joined(separator: ", ")
        }
    }

    /// `tap` makes the numbers or rings answer a tap, in the preview only.
    @MainActor @ViewBuilder func art(_ ink: Ink, _ look: Look = .init(), tap: ((Num) -> Void)? = nil) -> some View {
        Group {
            switch self {
            case .workout(let w, let x): WorkoutArt(w: w, x: x, ink: ink, soft: ink.soft(look.photo != nil), off: look.off, tap: tap)
            case .squares(let all): SquaresArt(all: all, ink: ink, soft: ink.soft(look.photo != nil))
            case .night(let d): if let n = d.night { NightArt(d: d, n: n, ink: ink, soft: ink.soft(look.photo != nil), off: look.off, tap: tap) }
            case .rings(let d, let v): RingsArt(d: d, v: v, ink: ink, soft: ink.soft(look.photo != nil), off: look.off, tap: tap)
            }
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .background { if let p = look.photo, ink.clear { p.view(ink) } else if !ink.clear { Color.black } }
        .foregroundStyle(ink.main).environment(\.colorScheme, .dark).environment(\.displayScale, Self.scale).dynamicTypeSize(.large)
    }

    /// Exactly 1080 × 1920 sRGB pixels: see-through ones with real transparency, those on a photo opaque.
    @MainActor func image(_ ink: Ink, _ look: Look = .init()) -> CGImage? {
        let w = Int(Self.size.width * Self.scale), h = Int(Self.size.height * Self.scale), clear = ink.clear && look.photo == nil
        guard let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: (clear ? CGImageAlphaInfo.premultipliedLast : .noneSkipLast).rawValue) else { return nil }
        let r = ImageRenderer(content: art(ink, look))
        r.render(rasterizationScale: Self.scale) { _, draw in c.scaleBy(x: Self.scale, y: Self.scale); draw(c) }
        return c.makeImage()
    }

    @MainActor func png(_ ink: Ink, _ look: Look = .init(), to dir: URL = .temporaryDirectory) -> URL? {
        guard let i = image(ink, look) else { return nil }
        let to = dir.appending(path: "Noop+ \(name)\(ink.file(ink.clear && look.photo != nil)).png")
        guard let d = CGImageDestinationCreateWithURL(to as CFURL, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(d, i, nil)
        return CGImageDestinationFinalize(d) ? to : nil
    }
}

/// The launch switches that show the sheet without a tap. None of them outside a test build.
private enum Try {
    #if DEBUG
    static var ink: Poster.Ink? { Debug.posterInk }
    static var off: Set<Poster.Num> { Debug.posterOff }
    static var photo: Poster.Photo? { Debug.posterPhoto }
    static var taps: Bool { Debug.posterTaps }
    #else
    static let ink: Poster.Ink? = nil, off: Set<Poster.Num> = [], photo: Poster.Photo? = nil, taps = false
    #endif
}

/// Made the moment it's shared.
struct PosterFile: Transferable {
    let make: @MainActor @Sendable () -> URL?
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .png) { f in guard let u = await f.make() else { throw CocoaError(.fileWriteUnknown) }; return SentTransferredFile(u) }
    }
}

/// The share icon at the right of a header or a title.
struct ShareIcon: View {
    let tap: () -> Void
    var body: some View {
        Button { Haptic.tick(); tap() } label: { Image(systemName: "square.and.arrow.up").font(.system(size: 18, weight: .medium)).frame(width: 44, height: 44, alignment: .trailing) }
            .buttonStyle(Press()).accessibilityLabel("Share as a picture")
    }
}

/// The same at the end of a page: the words, and the icon where the arrows stand.
struct ShareRow: View {
    let title: String, tap: () -> Void
    init(_ title: String, tap: @escaping () -> Void) { self.title = title; self.tap = tap }
    var body: some View {
        Row(title: title, action: tap) { Image(systemName: "square.and.arrow.up").font(.system(size: 18, weight: .medium)).accessibilityHidden(true) }
    }
}

extension View {
    func posterSheet(_ p: Binding<Poster?>) -> some View { sheet(item: p) { p in Sheet { PosterSheet(p: p) } } }
}

/// The picture as it will be shared, on black or in white or dark text over a photo, and the button that shares it. The photo
/// is the person's own when they add one, else the picture is see-through to lay on one elsewhere.
private struct PosterSheet: View {
    let p: Poster
    @State private var ink = Try.ink ?? .black
    @State private var look = Poster.Look(off: Try.off)
    @State private var picked: PhotosPickerItem?
    @State private var shared: UIImage?
    @State private var drag: (sideways: Bool, from: CGFloat)?
    /// Stand in for someone's photo behind the see-through ones.
    private static let night = LinearGradient(colors: [Color(hex: 0x4A5568), Color(hex: 0x2B2F3A), Color(hex: 0x3A2F2A)], startPoint: .topLeading, endPoint: .bottomTrailing)
    private static let day = LinearGradient(colors: [Color(hex: 0xE9E4DA), Color(hex: 0xC9D6E6), Color(hex: 0xD8CFC2)], startPoint: .topLeading, endPoint: .bottomTrailing)
    private static let big: CGFloat = 340
    private var numbers: [Poster.Cell] {
        switch p {
        case .workout(let w, _): WorkoutArt.numbers(w)
        case .night(let d): NightArt.numbers(d)
        case .rings(let d, let v): RingsArt.items(d, v).map { ($0.key, $0.value, "", $0.name) }
        case .squares: []
        }
    }
    /// A ring is left off by a tap on it, a number by a tap on the number.
    private var thing: String { if case .rings = p { "ring" } else { "number" } }
    /// Whether this can be left off: not a workout's time, and never the last one there is.
    private func can(_ n: Poster.Num) -> Bool { n != .time && numbers.filter { !look.off.contains($0.key) }.count > 1 }
    private struct Shown: Equatable { let ink: Poster.Ink, look: Poster.Look }

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text("Share a picture").font(.g(20, .medium)).tracking(-0.2).accessibilityAddTraits(.isHeader)
            Spacer()
            Group {
                if look.photo == nil { PhotosPicker(selection: $picked, matching: .images) { Text("Add your photo") } }
                else { Button { Haptic.tick(); withAnimation(.snappy) { look.photo = nil } } label: { Text("Remove the photo") } }
            }
            .font(.g(15, .medium)).foregroundStyle(C.sub).buttonStyle(Press())
        }
        shot(ink, height: Self.big, live: true).frame(maxWidth: .infinity).padding(.top, 18)
            .simultaneousGesture(DragGesture(minimumDistance: 10).onChanged(slide).onEnded { _ in drag = nil })
            .accessibilityElement().accessibilityLabel("The picture, \(about): \(p.say(look.off))").accessibilityAddTraits(.isImage)
            .accessibilityActions { ForEach(numbers.filter { can($0.key) && !look.off.contains($0.key) }, id: \.key) { n in Button("Leave off \(n.name.lowercased())") { leave(n.key) } } }
        if !numbers.isEmpty { offLine }
        HStack(alignment: .top, spacing: 18) { ForEach(Poster.Ink.allCases, id: \.self) { choice($0) } }.frame(maxWidth: .infinity).padding(.top, 18)
        Text(line).font(.g(15)).foregroundStyle(C.grey).lineLimit(1).minimumScaleFactor(0.8).frame(maxWidth: .infinity).padding(.top, 12)
        ShareLink(item: PosterFile { [p, ink, look] in p.png(ink, look) }, preview: SharePreview(p.name, image: Image(uiImage: shared ?? UIImage()))) { Label("Share", systemImage: "square.and.arrow.up") }
            .buttonStyle(Big()).padding(.top, 20)
            .task(id: Shown(ink: ink, look: look)) {
                try? await Task.sleep(for: .milliseconds(300)); guard !Task.isCancelled else { return }
                shared = p.image(ink, look).map { UIImage(cgImage: $0) }
            }
            .onChange(of: picked) { _, i in
                guard let i else { return }
                Task {
                    if let d = try? await i.loadTransferable(type: Data.self), let ph = await Task.detached(operation: { Poster.Photo(d) }).value { use(ph) }
                    picked = nil
                }
            }
            .task { if let ph = Try.photo { use(ph) } }
    }

    private var about: String { ink == .black ? "on black" : "in \(ink == .light ? "white" : "dark") text, \(look.photo == nil ? "see-through" : "on your photo")" }
    private var line: String {
        guard ink.clear else { return look.photo == nil ? " " : "On black, without your photo." }
        guard let ph = look.photo else { return "See-through, to lay on a photo in another app." }
        return ph.slack > 1 ? "On your photo. Drag it sideways to move it." : "On your photo."
    }

    /// Says how to leave numbers off, then what is off, and puts it all back on a tap.
    private var offLine: some View {
        let off = numbers.filter { look.off.contains($0.key) }
        return Group {
            if off.isEmpty { Text("Tap a \(thing) to leave it off.") }
            else {
                Button { Haptic.tick(); withAnimation(.snappy) { look.off = [] } } label: {
                    Text(off.count == 1 ? "\(off[0].name) left off. " : "\(off.count) \(thing)s left off. ") + Text(off.count == 1 ? "Put it back" : "Put them back").foregroundColor(.white)
                }
                .buttonStyle(Press())
            }
        }
        .font(.g(15)).foregroundStyle(C.grey).lineLimit(1).minimumScaleFactor(0.8).frame(maxWidth: .infinity).padding(.top, 12)
    }

    private func use(_ ph: Poster.Photo) {
        withAnimation(.snappy) { look.photo = ph; if Try.ink == nil { ink = ph.light ? .light : .dark } }
    }
    private func leave(_ n: Poster.Num) {
        guard can(n) else { return }
        Haptic.tick(); withAnimation(.snappy) { _ = look.off.insert(n) }
    }
    /// A sideways drag moves the photo within what's cropped off; an up and down one is left to the sheet.
    private func slide(_ g: DragGesture.Value) {
        guard var ph = look.photo, ink.clear, ph.slack > 0 else { return }
        if drag == nil { drag = (abs(g.translation.width) > abs(g.translation.height), ph.shift) }
        guard let d = drag, d.sideways else { return }
        ph.shift = min(1, max(-1, d.from + g.translation.width * Poster.size.height / Self.big / (ph.slack / 2))); look.photo = ph
    }

    /// The picture itself, made small: the big one's numbers answer a tap.
    private func shot(_ c: Poster.Ink, height: CGFloat, live: Bool = false) -> some View {
        let r = RoundedRectangle(cornerRadius: height / 24), k = height / Poster.size.height
        return ZStack(alignment: .topLeading) {
            if c.clear && look.photo == nil { c == .light ? Self.night : Self.day }
            p.art(c, look, tap: live && !numbers.isEmpty ? leave : nil)
                .scaleEffect(k, anchor: .topLeading).frame(width: Poster.size.width * k, height: height, alignment: .topLeading)
        }
        .frame(width: height * 9 / 16, height: height).clipShape(r).overlay(r.strokeBorder(C.sheetLine, lineWidth: 1))
    }
    private func choice(_ c: Poster.Ink) -> some View {
        Button { Haptic.tick(); ink = c } label: {
            VStack(spacing: 8) {
                shot(c, height: 96).padding(3).overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(ink == c ? .white : .clear, lineWidth: 2)).allowsHitTesting(false)
                Text(c.label).font(.g(15, ink == c ? .medium : .regular)).foregroundStyle(ink == c ? .white : C.grey).lineLimit(1).fixedSize()
            }
            .frame(width: 96)
        }
        .buttonStyle(Press()).accessibilityLabel(c == .black ? "On black" : "\(c.label), \(look.photo == nil ? "see-through" : "on your photo")").accessibilityAddTraits(ink == c ? .isSelected : [])
    }
}

/// White over someone's dark photo: one thin, tight shadow that gives letters and line an edge. Never more: a bigger one shows as a grey cloud.
private extension View {
    @ViewBuilder func lift(_ ink: Poster.Ink) -> some View {
        if ink == .light { shadow(color: .black.opacity(0.32), radius: 1.2, y: 0.5) } else { self }
    }
}

/// The small mark and the name at the bottom of each picture.
private struct Signed: View {
    let ink: Poster.Ink
    var body: some View {
        // In colour its light dots would be lost on a bright photo, so there it's in the ink of the text.
        HStack(spacing: 8) { MarkView(plain: ink == .dark).colorMultiply(ink == .dark ? ink.main : .white).frame(width: 20, height: 20); Text("Noop+").font(.fixed(15, .medium)) }
    }
}

/// In the preview a number or a ring leaves the picture on a tap: the whole cell and half the gap above and below it.
/// `--poster-taps` outlines where.
private struct Leave: ViewModifier {
    let on: (() -> Void)?, pad: CGFloat
    func body(content: Content) -> some View {
        if let on {
            content.padding(.vertical, pad).contentShape(Rectangle()).onTapGesture(perform: on)
                .overlay { if Try.taps { Rectangle().strokeBorder(Color.red, lineWidth: 2) } }
                .padding(.vertical, -pad).accessibilityHidden(true)
        } else { content }
    }
}

/// Named numbers, two to a row. `tap` gives what a tap on each does, nil where it does nothing.
private struct Numbers: View {
    let n: [Poster.Cell], soft: Color, many: Bool
    let tap: ((Poster.Num) -> (() -> Void)?)?
    var body: some View {
        Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: many ? 16 : 22) {
            ForEach(Array(stride(from: 0, to: n.count, by: 2)), id: \.self) { i in
                GridRow {
                    ForEach(n[i..<min(i + 2, n.count)], id: \.key) { v in
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(alignment: .firstTextBaseline, spacing: 5) {
                                Text(tight: v.value, -1).font(.fixed(many ? 36 : 40, .regular)).monospacedDigit()
                                if !v.unit.isEmpty { Text(v.unit).font(.fixed(many ? 18 : 19, .regular)).foregroundStyle(soft) }
                            }
                            Text(v.name).font(.fixed(15, .regular)).foregroundStyle(soft)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .modifier(Leave(on: tap.flatMap { $0(v.key) }, pad: many ? 8 : 11))
                    }
                }
            }
        }
    }
}

private struct WorkoutArt: View {
    let w: Workout, x: WorkoutDetail, ink: Poster.Ink, soft: Color
    var off: Set<Poster.Num> = [], tap: ((Poster.Num) -> Void)?

    /// Time, strain, distance and pace (speed when not on foot, as on the workout's page), average and highest heart rate,
    /// leaving out what the workout doesn't have and what was left off.
    static func numbers(_ w: Workout, off: Set<Poster.Num> = []) -> [(key: Poster.Num, value: String, unit: String, name: String)] {
        let r = w.row, m = w.minutes, mi = UnitText.imperial
        var n: [(key: Poster.Num, value: String, unit: String, name: String)] = [m < 60 ? (.time, "\(Int(m.rounded()))", "min", "Time") : (.time, Fmt.hm(m), "h", "Time")]
        if let s = r.strain { n.append((.strain, "\(Int(s.rounded()))", "", "Strain")) }
        if let d = r.distanceM, d >= 50, m > 0 {
            n.append((.distance, UnitText.far(d), mi ? "mi" : "km", "Distance"))
            if !WorkoutCatalog.isOnFoot(r.sport) { n.append((.pace, UnitText.speed(d / (m * 60)), mi ? "mph" : "km/h", "Speed")) }
            else if case let p = UnitText.pace(m * 60 / (d / 1000)), p != "–" { n.append((.pace, p, mi ? "/mi" : "/km", "Pace")) }
        }
        if let a = r.avgHr { n.append((.average, "\(a)", "bpm", "Average heart rate")) }
        if let h = r.maxHr { n.append((.highest, "\(h)", "bpm", "Highest heart rate")) }
        return n.filter { $0.key == .time || !off.contains($0.key) }
    }

    var body: some View {
        let n = Self.numbers(w, off: off)
        // Six numbers take a third row: smaller, closer, and a lower line, so a long name still fits. Four or fewer as always.
        let many = n.count > 4
        VStack(alignment: .leading, spacing: 0) {
            Text(Fmt.string(w.start, "EEEE d MMMM")).font(.fixed(17, .regular)).foregroundStyle(soft)
            // A name that needs two lines is set smaller beside six numbers, so the line under it keeps some height.
            ViewThatFits(in: .horizontal) {
                Text(w.name).font(.fixed(52, .medium)).tracking(-1.6).lineLimit(1)
                Text(w.name).font(.fixed(many ? 42 : 52, .medium)).tracking(many ? -1.2 : -1.6).lineLimit(2).minimumScaleFactor(0.5).lineSpacing(many ? -4 : -6).fixedSize(horizontal: false, vertical: true)
            }
            .padding(.top, 6)
            Spacer(minLength: many ? 12 : 20)
            if x.line.count > 2 { line.frame(minHeight: many ? 64 : 110, maxHeight: many ? 150 : 180); Spacer(minLength: many ? 12 : 20) }
            Numbers(n: n, soft: soft, many: many, tap: tap.map { t in { k in k == .time ? nil : { t(k) } } })
            Spacer(minLength: many ? 24 : 32)
            Signed(ink: ink)
        }
        .frame(maxHeight: .infinity, alignment: .top).lift(ink)
        .padding(.horizontal, 28).padding(.top, 80).padding(.bottom, 44)
    }

    /// The heart rate in the colour of its zone, the same as on the workout's page, with a soft light under it.
    private var line: some View {
        let h = HeartLine(x), from = w.row.startTs, to = max(from + 1, w.row.endTs), pad: CGFloat = 24
        let clear = ink.clear
        return Canvas { c, full in
            let s = CGSize(width: full.width - 2 * pad, height: full.height - 2 * pad)
            c.translateBy(x: pad, y: pad)
            let p = x.line.map { CGPoint(x: CGFloat($0.ts - from) / CGFloat(to - from) * s.width, y: h.y($0.bpm, s.height)) }
            let l = h.path(p), color = h.gradient(s.height, zones: ink.zones)
            var f = l; f.addLine(to: CGPoint(x: p[p.count - 1].x, y: s.height)); f.addLine(to: CGPoint(x: p[0].x, y: s.height)); f.closeSubpath()
            // Over a photo no light under or around the line, which would only look like a smudge there: just the same thin edge the white text has.
            if ink == .light { c.drawLayer { k in k.opacity = 0.32; k.addFilter(.blur(radius: 1.2)); k.translateBy(x: 0, y: 0.5); k.stroke(l, with: .color(.black), style: .init(lineWidth: 4, lineCap: .round, lineJoin: .round)) } } else if !clear {
                c.drawLayer { k in
                    k.opacity = 0.22; k.fill(f, with: color)
                    k.blendMode = .destinationIn
                    k.fill(Path(CGRect(x: -pad, y: -pad, width: full.width, height: full.height)), with: .linearGradient(Gradient(colors: [.white, .white.opacity(0)]), startPoint: .zero, endPoint: CGPoint(x: 0, y: s.height)))
                }
            }
            if !clear { c.drawLayer { k in k.opacity = 0.55; k.addFilter(.blur(radius: 7)); k.stroke(l, with: color, style: .init(lineWidth: 7, lineCap: .round, lineJoin: .round)) } }
            c.stroke(l, with: color, style: .init(lineWidth: 3.5, lineCap: .round, lineJoin: .round))
        }
        .padding(-pad)
    }
}

private struct SquaresArt: View {
    let all: [Workout], ink: Poster.Ink, soft: Color
    var body: some View {
        let last = Repository.localDayKey(Date()), d = WorkoutSquares.days(all, last: last)
        VStack(alignment: .leading, spacing: 0) {
            Text("26 weeks\nof training").font(.fixed(50, .medium)).tracking(-1.4).lineSpacing(-4).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 24)
            Squares(levels: WorkoutSquares.levels(d.days), weeks: WorkoutSquares.weeks, last: last, appear: false, ink: soft, tone: ink.tone)
            WorkoutSquares.legend(soft, ink.tone).dynamicTypeSize(.small).padding(.top, 16)
            Spacer(minLength: 24)
            Text(d.sum).font(.fixed(26, .medium)).tracking(-0.4).fixedSize(horizontal: false, vertical: true)
            Text("\(Fmt.span(d.days.values.joined().reduce(0) { $0 + $1.minutes })) of training in all").font(.fixed(17, .regular)).foregroundStyle(soft).padding(.top, 6)
            Spacer(minLength: 40)
            Signed(ink: ink)
        }
        .frame(maxHeight: .infinity, alignment: .top).lift(ink)
        .padding(.horizontal, 28).padding(.top, 80).padding(.bottom, 44)
    }
}

/// A night: how long, its stages as the Sleep page draws them, the moon as it stood, and when it began and ended.
private struct NightArt: View {
    let d: Day, n: Night, ink: Poster.Ink, soft: Color
    var off: Set<Poster.Num> = [], tap: ((Poster.Num) -> Void)?

    /// The minutes asleep the Sleep page shows.
    static func asleep(_ d: Day) -> Double { d.sleepMin ?? d.night?.asleepMin ?? 0 }
    /// Sleep score and deep sleep, then when it began and ended. Deep, as it's what the long columns are; REM too would
    /// make five and an uneven grid.
    static func numbers(_ d: Day, off: Set<Poster.Num> = []) -> [Poster.Cell] {
        guard let n = d.night else { return [] }
        var c: [Poster.Cell] = []
        if let s = d.sleepScore { c.append((.score, "\(Int(s.rounded()))", "", "Sleep score")) }
        let deep = d.metric?.deepMin ?? Double(n.stages.filter { $0.stage == "deep" }.reduce(0) { $0 + $1.end - $1.start }) / 60
        if deep >= 1 { c.append(deep < 59.5 ? (.deep, "\(Int(deep.rounded()))", "min", "Deep sleep") : (.deep, Fmt.hm(deep), "h", "Deep sleep")) }
        c += [(.fell, Fmt.clock(n.start), "", "Fell asleep"), (.woke, Fmt.clock(n.end), "", "Woke up")]
        return c.filter { !off.contains($0.key) }
    }

    var body: some View {
        let num = Self.numbers(d, off: off), m = Self.asleep(d)
        VStack(alignment: .leading, spacing: 0) {
            Text("Night to \(Fmt.string(d.date, "EEEE d MMMM"))").font(.fixed(17, .regular)).foregroundStyle(soft)
            HStack(alignment: .center, spacing: 0) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(tight: Fmt.hm(m), -1.6).font(.fixed(52, .medium)).monospacedDigit()
                    Text("h asleep").font(.fixed(22, .regular)).foregroundStyle(soft)
                }
                Spacer(minLength: 12)
                moon.frame(width: 50, height: 50)
            }
            .padding(.top, 6)
            Spacer(minLength: 20)
            chart.frame(height: 124)
            Spacer(minLength: 20)
            Numbers(n: num, soft: soft, many: false, tap: num.count > 1 ? tap.map { t in { k in { t(k) } } } : nil)
            Spacer(minLength: 32)
            Signed(ink: ink)
        }
        .frame(maxHeight: .infinity, alignment: .top).lift(ink)
        .padding(.horizontal, 28).padding(.top, 80).padding(.bottom, 44)
    }

    /// The page's colours. In dark text the same blues made darker and the waking in the ink, so a bright photo keeps them.
    private func color(_ q: String, _ j: Int) -> Color {
        let f = Double(j) / 11
        if ink == .dark { return q == "wake" ? ink.main : q == "rem" ? RGB(0x5C70B8).color : RGB(0x3F6AD6).mix(RGB(0x15276E), f).color }
        if q == "wake" { return .white }
        if q == "rem" { return RGB(0xB9CEFF).color }
        var k = RGB.blue; k.r = 150 - 89 * f; k.g = 188 - 81 * f; k.b = 255 - 23 * f; return k.color
    }

    /// The Sleep page's chart, still: a column for each of 44 slices of the night, the longer the deeper, marks above where
    /// you woke up, and at its right how deep each length goes, so it reads without a key to look for.
    private var chart: some View {
        let st = DepthChart.slices(n), wk = DepthChart.woke(n), len = CGFloat(max(1, n.end - n.start))
        let rows: [(String, Int)] = [("Awake", 0), ("REM", 3), ("Light", 6), ("Deep", 11)]
        return HStack(alignment: .top, spacing: 12) {
            Canvas { c, s in
                let cw = s.width / 44, rh = (s.height - 10) / 12, r = min(cw * 0.37, rh * 0.3)
                for (i, q) in st.enumerated() {
                    let m = q == "wake" ? 1 : q == "rem" ? 4 : q == "light" ? 7 : 12
                    for j in 0..<m {
                        let x = (CGFloat(i) + 0.5) * cw, y = 10 + (CGFloat(j) + 0.5) * rh
                        c.fill(Path(ellipseIn: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r)), with: .color(color(q, j)))
                    }
                }
                for w in wk {
                    let wide = max(5, CGFloat(w.end - w.start) / len * s.width), mid = (CGFloat(w.start + w.end) / 2 - CGFloat(n.start)) / len * s.width
                    c.fill(Path(roundedRect: CGRect(x: mid - wide / 2, y: 0, width: wide, height: 4), cornerRadius: 2), with: .color(color("wake", 0)))
                }
            }
            GeometryReader { g in
                let rh = (g.size.height - 10) / 12
                ForEach(rows, id: \.0) { t, j in
                    Text(t).font(.fixed(13, .regular)).foregroundStyle(soft).fixedSize().frame(width: 40, alignment: .leading).position(x: 20, y: 10 + (CGFloat(j) + 0.5) * rh)
                }
            }
            .frame(width: 40)
        }
    }

    /// The moon as it stood that night, in dots as on the Sleep page. In white or dark text its lit side is in the ink.
    private var moon: some View {
        let mo = Moon(d.date)
        let (on, dim): (Color, Color) = ink == .black ? (RGB(0xFFF6DE).color, RGB(0x465696).color) : ink == .light ? (RGB(0xFFF6DE).color, .white.opacity(0.3)) : (ink.main, ink.main.opacity(0.2))
        return Canvas { c, s in
            let mr = min(s.width, s.height) / 2 - 1.5, k = mr / 38
            for a in -6...6 { for b in -6...6 {
                let u = Double(a) / 6.2, v = Double(b) / 6.2
                if u * u + v * v > 1 { continue }
                let lit = mo.lit(u, v), r = (lit ? 2.7 : 1.1) * k
                let x = s.width / 2 + CGFloat(u) * mr, y = s.height / 2 + CGFloat(v) * mr
                c.fill(Path(ellipseIn: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r)), with: .color(lit ? on : dim))
            } }
        }
    }
}

/// A day's three rings as on Today, drawn full. A score the day doesn't have is left out, and the others close up around the middle.
private struct RingsArt: View {
    let d: Day, v: [Poster.Num: Int], ink: Poster.Ink, soft: Color
    var off: Set<Poster.Num> = [], tap: ((Poster.Num) -> Void)?

    /// Recovery, sleep and strain, those the day has, with a few words under each as on Today.
    static func items(_ d: Day, _ v: [Poster.Num: Int], off: Set<Poster.Num> = []) -> [(key: Poster.Num, value: String, col: RGB, name: String, note: String)] {
        var out: [(key: Poster.Num, value: String, col: RGB, name: String, note: String)] = []
        if let r = v[.recovery] { out.append((.recovery, "\(r)", .recovery(r), "Recovery", Say.state(r).dropLast().lowercased())) }
        if let s = v[.sleep] { out.append((.sleep, "\(s)", .blue, "Sleep", d.sleepMin.map { "\(Fmt.hours($0)) asleep" } ?? "the night")) }
        if let s = v[.strain] { out.append((.strain, "\(s)", .amber, "Strain", Say.load(Double(s)))) }
        return out.filter { !off.contains($0.key) }
    }

    var body: some View {
        let it = Self.items(d, v, off: off)
        // Three fill the width; fewer are larger and closer to the middle, so none looks like a gap.
        let D: CGFloat = it.count == 3 ? 92 : it.count == 2 ? 112 : 136, gap: CGFloat = it.count == 3 ? 14 : 36
        VStack(alignment: .leading, spacing: 0) {
            Text(Fmt.string(d.date, "d MMMM")).font(.fixed(17, .regular)).foregroundStyle(soft)
            Text(Fmt.string(d.date, "EEEE")).font(.fixed(52, .medium)).tracking(-1.6).lineLimit(1).padding(.top, 6)
            Spacer(minLength: 24)
            HStack(alignment: .top, spacing: gap) {
                ForEach(it, id: \.key) { r in
                    VStack(spacing: 0) {
                        ring(r.value, r.col, D)
                        Text(r.name).font(.fixed(17, .medium)).padding(.top, 16)
                        Text(r.note).font(.fixed(15, .regular)).foregroundStyle(soft).lineLimit(1).fixedSize().padding(.top, 3)
                    }
                    .frame(width: D)
                    .modifier(Leave(on: it.count > 1 ? tap.map { t in { t(r.key) } } : nil, pad: 10))
                }
            }
            .frame(maxWidth: .infinity)
            Spacer(minLength: 24)
            Signed(ink: ink)
        }
        .frame(maxHeight: .infinity, alignment: .top).lift(ink)
        .padding(.horizontal, 28).padding(.top, 80).padding(.bottom, 44)
    }

    /// On black the ring of light from Today, glow and all. Over a photo a glow only smudges, so there it's the dots and the
    /// line alone, and in dark text the colours are deepened so a bright photo doesn't swallow them.
    private func ring(_ value: String, _ col: RGB, _ D: CGFloat) -> some View {
        let c = ink != .dark ? col : col == .blue ? RGB(0x2F5FD8) : col == .amber ? RGB(0xD87A00) : col == .red ? RGB(0xE03A18) : col == .slate ? RGB(0x59616E) : RGB(0x0C0E12)
        let p = Double(Int(value) ?? 0) / 100
        return ZStack {
            Canvas { g, s in
                let d = min(s.width, s.height) / 1.4
                RingArt.draw(g, CGRect(x: (s.width - d) / 2, y: (s.height - d) / 2, width: d, height: d), p: p, lit: 1,
                             .init(col: c, flat: ink.clear, track: ink == .light ? .white.opacity(0.3) : ink == .dark ? ink.main.opacity(0.22) : nil))
            }
            .frame(width: D * 1.4, height: D * 1.4)
            Text(tight: value, -D * 0.35 * 0.045).font(.fixed(D * 0.35, .regular)).monospacedDigit()
        }
        .frame(width: D, height: D)
    }
}
