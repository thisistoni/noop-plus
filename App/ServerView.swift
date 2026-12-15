import SwiftUI

struct ServerView: View {
    @EnvironmentObject private var server: ServerLink
    @State private var place = ""
    @State private var code = ""
    @State private var sheet = false
    @State private var leaving = false
    @State private var bringing: ServerLink.Remote.Backup?
    @State private var back = false
    @State private var copied = false
    @FocusState private var typing: Field?
    private enum Field { case place, code }
    static let guide = URL(string: "https://github.com/thisistoni/noop-plus/blob/main/server/README.md")!

    var body: some View {
        Page { BackHeader("Back") } content: {
            Clouds(two: server.linked).frame(height: 170).padding(.top, 8)
            HStack(spacing: 0) {
                Text("This iPhone").frame(maxWidth: .infinity)
                if server.linked { Text("Your server").frame(maxWidth: .infinity).transition(.opacity) }
            }
            .font(.g(15)).foregroundStyle(C.grey).padding(.top, 10)
            PageTitle(server.linked ? "Synced to your server." : "Your history stays on this iPhone.",
                      server.linked ? "Works offline too. It catches up when you’re back online." : "Run one container on your own machine and a copy of it syncs there.").padding(.top, 16)
            if server.linked { on } else { off }
        }
        .textInputAutocapitalization(.never).autocorrectionDisabled()
        .task {
            await server.refresh()
            #if DEBUG
            if CommandLine.arguments.contains("--access") { sheet = true }
            #endif
        }
        .sheet(isPresented: $sheet, onDismiss: { Task { await server.refresh() } }) { Sheet { AccessCode() } }
        .confirmationDialog("Disconnect from \(server.host)?", isPresented: $leaving, titleVisibility: .visible) {
            Button("Keep the copy there") { Task { await server.unlink(deleting: false) } }
            Button("Delete the copy too", role: .destructive) { Task { await server.unlink(deleting: true) } }
        } message: { Text("Everything in the app stays as it is.") }
        .alert("Replace what’s here?", isPresented: Binding(get: { bringing != nil }, set: { if !$0 { bringing = nil } }), presenting: bringing) { b in
            Button("Restore") { Task { back = await server.restore(b) } }
            Button("Cancel", role: .cancel) {}
        } message: { _ in Text("The backup takes the place of the history in this app. A copy of the current one is kept.") }
        .alert("Your history is in.", isPresented: $back) { Button("Close Noop+") { exit(0) } } message: { Text("Close Noop+ and open it again to see it.") }
    }

    // MARK: Not linked yet

    @ViewBuilder private var off: some View {
        Section2("Address")
        box { TextField("noop.example.com", text: $place).keyboardType(.URL).focused($typing, equals: .place).submitLabel(.next).onSubmit { typing = .code } }
        Section2("Code").padding(.top, -14)
        box { TextField("From the server’s log", text: $code).textInputAutocapitalization(.characters).focused($typing, equals: .code).onSubmit(link) }
        line(server.problem ?? "The server shows the code when it starts. It works once.", server.problem == nil ? C.grey : C.amber)
        let ready = !place.isEmpty && code.filter(\.isLetter).count + code.filter(\.isNumber).count >= 10 && server.working == nil
        Button(server.working == nil ? "Connect" : "Connecting…") { Haptic.tick(); link() }.buttonStyle(Big()).disabled(!ready).opacity(ready ? 1 : 0.4).padding(.top, 10)
        Link(destination: Self.guide) { Row("How to set up a server", "One command, on any computer that stays on", first: true) }.buttonStyle(Press()).padding(.top, 18)
    }
    private func link() { typing = nil; Task { await server.link(place, code: code); if server.linked { code = "" } } }

    // MARK: Linked

    @ViewBuilder private var on: some View {
        VStack(spacing: 0) {
            Row(server.working ?? "Sync now", server.host, value: server.working != nil ? "" : server.lastSync.map(ago) ?? "", first: true) { Task { await server.sync() } }
                .disabled(server.working != nil)
        }
        .padding(.top, 14)
        if let p = server.problem { line(p, C.amber) }
        Section2("AI apps")
        Row(title: "Let other AI apps read my data", sub: "For Claude or ChatGPT outside of Noop+. They can’t change anything.", first: true) {
            Toggle("Let other AI apps read my data", isOn: Binding(get: { server.remote?.mcp.on ?? false }, set: { v in Haptic.tick(); Task { await server.setAccess(v) } }))
                .labelsHidden().tint(C.blue).disabled(server.remote == nil)
        }
        if let m = server.remote?.mcp, m.on {
            HStack(spacing: 10) {
                Text(m.url).font(.system(size: 14, design: .monospaced)).lineLimit(1).truncationMode(.middle).minimumScaleFactor(0.75).textSelection(.enabled)
                Spacer(minLength: 0)
                Button(copied ? "Copied" : "Copy") {
                    UIPasteboard.general.string = m.url; Haptic.tick(); copied = true
                    Task { try? await Task.sleep(for: .seconds(2)); copied = false }
                }.buttonStyle(Chip())
            }
            .padding(.leading, 18).padding(.trailing, 8).frame(height: 56).background(C.card, in: RoundedRectangle(cornerRadius: 18)).padding(.vertical, 6)
            if server.atHome { line("Only apps in your home network reach this address. Claude and ChatGPT on the web need a public one.", C.grey).padding(.bottom, 6) }
            Row("Connect an AI app", "Shows the code its sign-in page asks for") { sheet = true }
            ForEach(server.remote?.apps ?? []) { a in
                Row(title: a.name, sub: a.used.map { "Last read " + ago(Date(timeIntervalSince1970: Double($0))).lowercased() } ?? "Connected") {
                    Button("Revoke") { Haptic.tick(); Task { await server.revoke(a) } }.buttonStyle(Chip())
                }
            }
        }
        Section2("Backups")
        Text("Made once a day on Wi-Fi, with everything in them. Tap one to restore it.").font(.g(15)).foregroundStyle(C.grey).fixedSize(horizontal: false, vertical: true).padding(.bottom, 8)
        ForEach(server.remote?.backups ?? [], id: \.at) { x in
            Row(Fmt.string(Date(timeIntervalSince1970: Double(x.at)), "EEEE d MMMM"), Fmt.string(Date(timeIntervalSince1970: Double(x.at)), "HH:mm"), value: size(x.bytes)) { bringing = x }
        }
        Row("Disconnect", "Stops syncing. You decide what happens to the copy.") { leaving = true }
    }

