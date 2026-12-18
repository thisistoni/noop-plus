import SwiftUI
import UniformTypeIdentifiers
import WhoopStore

/// A picture to share: one workout, or half a year of them. 1080 × 1920 pixels, for a story.
enum Poster: Identifiable {
    case workout(Workout, WorkoutDetail), squares([Workout])
    var id: String { switch self { case .workout(let w, _): w.id; case .squares: "squares" } }

    /// On black, or see-through to lay over a photo: in white for a dark photo, in dark for a bright one.
    /// White can't be read on a bright photo, and a shadow big enough to help shows as a grey cloud.
    enum Ink: String, CaseIterable {
        case black, light, dark
        var clear: Bool { self != .black }
        var label: String { switch self { case .black: "Black"; case .light: "Dark photo"; case .dark: "Bright photo" } }
        var file: String { switch self { case .black: ""; case .light: " see-through"; case .dark: " see-through dark" } }
        private static let night = Color(hex: 0x0C0E12)
        var main: Color { self == .dark ? Self.night : .white }
        var soft: Color { switch self { case .black: C.sub; case .light: .white.opacity(0.92); case .dark: Self.night.opacity(0.7) } }
        /// The squares: see-through ones let the photo through, less the more was done.
        var tone: [Color] {
            switch self {
            case .black: Squares.fills
            case .light: [0.16, 0.4, 0.6, 0.8, 1].map { Color.white.opacity($0) }
            case .dark: [0.1, 0.32, 0.52, 0.74, 0.94].map { Self.night.opacity($0) }
            }
        }
    }

    /// Drawn at a phone's size and three times as sharp.
    static let size = CGSize(width: 360, height: 640), scale: CGFloat = 3

    var name: String {
        switch self {
        case .workout(let w, _): "\(w.name) \(Fmt.string(w.start, "yyyy-MM-dd"))"
        case .squares: "26 weeks of training"
        }
    }

    /// What's on it, for VoiceOver.
    var say: String {
        switch self {
        case .workout(let w, let x): return ([w.name, Fmt.string(w.start, "EEEE d MMMM")] + (x.line.count > 2 ? ["the heart rate as a line"] : []) + WorkoutArt.numbers(w).map { "\($0.name) \($0.value) \($0.unit)" }).joined(separator: ", ")
        case .squares(let all):
            let d = WorkoutSquares.days(all, last: Repository.localDayKey(Date()))
            return "26 weeks of training, a square a day. \(d.sum), \(Fmt.span(d.days.values.joined().reduce(0) { $0 + $1.minutes })) in all"
        }
    }

    @MainActor @ViewBuilder func art(_ ink: Ink) -> some View {
        Group {
            switch self {
            case .workout(let w, let x): WorkoutArt(w: w, x: x, ink: ink)
            case .squares(let all): SquaresArt(all: all, ink: ink)
            }
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .background(ink.clear ? Color.clear : .black)
        .foregroundStyle(ink.main).environment(\.colorScheme, .dark).environment(\.displayScale, Self.scale).dynamicTypeSize(.large)
    }

    /// Exactly 1080 × 1920 sRGB pixels, with real transparency when see-through.
    @MainActor func image(_ ink: Ink) -> CGImage? {
        let w = Int(Self.size.width * Self.scale), h = Int(Self.size.height * Self.scale)
        guard let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: (ink.clear ? CGImageAlphaInfo.premultipliedLast : .noneSkipLast).rawValue) else { return nil }
        let r = ImageRenderer(content: art(ink))
        r.render(rasterizationScale: Self.scale) { _, draw in c.scaleBy(x: Self.scale, y: Self.scale); draw(c) }
        return c.makeImage()
    }

