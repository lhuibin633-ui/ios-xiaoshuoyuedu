#!/usr/bin/env swift
import CoreGraphics
import CoreText
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// 纯 CoreGraphics + CoreText + ImageIO 生成无透明通道的 1024x1024 清阅 AppIcon.png（适用于无界面 macOS CI）
let outputPath = CommandLine.arguments.count > 1
    ? CommandLine.arguments[1]
    : "QingYue/Resources/Assets.xcassets/AppIcon.appiconset/AppIcon.png"

let outURL = URL(fileURLWithPath: outputPath)
if FileManager.default.fileExists(atPath: outURL.path) {
    print("AppIcon already exists at \(outputPath), skipping generation.")
    exit(0)
}

let width = 1024
let height = 1024
let colorSpace = CGColorSpaceCreateDeviceRGB()
let bitmapInfo = CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue)

guard let ctx = CGContext(
    data: nil,
    width: width,
    height: height,
    bitsPerComponent: 8,
    bytesPerRow: width * 4,
    space: colorSpace,
    bitmapInfo: bitmapInfo.rawValue
) else {
    fputs("Failed to create CGContext\n", stderr)
    exit(1)
}

// 1. 暖羊皮纸渐变背景
let bgColors = [
    CGColor(colorSpace: colorSpace, components: [0.969, 0.941, 0.878, 1.0])!, // #F7F0E0
    CGColor(colorSpace: colorSpace, components: [0.902, 0.835, 0.710, 1.0])!, // #E6D5B5
] as CFArray
if let gradient = CGGradient(colorsSpace: colorSpace, colors: bgColors, locations: [0.0, 1.0]) {
    ctx.drawLinearGradient(
        gradient,
        start: CGPoint(x: 0, y: CGFloat(height)),
        end: CGPoint(x: CGFloat(width), y: 0),
        options: []
    )
}

// 2. 温润墨褐双页书壳与柔和投影
ctx.saveGState()
let shadowColor = CGColor(colorSpace: colorSpace, components: [0.25, 0.16, 0.08, 0.22])!
ctx.setShadow(offset: CGSize(width: 0, height: -18), blur: 48, color: shadowColor)
let bookRect = CGRect(x: 196, y: 236, width: 632, height: 552)
ctx.setFillColor(CGColor(colorSpace: colorSpace, components: [0.184, 0.145, 0.110, 1.0])!)
ctx.addPath(CGPath(roundedRect: bookRect, cornerWidth: 88, cornerHeight: 88, transform: nil))
ctx.fillPath()
ctx.restoreGState()

// 内页底板
let innerRect = CGRect(x: 232, y: 274, width: 560, height: 476)
ctx.setFillColor(CGColor(colorSpace: colorSpace, components: [0.988, 0.973, 0.941, 1.0])!)
ctx.addPath(CGPath(roundedRect: innerRect, cornerWidth: 62, cornerHeight: 62, transform: nil))
ctx.fillPath()

// 书脊中线
ctx.setFillColor(CGColor(colorSpace: colorSpace, components: [0.835, 0.765, 0.651, 0.65])!)
ctx.fill(CGRect(x: 508, y: 274, width: 8, height: 476))

// 琥珀橙书签丝带（#C06A22）
let ribbon = CGMutablePath()
ribbon.move(to: CGPoint(x: 646, y: 750))
ribbon.addLine(to: CGPoint(x: 718, y: 750))
ribbon.addLine(to: CGPoint(x: 718, y: 576))
ribbon.addLine(to: CGPoint(x: 682, y: 616))
ribbon.addLine(to: CGPoint(x: 646, y: 576))
ribbon.closeSubpath()
ctx.setFillColor(CGColor(colorSpace: colorSpace, components: [0.753, 0.416, 0.133, 1.0])!)
ctx.addPath(ribbon)
ctx.fillPath()

// 右页装饰排版线
ctx.setFillColor(CGColor(colorSpace: colorSpace, components: [0.541, 0.486, 0.416, 0.34])!)
for (y, w) in zip([500.0, 444.0, 388.0], [194.0, 170.0, 128.0]) {
    let rect = CGRect(x: 558, y: y, width: w, height: 18)
    ctx.addPath(CGPath(roundedRect: rect, cornerWidth: 9, cornerHeight: 9, transform: nil))
    ctx.fillPath()
}

// 3. 左页居中 CoreText 绘制「清」字
let font = CTFontCreateWithName("STSongti-SC-Bold" as CFString, 188, nil)
let textColor = CGColor(colorSpace: colorSpace, components: [0.16, 0.125, 0.094, 1.0])!
let attrs: [CFString: Any] = [
    kCTFontAttributeName: font,
    kCTForegroundColorAttributeName: textColor,
]
let attrString = CFAttributedStringCreate(kCFAllocatorDefault, "清" as CFString, attrs as CFDictionary)!
let line = CTLineCreateWithAttributedString(attrString)
let glyphBounds = CTLineGetBoundsWithOptions(line, .useOpticalBounds)
let drawX = 232 + (276 - glyphBounds.width) / 2 - glyphBounds.origin.x
let drawY = 274 + (476 - glyphBounds.height) / 2 - glyphBounds.origin.y
ctx.textMatrix = .identity
ctx.textPosition = CGPoint(x: drawX, y: drawY)
CTLineDraw(line, ctx)

guard let cgImage = ctx.makeImage() else {
    fputs("Failed to render CGImage\n", stderr)
    exit(1)
}

try FileManager.default.createDirectory(at: outURL.deletingLastPathComponent(), withIntermediateDirectories: true)
guard let destination = CGImageDestinationCreateWithURL(
    outURL as CFURL,
    UTType.png.identifier as CFString,
    1,
    nil
) else {
    fputs("Failed to create PNG image destination\n", stderr)
    exit(1)
}
CGImageDestinationAddImage(destination, cgImage, nil)
guard CGImageDestinationFinalize(destination) else {
    fputs("Failed to write PNG file\n", stderr)
    exit(1)
}
print("Generated AppIcon at \(outputPath)")
