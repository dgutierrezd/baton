import AppKit
import BatonUI
import SwiftUI

// `swift run BatonPreview <dir> appicon` — Baton's app icon as an .iconset (scripts/make-icon.sh turns it into
// Resources/AppIcon.icns). The tile fills macOS's icon grid (824 of 1024 pt) with a soft drop shadow.

@MainActor
func renderAppIcon() throws {
    let dir = outDir.appendingPathComponent("AppIcon.iconset", isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    for points in [16, 32, 128, 256, 512] {
        for scale in [1, 2] {
            let px = CGFloat(points * scale)
            let view = BatonLogo(size: px * 824 / 1024)
                .compositingGroup()
                .shadow(color: .black.opacity(0.28), radius: px * 10 / 1024, y: px * 10 / 1024)
                .frame(width: px, height: px)
                .environment(\.colorScheme, .light)
            let renderer = ImageRenderer(content: view)
            renderer.scale = 1
            guard let image = renderer.cgImage else { throw CocoaError(.fileWriteUnknown) }
            let rep = NSBitmapImageRep(cgImage: image)
            guard let png = rep.representation(using: .png, properties: [:]) else { throw CocoaError(.fileWriteUnknown) }
            let name = scale == 1 ? "icon_\(points)x\(points).png" : "icon_\(points)x\(points)@2x.png"
            try png.write(to: dir.appendingPathComponent(name))
        }
    }
    print(dir.path)
}