    @MainActor func png(_ ink: Ink, to dir: URL = .temporaryDirectory) -> URL? {
        guard let i = image(ink) else { return nil }
        let to = dir.appending(path: "Noop+ \(name)\(ink.file).png")
        guard let d = CGImageDestinationCreateWithURL(to as CFURL, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(d, i, nil)
        return CGImageDestinationFinalize(d) ? to : nil
    }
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

extension View {
    func posterSheet(_ p: Binding<Poster?>) -> some View { sheet(item: p) { p in Sheet { PosterSheet(p: p) } } }
}

/// The picture as it will be shared, on black or see-through for a dark or a bright photo, and the button that shares it.
private struct PosterSheet: View {
    let p: Poster
    @State private var ink = Poster.Ink.black
    @State private var shots: [Poster.Ink: UIImage] = [:]
    /// Stand in for someone's photo behind the see-through ones.
    private static let night = LinearGradient(colors: [Color(hex: 0x4A5568), Color(hex: 0x2B2F3A), Color(hex: 0x3A2F2A)], startPoint: .topLeading, endPoint: .bottomTrailing)
    private static let day = LinearGradient(colors: [Color(hex: 0xE9E4DA), Color(hex: 0xC9D6E6), Color(hex: 0xD8CFC2)], startPoint: .topLeading, endPoint: .bottomTrailing)

    var body: some View {
        Text("Share a picture").font(.g(20, .medium)).tracking(-0.2).accessibilityAddTraits(.isHeader)
        shot(ink, height: 340).frame(maxWidth: .infinity).padding(.top, 18)
            .accessibilityElement().accessibilityLabel("The picture\(ink == .black ? "" : ink == .light ? ", see-through, for a dark photo" : ", see-through, for a bright photo"): \(p.say)").accessibilityAddTraits(.isImage)
        HStack(alignment: .top, spacing: 18) { ForEach(Poster.Ink.allCases, id: \.self) { choice($0) } }.frame(maxWidth: .infinity).padding(.top, 20)
        Text(ink == .black ? "The picture as it is." : "See-through, to lay over your own photo.").font(.g(15)).foregroundStyle(C.grey).frame(maxWidth: .infinity).padding(.top, 12)
        ShareLink(item: PosterFile { [p, ink] in p.png(ink) }, preview: SharePreview(p.name, image: Image(uiImage: shots[ink] ?? UIImage()))) { Text("Share") }
            .buttonStyle(Big()).padding(.top, 20)
            .task { for c in Poster.Ink.allCases where shots[c] == nil { if let i = p.image(c) { shots[c] = UIImage(cgImage: i) } } }
    }

    private func shot(_ c: Poster.Ink, height: CGFloat) -> some View {
        let r = RoundedRectangle(cornerRadius: height / 24)
        return ZStack {
            switch c { case .black: Color.black; case .light: Self.night; case .dark: Self.day }
            if let i = shots[c] { Image(uiImage: i).resizable().interpolation(.high) }
        }
        .frame(width: height * 9 / 16, height: height).clipShape(r).overlay(r.strokeBorder(C.sheetLine, lineWidth: 1))
    }
    private func choice(_ c: Poster.Ink) -> some View {
        Button { Haptic.tick(); ink = c } label: {
            VStack(spacing: 8) {
                shot(c, height: 96).padding(3).overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(ink == c ? .white : .clear, lineWidth: 2))
                Text(c.label).font(.g(15, ink == c ? .medium : .regular)).foregroundStyle(ink == c ? .white : C.grey).lineLimit(1).fixedSize()
            }
            .frame(width: 96)
        }
        .buttonStyle(Press()).accessibilityLabel(c == .black ? "On black" : "See-through, for a \(c.label.lowercased())").accessibilityAddTraits(ink == c ? .isSelected : [])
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

private struct WorkoutArt: View {
    let w: Workout, x: WorkoutDetail, ink: Poster.Ink

    /// Time, strain, average and highest heart rate, leaving out what the workout doesn't have.
    static func numbers(_ w: Workout) -> [(value: String, unit: String, name: String)] {
        let r = w.row, m = w.minutes
        return [m < 60 ? ("\(Int(m.rounded()))", "min", "Time") : (Fmt.hm(m), "h", "Time")]
            + (r.strain.map { [("\(Int($0.rounded()))", "", "Strain")] } ?? [])
            + (r.avgHr.map { [("\($0)", "bpm", "Average heart rate")] } ?? [])
            + (r.maxHr.map { [("\($0)", "bpm", "Highest heart rate")] } ?? [])
    }

    var body: some View {
        let soft = ink.soft
        VStack(alignment: .leading, spacing: 0) {
            Text(Fmt.string(w.start, "EEEE d MMMM")).font(.fixed(17, .regular)).foregroundStyle(soft)
            Text(w.name).font(.fixed(52, .medium)).tracking(-1.6).lineLimit(2).minimumScaleFactor(0.5).lineSpacing(-6).fixedSize(horizontal: false, vertical: true).padding(.top, 6)
            Spacer(minLength: 20)
            if x.line.count > 2 { line.frame(minHeight: 110, maxHeight: 180); Spacer(minLength: 20) }
            let n = Self.numbers(w)
            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 22) {
                ForEach(Array(stride(from: 0, to: n.count, by: 2)), id: \.self) { i in
                    GridRow {
                        ForEach(i..<min(i + 2, n.count), id: \.self) { k in
                            VStack(alignment: .leading, spacing: 3) {
                                HStack(alignment: .firstTextBaseline, spacing: 5) {
                                    Text(tight: n[k].value, -1).font(.fixed(40, .regular)).monospacedDigit()
                                    if !n[k].unit.isEmpty { Text(n[k].unit).font(.fixed(19, .regular)).foregroundStyle(soft) }
                                }
                                Text(n[k].name).font(.fixed(15, .regular)).foregroundStyle(soft)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
            }
            Spacer(minLength: 32)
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
            let l = h.path(p), color = h.gradient(s.height)
            var f = l; f.addLine(to: CGPoint(x: p[p.count - 1].x, y: s.height)); f.addLine(to: CGPoint(x: p[0].x, y: s.height)); f.closeSubpath()
            // Over a photo no light under or around the line, which would only look like a smudge there: just the same thin edge the text has.
            if clear { c.drawLayer { k in k.opacity = 0.32; k.addFilter(.blur(radius: 1.2)); k.translateBy(x: 0, y: 0.5); k.stroke(l, with: .color(.black), style: .init(lineWidth: 4, lineCap: .round, lineJoin: .round)) } } else {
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
    let all: [Workout], ink: Poster.Ink
    var body: some View {
        let last = Repository.localDayKey(Date()), d = WorkoutSquares.days(all, last: last)
        let soft = ink.soft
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
