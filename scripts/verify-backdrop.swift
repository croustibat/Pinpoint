import AppKit
import Foundation

// Checks the styled export ("Save image…" / "Copy image" with a backdrop)
// against the real `Exporter`: no backdrop changes nothing, a backdrop pads by
// whole pixels, keeps the capture intact and rounds its corners. Also checks
// that a solid bar always covers a blur, whichever was drawn last.
//
//   scripts/verify-backdrop.sh

@main
struct VerifyBackdrop {

    static var failures = 0

    static func check(_ condition: Bool, _ message: String) {
        print(condition ? "  ✓ \(message)" : "  ✗ \(message)")
        if !condition { failures += 1 }
    }

    /// A solid red capture, `width`×`height` pixels.
    static func capture(width: Int, height: Int) -> NSImage {
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height,
                                   bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                   colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSColor.red.setFill()
        NSRect(x: 0, y: 0, width: width, height: height).fill()
        NSGraphicsContext.restoreGraphicsState()
        let image = NSImage(size: NSSize(width: width, height: height))
        image.addRepresentation(rep)
        return image
    }

    static func render(_ base: NSImage, _ backdrop: Backdrop,
                       corners: Double = Backdrop.defaultCorners) -> NSBitmapImageRep {
        let png = Exporter.renderPNG(base: base, pins: [], shapes: [], context: "", style: .disc,
                                     includeLegend: false, backdrop: backdrop, corners: corners, maxDimension: nil)!
        return NSBitmapImageRep(data: png.data)!
    }

    static func isRed(_ color: NSColor?) -> Bool {
        // Read in the PNG's own RGB space: converting to sRGB shifts a pure red.
        guard let c = color else { return false }
        return c.redComponent > 0.9 && c.greenComponent < 0.1 && c.blueComponent < 0.1
    }

    static func main() {
        let base = capture(width: 400, height: 300)

        print("No backdrop")
        let plain = render(base, .none)
        check(plain.pixelsWide == 400 && plain.pixelsHigh == 300, "size unchanged (\(plain.pixelsWide)×\(plain.pixelsHigh))")

        print("Ocean backdrop")
        let styled = render(base, .ocean)
        let pad = 28 // round(400 × 0.07)
        check(styled.pixelsWide == 400 + pad * 2 && styled.pixelsHigh == 300 + pad * 2,
              "padded by \(pad) px each side (\(styled.pixelsWide)×\(styled.pixelsHigh))")
        let corner = styled.colorAt(x: 0, y: 0)
        check(corner?.alphaComponent == 1 && !isRed(corner), "corner is opaque backdrop")
        check(isRed(styled.colorAt(x: pad + 200, y: pad + 150)), "capture centre untouched")
        check(isRed(styled.colorAt(x: pad + 10, y: pad + 10)), "capture edge inside the corner arc kept")
        check(!isRed(styled.colorAt(x: pad, y: pad)), "capture's top-left pixel rounded off")

        print("Corners")
        let square = render(base, .ocean, corners: 0)
        check(isRed(square.colorAt(x: pad, y: pad)) && isRed(square.colorAt(x: pad + 399, y: pad + 299)),
              "none: the capture keeps its corner pixels")
        let round = render(base, .ocean, corners: Backdrop.maxCorners)
        // Radius 24: (6, 6) is outside the arc, where the default radius 6 keeps it.
        check(!isRed(round.colorAt(x: pad + 6, y: pad + 6)) && isRed(styled.colorAt(x: pad + 6, y: pad + 6)),
              "maximum: rounds more than the default")
        check(round.pixelsWide == styled.pixelsWide && round.pixelsHigh == styled.pixelsHigh,
              "the image keeps its size")

        print("Every backdrop")
        for backdrop in Backdrop.allCases where backdrop != .none {
            let corners = render(base, backdrop)
            check(corners.colorAt(x: 0, y: 0)?.alphaComponent == 1
                  && corners.colorAt(x: 455, y: 355)?.alphaComponent == 1, "\(backdrop.rawValue) fills the canvas")
        }

        print("Blur and solid bar")
        let bar = Markup(kind: .redaction, start: CGPoint(x: 0.2, y: 0.2), end: CGPoint(x: 0.6, y: 0.8))
        var blur = bar
        blur.blurred = true
        let blurOnly = Exporter.annotatedImage(base: base, pins: [], shapes: [blur], style: .disc)
        let both = Exporter.annotatedImage(base: base, pins: [], shapes: [bar, blur], style: .disc)
        func centre(_ image: NSImage) -> NSColor? {
            (image.representations.first as? NSBitmapImageRep)?.colorAt(x: 160, y: 150)
        }
        check(isRed(centre(blurOnly)), "a blur of a flat area keeps its colour")
        check(!isRed(centre(both)), "the bar stays on top of a blur drawn after it")

        print("")
        if failures == 0 {
            print("✅ every check passed")
        } else {
            print("❌ \(failures) check(s) failed")
            exit(1)
        }
    }
}
