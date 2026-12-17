import SwiftUI

struct HistoryView: View {
    @Binding var path: [Route]
    @EnvironmentObject private var store: DayStore
    @State private var weeks = 5
    @State private var drawn = false
    @Environment(\.accessibilityReduceMotion) private var calm

    /// Days from today to the Sunday that ends this week.
    private var ahead: Int { (7 - (Calendar(identifier: .iso8601).component(.weekday, from: store.today?.date ?? Date()) + 5) % 7) - 1 }

    var body: some View {
        Page { BackHeader("Today") } content: {
            PageTitle("History", "Your recovery each morning, out of 100. Tap a day to see all of it.")
            HStack(alignment: .top) {
                legend(C.recovered, "Recovered", "67 and up"); Spacer()
                legend(C.steady, "Steady", "34 to 66"); Spacer()
                legend(C.runDown, "Run down", "Below 34")
            }
            .padding(.top, 16).dynamicTypeSize(...DynamicTypeSize.xLarge)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 0), count: 7), spacing: 0) {
                ForEach(-7..<0, id: \.self) { Text(String(Array("MTWTFSS")[$0 + 7])).font(.g(13)).foregroundStyle(C.grey).accessibilityHidden(true) }
                let n = weeks * 7
                ForEach(0..<n, id: \.self) { q in cell(n - 1 - ahead - q, first: q == 0, i: q) }
            }
            .padding(.horizontal, -10).padding(.top, 18).dynamicTypeSize(...DynamicTypeSize.large)
            if store.oldest > weeks * 7 - 1 - ahead {
                Button("Show earlier weeks") { Haptic.tick(); withAnimation(.snappy) { weeks += 5 } }
                    .font(.g(17, .medium)).frame(maxWidth: .infinity, minHeight: 52).buttonStyle(Press())
            }
            Row("Week by week", "Training, recovery and sleep side by side") { path.append(.week(0)) }.padding(.top, 14)
            Row("Month by month", "The whole month at a glance, and as a PDF") { path.append(.month(0)) }
            summary
        }
        .onAppear { withAnimation(calm ? nil : .spring(duration: 0.8)) { drawn = true } }
    }

    private func legend(_ c: Color, _ a: String, _ b: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 7) {
            Circle().fill(c).frame(width: 9, height: 9)
            VStack(alignment: .leading, spacing: 0) { Text(a).font(.g(14)); Text(b).font(.g(13)).foregroundStyle(C.grey) }
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private func cell(_ o: Int, first: Bool, i: Int) -> some View {
        let date = Calendar.current.date(byAdding: .day, value: -o, to: store.today?.date ?? Date())!
        let d = o >= 0 ? store.day(o) : nil, r = d?.recovery, open = d.map { !$0.isEmpty } ?? false
        let num = Fmt.string(date, "d"), label = o == 0 ? "Today" : first || num == "1" ? Fmt.string(date, "d MMM") : num
        Button { Haptic.tick(); if o == 0 { path = [] } else { path.append(.day(o)) } } label: {
            VStack(spacing: 3) {
                Text(label).font(.g(13, o == 0 ? .semi : .regular)).foregroundStyle(o == 0 ? .white : open ? C.grey : C.faint).lineLimit(1).fixedSize()
                ZStack {
                    if o >= 0 { Circle().stroke(C.line, lineWidth: 3) }
                    if let r {
                        Circle().trim(from: 0, to: drawn ? CGFloat(r) / 100 : 0).stroke(C.recovery(r), style: .init(lineWidth: 3, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                        Text("\(r)").font(.g(16, .semi)).monospacedDigit()
                            .foregroundStyle(r >= 67 ? .white : r >= 34 ? Color(hex: 0xC3CAD4) : C.runDownText)
                    } else if open { Text("–").font(.g(16, .semi)).foregroundStyle(C.grey) }
                }
                .frame(width: 40, height: 40).padding(2)
            }
            .frame(maxWidth: .infinity).frame(height: 78)
        }
        .buttonStyle(Press()).disabled(!open && o != 0)
        .accessibilityLabel("\(d?.name ?? label), \(r.map { "recovery \($0), \(Say.state($0))" } ?? "no recovery")")
    }

    @ViewBuilder private var summary: some View {
        let ds = store.days.prefix(30).filter { $0.recovery != nil }
        if ds.count > 1, let best = ds.max(by: { $0.recovery! < $1.recovery! }), let low = ds.min(by: { $0.recovery! < $1.recovery! }) {
            Section2("Last 30 days")
            Row("Best morning", best.name, value: "\(best.recovery!)", first: true) { open(best) }
            Row("Lowest morning", low.name, value: "\(low.recovery!)") { open(low) }
            if let a = store.average() { Row("Average recovery", "Over \(ds.count) mornings", value: "\(a)") }
            let s = store.days.prefix(30).compactMap(\.sleepMin)
            if !s.isEmpty { Row("Average sleep", "Over \(s.count) nights", value: Fmt.hours(s.reduce(0, +) / Double(s.count))) }
        }
    }
    private func open(_ d: Day) { if d.offset == 0 { path = [] } else { path.append(.day(d.offset)) } }
}
