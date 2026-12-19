import AppKit
import Foundation

@main
struct IconGenMain {
    static func main() {
        let args = CommandLine.arguments
        guard args.count >= 3 else {
            fputs("Usage: IconGen <iconset_dir> <menu_template_pdf_path>\n", stderr)
            exit(1)
        }

        let iconsetDir = URL(fileURLWithPath: args[1], isDirectory: true)
        let pdfOut = URL(fileURLWithPath: args[2])
        try? FileManager.default.createDirectory(at: iconsetDir, withIntermediateDirectories: true)

        let specs: [(String, Int)] = [
            ("icon_16x16.png", 16),
            ("icon_16x16@2x.png", 32),
            ("icon_32x32.png", 32),
            ("icon_32x32@2x.png", 64),
            ("icon_128x128.png", 128),
            ("icon_128x128@2x.png", 256),
            ("icon_256x256.png", 256),
            ("icon_256x256@2x.png", 512),
            ("icon_512x512.png", 512),
            ("icon_512x512@2x.png", 1024)
        ]

        for (name, px) in specs {
            let img = KeyKeyIconRenderer.renderAppEmblem(size: CGFloat(px))
            guard let tiff = img.tiffRepresentation,
                  let rep = NSBitmapImageRep(data: tiff),
                  let png = rep.representation(using: .png, properties: [:]) else {
                fputs("Failed to render \(name)\n", stderr)
                exit(1)
            }
            do {
                try png.write(to: iconsetDir.appendingPathComponent(name))
            } catch {
                fputs("Failed to write \(name): \(error)\n", stderr)
                exit(1)
            }
        }

        guard KeyKeyIconRenderer.renderMenuBarTemplatePDF(outputURL: pdfOut) else {
            fputs("Failed to render KeyKeyMenuTemplate.pdf\n", stderr)
            exit(1)
        }
        print("[IconGen] Generated iconset and \(pdfOut.path)")
    }
}
