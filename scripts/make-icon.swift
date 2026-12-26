import AppKit
import CoreGraphics
import Foundation

let sizes: [(String, Int)] = [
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

let root = URL(fileURLWithPath: CommandLine.arguments[1])
let iconset = root.appendingPathComponent("Support/AppIcon.iconset")
try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)

for (name, pixels) in sizes {
    let data = png(pixels: pixels)
    try data.write(to: iconset.appendingPathComponent(name))
}

@discardableResult
func png(pixels: Int) -> Data {
    let width = pixels
    let height = pixels
    let colorSpace = CGColorSpaceCreateDeviceRGB()
    guard let context = CGContext(
        data: nil,
        width: width,
        height: height,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: colorSpace,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else {
        fputs("Could not create bitmap\n", stderr)
        exit(1)
    }

    let size = CGFloat(pixels)
    let bounds = CGRect(x: 0, y: 0, width: size, height: size)
    let shape = CGPath(
        roundedRect: bounds.insetBy(dx: size * 0.015, dy: size * 0.015),
        cornerWidth: size * 0.223,
        cornerHeight: size * 0.223,
        transform: nil
    )

    context.addPath(shape)
    context.clip()

    let background = CGGradient(
        colorsSpace: colorSpace,
        colors: [
            CGColor(red: 0.12, green: 0.42, blue: 0.40, alpha: 1),
            CGColor(red: 0.05, green: 0.12, blue: 0.18, alpha: 1)
        ] as CFArray,
        locations: [0, 1]
    )!
    context.drawLinearGradient(
        background,
        start: CGPoint(x: size * 0.15, y: size * 0.95),
        end: CGPoint(x: size * 0.85, y: size * 0.05),
        options: []
    )

    let glow = CGGradient(
        colorsSpace: colorSpace,
        colors: [
            CGColor(red: 0.55, green: 0.95, blue: 0.82, alpha: 0.28),
            CGColor(red: 0.55, green: 0.95, blue: 0.82, alpha: 0)
        ] as CFArray,
        locations: [0, 1]
    )!
    context.drawRadialGradient(
        glow,
        startCenter: CGPoint(x: size * 0.72, y: size * 0.70),
        startRadius: 0,
        endCenter: CGPoint(x: size * 0.72, y: size * 0.70),
        endRadius: size * 0.55,
        options: []
    )

    let ratios: [CGFloat] = [0.46, 0.70, 1]
    let marginX = size * 0.22
    let bottom = size * 0.22
    let chartHeight = size * 0.52
    let gap = size * 0.055
    let barWidth = (size - marginX * 2 - gap * 2) / 3
    let corner = barWidth * 0.32

    for (index, ratio) in ratios.enumerated() {
        let height = chartHeight * ratio
        let rect = CGRect(
            x: marginX + CGFloat(index) * (barWidth + gap),
            y: bottom,
            width: barWidth,
            height: height
        )
        context.addPath(CGPath(roundedRect: rect, cornerWidth: corner, cornerHeight: corner, transform: nil))
        let shade = 0.90 + 0.04 * CGFloat(index)
        context.setFillColor(CGColor(red: shade, green: 0.98, blue: 0.95, alpha: 1))
        context.fillPath()
    }

    guard let image = context.makeImage() else {
        fputs("Could not render icon\n", stderr)
        exit(1)
    }
    let rep = NSBitmapImageRep(cgImage: image)
    guard let data = rep.representation(using: .png, properties: [:]) else {
        fputs("Could not encode PNG\n", stderr)
        exit(1)
    }
    return data
}
