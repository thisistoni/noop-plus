import SwiftUI
import StrandAnalytics
import WhoopStore

/// One small square a day over many weeks, like GitHub's map of commits: a column a week with the newest at the right,
/// Monday on top. Brighter for a higher level (1 to 4), very dark for 0, none for days still ahead.
/// With `pick`, a touch or a sideways drag picks the day under the finger, and it stays picked.
struct Squares: View {
    let levels: [String: Int]
    let weeks: Int, last: String
    let pick: Binding<String?>?
    let ink: Color, tone: [Color]
    @State private var shown: Bool
    @State private var seen = false
    @Environment(\.accessibilityReduceMotion) private var calm
    @Environment(\.displayScale) private var scale

    /// `appear`: the columns fade in from the left the first time. Off for a picture. `ink`: the month names and day letters. `tone`: the five fills, for a picture that isn't on black.
    init(levels: [String: Int], weeks: Int = 26, last: String = Repository.localDayKey(Date()), pick: Binding<String?>? = nil, appear: Bool = true, ink: Color = C.grey, tone: [Color] = Squares.fills) {
        self.levels = levels; self.weeks = weeks; self.last = last; self.pick = pick; self.ink = ink; self.tone = tone; _shown = State(initialValue: !appear)
    }

    /// Empty, then the four levels: white at four strengths. Solid, so they look the same over a photo as on black.
    static let fills = [C.card] + [0.3, 0.52, 0.76, 1].map { Color(.sRGB, white: $0) }
    /// Room for the day letters at the left and the month names on top; the share of a step that is gap.
    private static let left: CGFloat = 18, top: CGFloat = 19, gap = 0.185

    var body: some View {
        let cols = DaySquares.columns(last: last, weeks: weeks)
        GeometryReader { g in
            // Whole pixels, so every square is as sharp as the next.
            let pitch = (g.size.width / (CGFloat(weeks) - Self.gap) * scale).rounded(.down) / scale
            let side = pitch - max(1, (pitch * Self.gap * scale).rounded()) / scale, round = side * 0.2
            ZStack(alignment: .topLeading) {
                ForEach(cols.indices, id: \.self) { c in
                    ZStack(alignment: .topLeading) {
                        ForEach(0..<7, id: \.self) { r in
                            if let k = cols[c][r] {
                                RoundedRectangle(cornerRadius: round).fill(tone[min(4, max(0, levels[k] ?? 0))]).frame(width: side, height: side).offset(y: CGFloat(r) * pitch)
                            }
                        }
                    }
                    .offset(x: CGFloat(c) * pitch)
                    .opacity(shown ? 1 : 0).animation(calm ? nil : .easeOut(duration: 0.16).delay(Double(c) * 0.24 / Double(max(1, weeks - 1))), value: shown)
                }
                if let k = pick?.wrappedValue, let c = cols.firstIndex(where: { $0.contains(k) }), let r = cols[c].firstIndex(of: k) {
                    RoundedRectangle(cornerRadius: round + 2.5).strokeBorder(.white, lineWidth: 1.5).frame(width: side + 5, height: side + 5)
                        .offset(x: CGFloat(c) * pitch - 2.5, y: CGFloat(r) * pitch - 2.5).allowsHitTesting(false)
                }
                ForEach(DaySquares.months(cols, room: Int((26 / pitch).rounded(.up))), id: \.column) { m in
                    Text(Fmt.string(Calendar.current.date(from: DateComponents(year: 2001, month: m.month, day: 1)) ?? Date(), "MMM"))
                        .font(.g(12)).foregroundStyle(ink).lineLimit(1).fixedSize()
                        .offset(x: min(CGFloat(m.column) * pitch, g.size.width - 26), y: -Self.top)
                }
                ForEach([0, 2, 4], id: \.self) { r in
                    Text(["M", "", "W", "", "F"][r]).font(.g(12)).foregroundStyle(ink).fixedSize()
                        .frame(height: side).offset(x: -Self.left, y: CGFloat(r) * pitch)
                }
            }
            .frame(width: g.size.width, height: g.size.height, alignment: .topLeading)
            .overlay {
                if let pick {
                    Scrub(spot: { p in
                        guard let (c, r) = DaySquares.cell(x: p.x, y: p.y, pitch: pitch, weeks: weeks), let k = cols[c][r], k != pick.wrappedValue else { return }
                        Haptic.tick(); pick.wrappedValue = k
                    }) { _ in }
                }
            }
        }
        .aspectRatio((CGFloat(weeks) - Self.gap) / (7 - Self.gap), contentMode: .fit)
        .padding(.leading, Self.left).padding(.top, Self.top)
        .dynamicTypeSize(...DynamicTypeSize.large)
        // When a third of it is in view above the tab bar for a moment, not when the page is built or still filling up.
        .onGeometryChange(for: Bool.self) { p in p.bounds(of: .scrollView).map { $0.maxY - 100 > p.size.height / 3 && $0.minY < p.size.height } ?? true } action: { seen = $0 }
        .task(id: seen) { if seen, !shown { try? await Task.sleep(for: .seconds(0.3)); if !Task.isCancelled { shown = true } } }
    }
}
