import AppKit
import CoreText

// Renders the app icon ("Eddy" in the display font, Book/Dark/Tinted). From ios/:
//   swift scripts/make_app_icon.swift Shared/Fonts/JetBrainsMono-Light.ttf Eddy/Resources/Assets.xcassets/AppIcon.appiconset
let args = CommandLine.arguments
let fontURL = URL(fileURLWithPath: args[1]) as CFURL
let outDir = URL(fileURLWithPath: args[2])
CTFontManagerRegisterFontsForURL(fontURL, .process, nil)
let descs = CTFontManagerCreateFontDescriptorsFromURL(fontURL) as! [CTFontDescriptor]
let size: CGFloat = 1024

func rgb(_ hex: UInt32) -> CGColor {
    CGColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
}

func render(name: String, background: CGColor?, ink: CGColor) {
    let cs = CGColorSpace(name: CGColorSpace.sRGB)!
    let ctx = CGContext(data: nil, width: Int(size), height: Int(size), bitsPerComponent: 8, bytesPerRow: 0,
                        space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    if let background { ctx.setFillColor(background); ctx.fill(CGRect(x: 0, y: 0, width: size, height: size)) }

    let pointSize: CGFloat = 300
    let font = CTFontCreateWithFontDescriptor(descs[0], pointSize, nil)
    // The app's `display` style tracks -0.03 em.
    let attrs: [NSAttributedString.Key: Any] = [
        .font: font, .foregroundColor: ink, .kern: -0.03 * pointSize,
    ]
    let line = CTLineCreateWithAttributedString(NSAttributedString(string: "Eddy", attributes: attrs))
    let bounds = CTLineGetBoundsWithOptions(line, [.useGlyphPathBounds])
    // Centre the glyphs' ink, not the line box ("y" descends).
    let x = (size - bounds.width) / 2 - bounds.minX
    let y = (size - bounds.height) / 2 - bounds.minY
    ctx.textPosition = CGPoint(x: x, y: y)
    CTLineDraw(line, ctx)

    let image = ctx.makeImage()!
    let rep = NSBitmapImageRep(cgImage: image)
    try! rep.representation(using: .png, properties: [:])!.write(to: outDir.appendingPathComponent(name))
}

// Book (light): warm paper, brown-black ink. Dark: near-black paper, cool grey ink.
render(name: "AppIcon-1024.png", background: rgb(0xE8DFCC), ink: rgb(0x2A2018))
render(name: "AppIcon-Dark-1024.png", background: rgb(0x0C0D0E), ink: rgb(0xE4E6E6))
// Tinted: the system tints a greyscale image; white glyph on black.
render(name: "AppIcon-Tinted-1024.png", background: rgb(0x000000), ink: rgb(0xFFFFFF))
