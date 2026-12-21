// JustDive — Copyright (c) 2026 Harsh Vardhan. MIT License (see LICENSE).
//
// Turns a folder of PNG frames into a looping GIF (used for the README demo).
// usage: swift scripts/make-gif.swift <frames-dir> <out.gif> [width=600] [delay=0.2]

import Foundation
import ImageIO
import CoreGraphics
import UniformTypeIdentifiers

let args = CommandLine.arguments
guard args.count >= 3 else {
    FileHandle.standardError.write("usage: make-gif.swift <frames-dir> <out.gif> [width] [delay]\n".data(using: .utf8)!)
    exit(2)
}
let dir = URL(fileURLWithPath: args[1])
let out = URL(fileURLWithPath: args[2])
let width = args.count > 3 ? Int(args[3]) ?? 600 : 600
let delay = args.count > 4 ? Double(args[4]) ?? 0.2 : 0.2

let files = try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
    .filter { $0.pathExtension.lowercased() == "png" }
    .sorted { $0.lastPathComponent < $1.lastPathComponent }
guard !files.isEmpty else { print("no frames in \(dir.path)"); exit(1) }

guard let dest = CGImageDestinationCreateWithURL(out as CFURL, UTType.gif.identifier as CFString, files.count, nil) else {
    print("cannot create \(out.path)"); exit(1)
}
CGImageDestinationSetProperties(dest, [
    kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]
] as CFDictionary)

let frameProps = [
    kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: delay,
                                    kCGImagePropertyGIFUnclampedDelayTime: delay]
] as CFDictionary

for file in files {
    guard let src = CGImageSourceCreateWithURL(file as CFURL, nil),
          let img = CGImageSourceCreateImageAtIndex(src, 0, nil) else { continue }
    let h = Int((Double(img.height) * Double(width) / Double(img.width)).rounded())
    guard let ctx = CGContext(data: nil, width: width, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                              space: CGColorSpaceCreateDeviceRGB(),
                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { continue }
    ctx.interpolationQuality = .high
    ctx.draw(img, in: CGRect(x: 0, y: 0, width: width, height: h))
    if let scaled = ctx.makeImage() { CGImageDestinationAddImage(dest, scaled, frameProps) }
}
guard CGImageDestinationFinalize(dest) else { print("failed to write gif"); exit(1) }
print("wrote \(out.path) (\(files.count) frames)")
