#!/bin/bash
# Generates Resources/AppIcon.icns: a white waveform on a charcoal-to-black gradient square,
# rendered headless with AppKit and packed with sips + iconutil.
# Keep the gradient in sync with BrandMark.badge(). Usage: bash scripts/make_icon.sh
set -euo pipefail
cd "$(dirname "$0")/.."
ROOT="$PWD"
TMP="$(mktemp -d)"
PNG="$TMP/icon_1024.png"
SWIFT="$TMP/draw.swift"

cat > "$SWIFT" <<'SWIFTEOF'
import AppKit

let size = 1024
guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { exit(1) }
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
let ctx = NSGraphicsContext.current!.cgContext

let S = CGFloat(size)
let rect = NSRect(x: 0, y: 0, width: S, height: S)
let radius: CGFloat = S * 0.225
NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).addClip()

// Diagonal gradient from charcoal (top-left) to near-black (bottom-right).
// Keep in sync with BrandMark.badge().
let colors = [NSColor(srgbRed: 0.20, green: 0.20, blue: 0.24, alpha: 1).cgColor,
              NSColor(srgbRed: 0.02, green: 0.02, blue: 0.03, alpha: 1).cgColor] as CFArray
let grad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1])!
ctx.drawLinearGradient(grad, start: CGPoint(x: 0, y: S), end: CGPoint(x: S, y: 0), options: [])

// A sine wave whose amplitude swells in the middle and tapers to zero at the ends,
// with a fainter echo behind it.
func wavePath(amp: CGFloat, phase: Double, cycles: Double) -> NSBezierPath {
    let p = NSBezierPath()
    let left = S * 0.16, right = S * 0.84, midY = S * 0.5
    let steps = 160
    for i in 0...steps {
        let t = Double(i) / Double(steps)
        let x = left + (right - left) * CGFloat(t)
        let envelope = sin(Double.pi * t)                       // 0 at ends, 1 in the middle
        let wave = sin(t * cycles * 2 * Double.pi + phase)
        let y = midY + CGFloat(wave * envelope) * amp
        if i == 0 { p.move(to: NSPoint(x: x, y: y)) } else { p.line(to: NSPoint(x: x, y: y)) }
    }
    p.lineCapStyle = .round
    p.lineJoinStyle = .round
    return p
}

// Fainter echo wave behind.
NSColor(white: 1, alpha: 0.45).setStroke()
let echo = wavePath(amp: S * 0.095, phase: Double.pi, cycles: 2.0)
echo.lineWidth = S * 0.032
echo.stroke()

// Bold main wave.
NSColor.white.setStroke()
let main = wavePath(amp: S * 0.150, phase: 0, cycles: 2.0)
main.lineWidth = S * 0.058
main.stroke()

NSGraphicsContext.restoreGraphicsState()
guard let png = rep.representation(using: .png, properties: [:]) else { exit(1) }
try! png.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
SWIFTEOF

echo "› rendering 1024px icon"
swift "$SWIFT" "$PNG"

echo "› building iconset"
ICONSET="$TMP/AppIcon.iconset"
mkdir -p "$ICONSET"
for s in 16 32 64 128 256 512 1024; do
  sips -z "$s" "$s" "$PNG" --out "$ICONSET/icon_${s}x${s}.png" >/dev/null
done
# Retina (@2x) variants use Apple's naming.
cp "$ICONSET/icon_32x32.png"   "$ICONSET/icon_16x16@2x.png"
cp "$ICONSET/icon_64x64.png"   "$ICONSET/icon_32x32@2x.png"
cp "$ICONSET/icon_256x256.png" "$ICONSET/icon_128x128@2x.png"
cp "$ICONSET/icon_512x512.png" "$ICONSET/icon_256x256@2x.png"
cp "$ICONSET/icon_1024x1024.png" "$ICONSET/icon_512x512@2x.png"
rm -f "$ICONSET/icon_64x64.png" "$ICONSET/icon_1024x1024.png"

echo "› packing AppIcon.icns"
mkdir -p "$ROOT/Resources"
iconutil -c icns "$ICONSET" -o "$ROOT/Resources/AppIcon.icns"
rm -rf "$TMP"
echo "✓ Resources/AppIcon.icns ($(du -h "$ROOT/Resources/AppIcon.icns" | cut -f1))"
