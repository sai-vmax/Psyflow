import AppKit

/// The app's waveform mark, drawn in code so the menu bar, record button and badges can use it at
/// any size. Keep in sync with scripts/make_icon.sh.
enum BrandMark {
    /// Strokes the wave, with an optional echo, into `size`. The scale defaults suit the badge and
    /// record button; the menu bar passes thinner values and an even `cycles` to stay symmetric.
    private static func drawWave(in size: NSSize, color: NSColor, echo: Bool, cycles: Double,
                                 lwScale: CGFloat = 0.135, ampScale: CGFloat = 0.26, inset: CGFloat = 0.12) {
        let S = min(size.width, size.height)
        func wave(amp: CGFloat, phase: Double, lw: CGFloat, alpha: CGFloat) {
            let p = NSBezierPath()
            let left = size.width * inset, right = size.width * (1 - inset), midY = size.height * 0.5
            let steps = 200
            for i in 0...steps {
                let t = Double(i) / Double(steps)
                let x = left + (right - left) * CGFloat(t)
                let env = sin(Double.pi * t)                       // taper to 0 at the ends
                let y = midY + CGFloat(sin(t * cycles * 2 * Double.pi + phase) * env) * amp
                if i == 0 { p.move(to: NSPoint(x: x, y: y)) } else { p.line(to: NSPoint(x: x, y: y)) }
            }
            p.lineWidth = lw; p.lineCapStyle = .round; p.lineJoinStyle = .round
            color.withAlphaComponent(alpha).setStroke(); p.stroke()
        }
        if echo { wave(amp: S * ampScale * 0.63, phase: .pi, lw: S * lwScale * 0.55, alpha: 0.45) }
        wave(amp: S * ampScale, phase: 0, lw: S * lwScale, alpha: 1)
    }

    /// Template wave for the idle menu-bar item, so it follows the bar's light or dark tint.
    static func menuBar(width: CGFloat = 22, height: CGFloat = 16) -> NSImage {
        let img = NSImage(size: NSSize(width: width, height: height), flipped: false) { _ in
            drawWave(in: NSSize(width: width, height: height), color: .black, echo: false,
                     cycles: 2, lwScale: 0.085, ampScale: 0.20, inset: 0.08)
            return true
        }
        img.isTemplate = true
        img.accessibilityDescription = "Psyflow"
        return img
    }

    /// Non-template menu-bar wave with a fixed color. The menu bar recolors template images and
    /// ignores `contentTintColor`, so colored states need the color baked in.
    static func menuBarColored(_ color: NSColor, width: CGFloat = 22, height: CGFloat = 16) -> NSImage {
        let img = NSImage(size: NSSize(width: width, height: height), flipped: false) { _ in
            drawWave(in: NSSize(width: width, height: height), color: color, echo: false,
                     cycles: 2, lwScale: 0.085, ampScale: 0.20, inset: 0.08)   // same shape as menuBar()
            return true
        }
        img.isTemplate = false
        img.accessibilityDescription = "Psyflow"
        return img
    }

    /// White wave on a transparent background, used inside the Home record button.
    static func wave(size: CGFloat, color: NSColor = .white) -> NSImage {
        NSImage(size: NSSize(width: size, height: size * 0.7), flipped: false) { _ in
            drawWave(in: NSSize(width: size, height: size * 0.7), color: color, echo: true, cycles: 2)
            return true
        }
    }

    /// Small copy of the app icon for the About and onboarding views.
    static func badge(size: CGFloat) -> NSImage {
        NSImage(size: NSSize(width: size, height: size), flipped: false) { rect in
            NSBezierPath(roundedRect: rect, xRadius: size * 0.225, yRadius: size * 0.225).addClip()
            let colors = [NSColor(srgbRed: 0.20, green: 0.20, blue: 0.24, alpha: 1).cgColor,
                          NSColor(srgbRed: 0.02, green: 0.02, blue: 0.03, alpha: 1).cgColor] as CFArray
            if let grad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1]),
               let ctx = NSGraphicsContext.current?.cgContext {
                ctx.drawLinearGradient(grad, start: CGPoint(x: 0, y: size), end: CGPoint(x: size, y: 0), options: [])
            }
            drawWave(in: rect.size, color: .white, echo: true, cycles: 2)
            return true
        }
    }
}
