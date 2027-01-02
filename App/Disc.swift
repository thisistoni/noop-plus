import SwiftUI

/// The top of a page about one score: the ring it has on Today, larger, and one sentence under it.
struct Hero: View {
    let value: Int?, name: String, line: String, col: RGB
    var aim: ClosedRange<Int>?
    var info: (() -> Void)?
    var open: (() -> Void)?                  // the score's own page, where this isn't it
    var body: some View {
        VStack(spacing: 0) {
            tap { ScoreRing(value: value, col: col, aim: aim, waits: false, size: 68).frame(width: 196, height: 196) }.frame(maxWidth: .infinity)
                .overlay(alignment: .topTrailing) {
                    if let info {
                        Button(action: info) { InfoGlyph(size: 24).frame(width: 44, height: 44) }
                            .buttonStyle(Press()).accessibilityLabel("How this is calculated").offset(x: 10, y: -14)
                    }
                }
            tap { HStack(spacing: 8) { Text(name).font(.g(20, .medium)); if open != nil { Chevron(flip: true, size: 13).foregroundStyle(C.faint) } } }.padding(.top, 18)
            ScoreLine(text: line).font(.g(17)).foregroundStyle(C.sub).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity).padding(.top, 4)
        }
        .padding(.top, 24)
        .accessibilityElement(children: .contain)
    }
    @ViewBuilder private func tap(@ViewBuilder _ v: () -> some View) -> some View {
        if let open { Button { Haptic.tick(); open() } label: { v() }.buttonStyle(Press()) } else { v() }
    }
}
