// Draws the Gizmo icon and saves it as Resources/AppIcon.icon, Apple's icon format. The picture is a
// full square: macOS rounds the corners and adds the shadow. build.sh turns it into the final icon.
// Run from the project folder: swift scripts/make-icon.swift
import AppKit
import SwiftUI

func rgb(_ hex: UInt32) -> Color { Color(.sRGB, red: Double(hex >> 16 & 255) / 255, green: Double(hex >> 8 & 255) / 255, blue: Double(hex & 255) / 255) }

/// The app's own notch shape: hangs from the top edge and flares out where it meets it.
struct Notch: Shape {
    var top: CGFloat, bottom: CGFloat
    func path(in r: CGRect) -> Path {
        let l = r.minX + top, x = r.maxX - top
        var p = Path()
        p.move(to: CGPoint(x: r.minX, y: r.minY))
        p.addQuadCurve(to: CGPoint(x: l, y: r.minY + top), control: CGPoint(x: l, y: r.minY))
        p.addLine(to: CGPoint(x: l, y: r.maxY - bottom))
        p.addQuadCurve(to: CGPoint(x: l + bottom, y: r.maxY), control: CGPoint(x: l, y: r.maxY))
        p.addLine(to: CGPoint(x: x - bottom, y: r.maxY))
        p.addQuadCurve(to: CGPoint(x: x, y: r.maxY - bottom), control: CGPoint(x: x, y: r.maxY))
        p.addLine(to: CGPoint(x: x, y: r.minY + top))
        p.addQuadCurve(to: CGPoint(x: r.maxX, y: r.minY), control: CGPoint(x: x, y: r.minY))
        p.closeSubpath()
        return p
    }
}

/// The notch is a little creature peeking down.
struct Gizmo: View {
    func eye(_ dx: CGFloat) -> some View {
        ZStack {
            Ellipse().fill(.white).frame(width: 158, height: 186)
            Circle().fill(.black).frame(width: 92, height: 92).offset(x: dx, y: 26)
            Circle().fill(.white).frame(width: 30, height: 30).offset(x: dx + 18, y: 6)
        }
    }
    var body: some View {
        ZStack {
            LinearGradient(colors: [rgb(0xFFE066), rgb(0xFF9F1C)], startPoint: .top, endPoint: .bottom)
            Notch(top: 60, bottom: 230).fill(LinearGradient(colors: [.black, rgb(0x23222B)], startPoint: .top, endPoint: .bottom))
                .frame(width: 720, height: 540).shadow(color: rgb(0xB35400).opacity(0.5), radius: 26, y: 18)
                .frame(maxHeight: .infinity, alignment: .top)
            HStack(spacing: 34) { eye(-12); eye(-12) }.offset(y: -158)
            Smile().stroke(.white, style: .init(lineWidth: 20, lineCap: .round)).frame(width: 96, height: 40).offset(y: 34)
            HStack(spacing: 330) {
                Ellipse().fill(rgb(0xFF6B8B).opacity(0.85)).frame(width: 74, height: 42)
                Ellipse().fill(rgb(0xFF6B8B).opacity(0.85)).frame(width: 74, height: 42)
            }.offset(y: -14)
        }
        .frame(width: 824, height: 824)
        .clipped()
    }
}
struct Smile: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path(); p.move(to: CGPoint(x: r.minX, y: r.minY))
        p.addQuadCurve(to: CGPoint(x: r.maxX, y: r.minY), control: CGPoint(x: r.midX, y: r.maxY * 1.7)); return p
    }
}


@MainActor func makeIcon() throws {
    let renderer = ImageRenderer(content: Gizmo())
    renderer.scale = 1024.0 / 824
    guard let image = renderer.cgImage,
          let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else {
        fatalError("couldn't draw the icon")
    }
    let icon = URL(fileURLWithPath: "Resources/AppIcon.icon")
    try FileManager.default.createDirectory(at: icon.appendingPathComponent("Assets"), withIntermediateDirectories: true)
    try png.write(to: icon.appendingPathComponent("Assets/gizmo.png"))
    let description = """
    {
      "fill" : "automatic",
      "groups" : [
        {
          "layers" : [ { "glass" : false, "image-name" : "gizmo.png", "name" : "gizmo" } ],
          "shadow" : { "kind" : "none", "opacity" : 0 },
          "translucency" : { "enabled" : false, "value" : 0 }
        }
      ],
      "supported-platforms" : { "squares" : [ "macOS" ] }
    }
    """
    try description.write(to: icon.appendingPathComponent("icon.json"), atomically: true, encoding: .utf8)
    print("Saved Resources/AppIcon.icon at \(image.width) x \(image.height)")
}

try MainActor.assumeIsolated { try makeIcon() }
