// Draws a picture of an invented signature (dark ink on white paper) for the screen tests.
// Run on a Mac by ios-tools/ci/qa.sh: swift tools/make-sample-photos.swift <outDir>
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

let outDir = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "sample-photos"
try? FileManager.default.createDirectory(atPath: outDir, withIntermediateDirectories: true)
let w = 1200, h = 600
let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                    space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
ctx.setStrokeColor(CGColor(red: 0.05, green: 0.05, blue: 0.1, alpha: 1))
ctx.setLineWidth(12)
ctx.setLineCap(.round)
ctx.setLineJoin(.round)
ctx.move(to: CGPoint(x: 200, y: 220))
ctx.addCurve(to: CGPoint(x: 420, y: 430), control1: CGPoint(x: 260, y: 520), control2: CGPoint(x: 400, y: 540))
ctx.addCurve(to: CGPoint(x: 480, y: 230), control1: CGPoint(x: 440, y: 300), control2: CGPoint(x: 380, y: 160))
ctx.addCurve(to: CGPoint(x: 700, y: 300), control1: CGPoint(x: 560, y: 300), control2: CGPoint(x: 600, y: 400))
ctx.addCurve(to: CGPoint(x: 1000, y: 330), control1: CGPoint(x: 780, y: 180), control2: CGPoint(x: 900, y: 420))
ctx.strokePath()
let file = URL(fileURLWithPath: outDir).appendingPathComponent("signature.jpg")
let out = CGImageDestinationCreateWithURL(file as CFURL, UTType.jpeg.identifier as CFString, 1, nil)!
CGImageDestinationAddImage(out, ctx.makeImage()!, [kCGImageDestinationLossyCompressionQuality: 0.9] as CFDictionary)
CGImageDestinationFinalize(out)
