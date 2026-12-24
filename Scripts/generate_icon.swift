import AppKit
import CoreText
import Foundation

// 用 Core Graphics + Core Text 绘制「甲」字应用图标：
// 朱砂红渐变底 + 圆角方形（符合 macOS 图标留白规范）+ 白色粗黑「甲」字 + 右上角金色“快乐+”角标。
// 用法：swift Scripts/generate_icon.swift <输出目录>
let arguments = CommandLine.arguments
guard arguments.count >= 2 else {
    fputs("用法: swift generate_icon.swift <输出目录>\n", stderr)
    exit(1)
}
let outputDirectory = URL(fileURLWithPath: arguments[1], isDirectory: true)
try FileManager.default.createDirectory(at: outputDirectory, withIntermediateDirectories: true)

func color(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor {
    CGColor(colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!, components: [r, g, b, a])!
}

func drawIcon(pixelSize: Int, into url: URL) throws {
    let size = CGFloat(pixelSize)
    guard let context = CGContext(
        data: nil,
        width: pixelSize,
        height: pixelSize,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: CGColorSpace(name: CGColorSpace.sRGB)!,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else {
        throw NSError(domain: "icon", code: 1)
    }
    context.setAllowsAntialiasing(true)
    context.setShouldAntialias(true)
    context.interpolationQuality = .high

    // macOS 图标规范：内容区占画布约 82.5%，四周留透明边距。
    let inset = size * 0.085
    let tileRect = CGRect(x: inset, y: inset, width: size - inset * 2, height: size - inset * 2)
    let tileRadius = tileRect.width * 0.225

    // 阴影
    context.saveGState()
    context.setShadow(
        offset: CGSize(width: 0, height: -size * 0.018),
        blur: size * 0.035,
        color: color(0, 0, 0, 0.32)
    )
    let tilePath = CGPath(roundedRect: tileRect, cornerWidth: tileRadius, cornerHeight: tileRadius, transform: nil)
    context.addPath(tilePath)
    context.setFillColor(color(0.72, 0.13, 0.12))
    context.fillPath()
    context.restoreGState()

    // 底色渐变（朱砂红 → 深绛红，左上亮、右下深）
    context.saveGState()
    context.addPath(tilePath)
    context.clip()
    let gradient = CGGradient(
        colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!,
        colors: [
            color(0.94, 0.30, 0.24),
            color(0.80, 0.16, 0.15),
            color(0.57, 0.08, 0.12),
        ] as CFArray,
        locations: [0.0, 0.55, 1.0]
    )!
    context.drawLinearGradient(
        gradient,
        start: CGPoint(x: tileRect.minX, y: tileRect.maxY),
        end: CGPoint(x: tileRect.maxX, y: tileRect.minY),
        options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
    )

    // 左上柔光（先夹到圆角矩形内，避免圆形渐变溢出到圆角外的蒙版外）
    context.saveGState()
    context.addPath(tilePath)
    context.clip()
    let highlight = CGGradient(
        colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!,
        colors: [
            color(1.0, 0.62, 0.48, 0.42),
            color(1.0, 0.45, 0.35, 0.0),
        ] as CFArray,
        locations: [0.0, 1.0]
    )!
    context.drawRadialGradient(
        highlight,
        startCenter: CGPoint(x: tileRect.minX + tileRect.width * 0.24, y: tileRect.maxY - tileRect.height * 0.14),
        startRadius: 0,
        endCenter: CGPoint(x: tileRect.minX + tileRect.width * 0.3, y: tileRect.maxY - tileRect.height * 0.2),
        endRadius: tileRect.width * 0.85,
        options: [.drawsAfterEndLocation]
    )
    context.restoreGState()

    // 内描边高光
    context.addPath(tilePath)
    context.setStrokeColor(color(1, 1, 1, 0.22))
    context.setLineWidth(max(1, size * 0.006))
    context.strokePath()
    context.restoreGState()

    // 细内侧环：让图标有“印章”质感
    context.saveGState()
    let ringInset = tileRect.width * 0.085
    let ringRect = tileRect.insetBy(dx: ringInset, dy: ringInset)
    let ringRadius = ringRect.width * 0.16
    let ringPath = CGPath(roundedRect: ringRect, cornerWidth: ringRadius, cornerHeight: ringRadius, transform: nil)
    context.addPath(ringPath)
    context.setStrokeColor(color(1, 0.93, 0.80, 0.34))
    context.setLineWidth(max(1, size * 0.008))
    context.strokePath()
    context.restoreGState()

    // 「甲」字：PingFang SC Semibold / Heiti SC Medium，带轻微投影
    let fontSize = tileRect.width * 0.62
    let font: CTFont = {
        if let pingfang = NSFont(name: "PingFangSC-Semibold", size: fontSize) {
            return pingfang as CTFont
        }
        if let hiragino = NSFont(name: "HiraginoSansGB-W6", size: fontSize) {
            return hiragino as CTFont
        }
        return NSFont.systemFont(ofSize: fontSize, weight: .regular) as CTFont
    }()
    let attributes: [NSAttributedString.Key: Any] = [
        .font: font,
        .foregroundColor: NSColor.white,
    ]
    let attributed = NSAttributedString(string: "甲", attributes: attributes)
    let line = CTLineCreateWithAttributedString(attributed)
    let bounds = CTLineGetBoundsWithOptions(line, [.useGlyphPathBounds])
    let glyphX = tileRect.midX - bounds.midX
    let glyphY = tileRect.midY - bounds.midY

    context.saveGState()
    context.setShadow(offset: CGSize(width: 0, height: -size * 0.012), blur: size * 0.022, color: color(0.25, 0.02, 0.03, 0.55))
    context.textMatrix = .identity
    context.textPosition = CGPoint(x: glyphX, y: glyphY)
    CTLineDraw(line, context)
    context.restoreGState()

    // 右上角“+”金色圆章：表达“快乐加量”
    let badgeRadius = tileRect.width * 0.125
    let badgeCenter = CGPoint(x: tileRect.maxX - tileRect.width * 0.175, y: tileRect.maxY - tileRect.height * 0.175)
    let badgeRect = CGRect(
        x: badgeCenter.x - badgeRadius,
        y: badgeCenter.y - badgeRadius,
        width: badgeRadius * 2,
        height: badgeRadius * 2
    )
    context.saveGState()
    context.setShadow(offset: CGSize(width: 0, height: -size * 0.008), blur: size * 0.018, color: color(0.2, 0.02, 0.02, 0.45))
    context.addEllipse(in: badgeRect)
    context.setFillColor(color(1.0, 0.82, 0.42))
    context.fillPath()
    context.restoreGState()

    let badgeGradient = CGGradient(
        colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!,
        colors: [color(1.0, 0.90, 0.58), color(1.0, 0.72, 0.28)] as CFArray,
        locations: [0.0, 1.0]
    )!
    context.saveGState()
    context.addEllipse(in: badgeRect)
    context.clip()
    context.drawLinearGradient(
        badgeGradient,
        start: CGPoint(x: badgeRect.minX, y: badgeRect.maxY),
        end: CGPoint(x: badgeRect.maxX, y: badgeRect.minY),
        options: []
    )
    context.restoreGState()

    // 圆章里的白色“+”
    let plusHalf = badgeRadius * 0.52
    let plusThickness = badgeRadius * 0.30
    context.setFillColor(color(0.62, 0.10, 0.10))
    context.fill(CGRect(x: badgeCenter.x - plusHalf, y: badgeCenter.y - plusThickness / 2, width: plusHalf * 2, height: plusThickness))
    context.fill(CGRect(x: badgeCenter.x - plusThickness / 2, y: badgeCenter.y - plusHalf, width: plusThickness, height: plusHalf * 2))

    guard let image = context.makeImage() else {
        throw NSError(domain: "icon", code: 2)
    }
    let bitmap = NSBitmapImageRep(cgImage: image)
    guard let png = bitmap.representation(using: .png, properties: [:]) else {
        throw NSError(domain: "icon", code: 3)
    }
    try png.write(to: url)
}

// 生成 iconset 所需的全部尺寸
let specs: [(name: String, pixels: Int)] = [
    ("icon_16x16.png", 16),
    ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32),
    ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128),
    ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256),
    ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512),
    ("icon_512x512@2x.png", 1024),
]
for spec in specs {
    let url = outputDirectory.appendingPathComponent(spec.name)
    try drawIcon(pixelSize: spec.pixels, into: url)
}
print("已生成 iconset：\(outputDirectory.path)")
