import AppKit
import SwiftUI

// Renders the pet artwork as transparent PNGs for the Live Activity. Usage: make-pet-images <folder>
@main
@MainActor
struct MakePetImages {
    static func main() throws {
        let folder = URL(fileURLWithPath: CommandLine.arguments[1])
        for style in PetStyle.allCases {
            let renderer = ImageRenderer(content: Pet(style: style).frame(width: 256, height: 256))
            renderer.scale = 1
            guard let image = renderer.cgImage,
                  let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else { continue }
            let name = "pet-\(style.rawValue.lowercased())"
            let set = folder.appendingPathComponent("\(name).imageset")
            try FileManager.default.createDirectory(at: set, withIntermediateDirectories: true)
            try data.write(to: set.appendingPathComponent("\(name).png"))
            try """
            {"images":[{"filename":"\(name).png","idiom":"universal"}],"info":{"author":"xcode","version":1}}
            """.write(to: set.appendingPathComponent("Contents.json"), atomically: true, encoding: .utf8)
        }
        try #"{"info":{"author":"xcode","version":1}}"#.write(to: folder.appendingPathComponent("Contents.json"), atomically: true, encoding: .utf8)
    }
}
