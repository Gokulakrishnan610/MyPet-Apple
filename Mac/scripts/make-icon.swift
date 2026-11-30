import AppKit
import SwiftUI

// Renders NOVA's logo: the Ember cat on a night-sky gradient. Usage: make-icon <ios.png> <mac.png>
@MainActor
struct Logo: View {
    var mac: Bool
    var body: some View {
        let art = ZStack {
            LinearGradient(colors: [Color(red: 0.09, green: 0.07, blue: 0.24), Color(red: 0.34, green: 0.15, blue: 0.46),
                                    Color(red: 0.97, green: 0.45, blue: 0.36)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            RadialGradient(colors: [Color(red: 1, green: 0.81, blue: 0.54).opacity(0.55), .clear],
                           center: .center, startRadius: 20, endRadius: 430)
            ForEach(0..<9, id: \.self) { i in
                Image(systemName: "sparkle").font(.system(size: CGFloat(22 + (i * 13) % 34)))
                    .foregroundStyle(.white.opacity(0.75))
                    .offset(x: CGFloat(((i * 211) % 800) - 400), y: CGFloat(((i * 331) % 800) - 400))
            }
            Pet(style: .ember).frame(width: 700, height: 700).offset(y: 40)
        }
        .frame(width: 1024, height: 1024)
        if mac {
            art.frame(width: 824, height: 824)
                .clipShape(RoundedRectangle(cornerRadius: 185, style: .continuous))
                .shadow(color: .black.opacity(0.35), radius: 14, y: 10)
                .frame(width: 1024, height: 1024)
        } else {
            art
        }
    }
}

@main
@MainActor
struct MakeIcon {
    static func write(_ view: some View, to path: String, opaque: Bool) throws {
        let renderer = ImageRenderer(content: view)
        renderer.scale = 1
        renderer.isOpaque = opaque
        guard let image = renderer.cgImage else { throw NSError(domain: "icon", code: 1) }
        let rep = NSBitmapImageRep(cgImage: image)
        guard let data = rep.representation(using: .png, properties: [:]) else { throw NSError(domain: "icon", code: 2) }
        try data.write(to: URL(fileURLWithPath: path))
    }

    static func main() throws {
        let args = CommandLine.arguments
        try write(Logo(mac: false), to: args[1], opaque: true)
        try write(Logo(mac: true), to: args[2], opaque: false)
    }
}