    private func ago(_ d: Date) -> String {
        let m = Int(Date().timeIntervalSince(d) / 60)
        return m < 1 ? "Just now" : m < 60 ? "\(m) min ago" : Calendar.current.isDateInToday(d) ? Fmt.string(d, "HH:mm") : Fmt.string(d, "d MMM")
    }
    private func size(_ b: Int) -> String { b < 1_000_000 ? "\(max(1, b / 1000)) KB" : "\(b / 1_000_000) MB" }
    private func box(@ViewBuilder _ v: () -> some View) -> some View {
        HStack(spacing: 10) { v() }.font(.g(17)).padding(.horizontal, 18).frame(height: 56).background(C.card, in: RoundedRectangle(cornerRadius: 18)).padding(.top, 4)
    }
    private func line(_ t: String, _ c: Color) -> some View {
        Text(t).font(.g(15)).foregroundStyle(c).fixedSize(horizontal: false, vertical: true).frame(minHeight: 42, alignment: .topLeading).padding(.top, 10)
    }
}

/// One cloud of dots for the phone, a second one for the server, and dots that travel between them.
private struct Clouds: View {
    let two: Bool
    @State private var order = Array(0..<288)
    @State private var tick = 0
    @Environment(\.accessibilityReduceMotion) private var calm
    var body: some View {
        Dots("\(two) \(tick)") { s in
            var d = [Dot](repeating: Dot(x: 0, y: 0, r: 2, c: .white), count: 288)
            for (place, dot) in order.enumerated() {
                let right = two && place % 2 == 1, n = two ? place / 2 : place
                let a = Double(n) * 2.39996, r = (Double(n) / (two ? 144 : 288)).squareRoot() * s.height * (two ? 0.38 : 0.5)
                d[dot] = Dot(x: s.width * (two ? (right ? 0.75 : 0.25) : 0.5) + cos(a) * r, y: s.height / 2 + sin(a) * r, r: 2.6, c: right ? .blue : .white, delay: Double(place) * 0.0015)
            }
            return d
        }
        .task(id: two) {
            while two, !calm, !Task.isCancelled {
                try? await Task.sleep(for: .seconds(0.45))
                let a = Int.random(in: 0..<144) * 2, b = Int.random(in: 0..<144) * 2 + 1
                order.swapAt(a, b); tick += 1
            }
        }
    }
}

private struct AccessCode: View {
    @EnvironmentObject private var server: ServerLink
    @State private var code: String?
    @State private var until = Date()
    @State private var problem: String?
    var body: some View {
        Text("Connect an AI app").font(.g(20, .medium)).padding(.bottom, 14).accessibilityAddTraits(.isHeader)
        ForEach(Array(["In Claude or ChatGPT, add a custom connector.", "Paste the address from the page behind this one.", "A page opens and asks for this code:"].enumerated()), id: \.offset) { i, t in
            HStack(alignment: .firstTextBaseline, spacing: 14) {
                Text("\(i + 1)").foregroundStyle(C.grey).frame(width: 14, alignment: .leading)
                Text(t).fixedSize(horizontal: false, vertical: true)
            }
            .font(.g(17)).padding(.vertical, 7).accessibilityElement(children: .combine)
        }
        Text(code ?? " ").font(.system(size: 34, weight: .medium, design: .monospaced)).lineLimit(1).minimumScaleFactor(0.6).textSelection(.enabled)
            .frame(maxWidth: .infinity).frame(height: 92).background(Color(hex: 0x0B0D11), in: RoundedRectangle(cornerRadius: 18)).padding(.top, 12)
            .contentTransition(.opacity)
        Text(problem ?? (code == nil ? " " : "Works once, until \(Fmt.string(until, "HH:mm"))."))
            .font(.g(15)).foregroundStyle(problem == nil ? C.grey : C.amber).frame(minHeight: 42, alignment: .topLeading).padding(.top, 10)
            .task {
                do { let r = try await server.accessCode(); withAnimation { code = r.code; until = r.until } } catch { problem = error.localizedDescription }
            }
    }
}
