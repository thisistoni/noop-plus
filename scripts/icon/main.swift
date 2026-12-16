// Draws the app's icon, the tinted version of it, and the logo without a background:
//   swiftc -o /tmp/icon App/Mark.swift scripts/icon/main.swift && /tmp/icon
import AppKit
import SwiftUI

@MainActor func save(_ v: some View, _ path: String, _ size: CGFloat) {
    let r = ImageRenderer(content: v.frame(width: size, height: size)); r.scale = 1
    let b = NSBitmapImageRep(cgImage: r.cgImage!)
    try! b.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: path))
}
MainActor.assumeIsolated {
    let set = "App/Assets.xcassets/AppIcon.appiconset/"
    save(ZStack { Color.black; MarkView().padding(84) }, set + "icon.png", 1024)
    save(ZStack { Color.black; MarkView(plain: true).padding(84) }, set + "tinted.png", 1024)
    save(MarkView(), "docs/logo.png", 512)
}
