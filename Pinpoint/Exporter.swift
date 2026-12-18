import AppKit
import CoreImage

enum Exporter {
    /// Renders the base capture with markups (redactions, arrows, rectangles)
    /// and numbered pins drawn on top, at full image resolution. Markups are
    /// drawn first so numbered pins stay legible above them, and redactions
    /// first among those — `inDrawOrder`, the same order the editor previews.
    static func annotatedImage(base: NSImage, pins: [Pin], shapes: [Markup], style: PinStyle) -> NSImage {
        let size = base.size
        return drawn(size: size, matching: base) {
            base.draw(in: NSRect(origin: .zero, size: size),
                      from: .zero, operation: .copy, fraction: 1.0)

            // Drawn at 1:1 into the image's own pixel grid, so the metrics need
            // no scaling here. `EditorView` builds the same metrics with the
            // canvas' scale factor, which is what makes the preview WYSIWYG.
            let metrics = MarkupMetrics(imageWidth: size.width)
            for shape in shapes.inDrawOrder {
                // A blur that can't be computed falls through to the solid bar.
                if shape.isRedaction, shape.blurred, let blur = blurred(shape.rect, of: base) {
                    drawBlur(blur, in: imageRect(shape.rect, in: size))
                } else {
                    drawMarkup(shape, in: size, metrics: metrics)
                }
            }

            for pin in pins {
                // Pin position is the marked point (top-left origin); NSImage
                // drawing is bottom-left, so flip y.
                let anchor = CGPoint(
                    x: pin.position.x * size.width,
                    y: (1 - pin.position.y) * size.height
                )
                // Keep the badge fully inside the image when the point is near an
                // edge; the exact point is still carried by the % in the text.
                let drawAnchor = clampedMarkerAnchor(anchor, metrics: metrics, style: style, in: size)
                drawMarker(number: pin.number, anchor: drawAnchor, metrics: metrics, style: style)
            }
        }
    }

    /// Renders `body` into a bitmap of exactly `size` pixels — one drawing unit
    /// per pixel — and hands it back as an `NSImage` whose `size` therefore
    /// equals its own pixel dimensions.
    ///
    /// Deliberately not `NSImage.lockFocus()` (#76). That borrows the backing
    /// scale of the deepest attached screen, so the very same annotations came
    /// out at 2× the requested size on a Retina Mac and 1× on a headless build
    /// machine — and nothing downstream was told. Captures are already stored at
    /// native pixel resolution (`NSImage(cgImage:size:)` with the pixel
    /// dimensions), so that 2× was an upscale of pixels we already had: it
    /// doubled every exported file for no extra detail, while making the
    /// dimensions in `buildText`'s header and every `px` coordinate under it
    /// describe a grid half the size of the image they shipped with. An agent
    /// acting on those numbers landed at a quarter of the intended point.
    ///
    /// The comment in `annotatedImage` already promised "1:1 into the image's
    /// own pixel grid"; this is what makes it true.
    private static func drawn(size: CGSize, matching source: NSImage?, _ body: () -> Void) -> NSImage {
        let width = Int(size.width.rounded())
        let height = Int(size.height.rounded())
        guard width > 0, height > 0, let context = bitmapContext(width: width, height: height,
                                                                 matching: source) else {
            return NSImage(size: size)
        }

        NSGraphicsContext.saveGraphicsState()
        // `flipped: false` keeps the bottom-left origin every drawing routine
        // below already assumes, exactly as `lockFocus()` did.
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        NSGraphicsContext.current?.imageInterpolation = .high
        body()
        NSGraphicsContext.restoreGraphicsState()

        guard let cgImage = context.makeImage() else { return NSImage(size: size) }
        let rep = NSBitmapImageRep(cgImage: cgImage)
        rep.size = NSSize(width: width, height: height)
        let image = NSImage(size: rep.size)
        image.addRepresentation(rep)
        return image
    }

    /// An 8-bit RGBA context of exactly `width`×`height` pixels, in the colour
    /// space of `source` when that is an RGB one.
    ///
    /// Keeping the capture's own space matters for "Save image…", which writes a
    /// file a human then looks at: forcing a generic space would quietly
    /// desaturate a wide-gamut screenshot. Read off the backing `CGImage` rather
    /// than off a representation, because the two kinds of image that reach here
    /// are backed differently — a capture comes from `NSImage(cgImage:size:)`,
    /// a Shelf file from an `NSBitmapImageRep` — and only the `CGImage` answers
    /// for both. Anything that isn't RGB (grey, CMYK) can't back this pixel
    /// format, so those fall back to sRGB.
    private static func bitmapContext(width: Int, height: Int, matching source: NSImage?) -> CGContext? {
        let sourceSpace = source?.cgImage(forProposedRect: nil, context: nil, hints: nil)?.colorSpace
        let space = (sourceSpace?.model == .rgb ? sourceSpace : nil) ?? CGColorSpace(name: CGColorSpace.sRGB)
        guard let space else { return nil }
        return CGContext(data: nil, width: width, height: height,
                         bitsPerComponent: 8, bytesPerRow: 0, space: space,
                         bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    }

    private static func drawMarkup(_ shape: Markup, in size: CGSize, metrics: MarkupMetrics) {
        NSColor.pinpointVermillon.setStroke()
        let lineWidth = metrics.lineWidth

        // Normalized (top-left origin) → image space (bottom-left origin).
        func px(_ p: CGPoint) -> CGPoint {
            CGPoint(x: p.x * size.width, y: (1 - p.y) * size.height)
        }

        switch shape.kind {
        case .rectangle:
            let rect = imageRect(shape.rect, in: size)
            let path = NSBezierPath(roundedRect: rect,
                                    xRadius: metrics.cornerRadius, yRadius: metrics.cornerRadius)
            path.lineWidth = lineWidth
            path.stroke()

        case .redaction:
            drawRedaction(imageRect(shape.rect, in: size), lineWidth: lineWidth)

        case .arrow:
            let start = px(shape.start)
            let end = px(shape.end)
            let path = NSBezierPath()
            path.lineWidth = lineWidth
            path.lineCapStyle = .round
            path.lineJoinStyle = .round
            path.move(to: start)
            path.line(to: end)

            let angle = atan2(end.y - start.y, end.x - start.x)
            let headLength = metrics.arrowHeadLength
            let spread = MarkupMetrics.arrowHeadSpread

            let leftAngle = angle - spread
            let rightAngle = angle + spread
            let left = CGPoint(x: end.x - headLength * cos(leftAngle),
                               y: end.y - headLength * sin(leftAngle))
            let right = CGPoint(x: end.x - headLength * cos(rightAngle),
                                y: end.y - headLength * sin(rightAngle))
            path.move(to: end)
            path.line(to: left)
            path.move(to: end)
            path.line(to: right)
            path.stroke()
        }
    }

    /// A normalized rect (top-left origin) in the image's own drawing space
    /// (bottom-left origin).
    private static func imageRect(_ rect: CGRect, in size: CGSize) -> NSRect {
        NSRect(
            x: rect.minX * size.width,
            y: (1 - rect.maxY) * size.height,
            width: rect.width * size.width,
            height: rect.height * size.height
        )
    }

    /// Paints out a redacted region: an opaque bar, then a vermillon border
    /// drawn *inside* it so the annotation reads as one of Pinpoint's own
    /// without ever narrowing what it covers.
    ///
    /// Three details carry the guarantee, and none of them is cosmetic:
    ///
    /// - `.copy` rather than the default source-over, so the pixels underneath
    ///   are **replaced** and not blended with. A colour that ever picked up an
    ///   alpha below 1 would otherwise turn the bar into a tint.
    /// - `integral`, which rounds the rect *outwards* to whole units. A bar on
    ///   fractional bounds leaves a partially covered row of pixels along each
    ///   edge — a sliver of the original image, and a sliver of a character is
    ///   sometimes a whole character.
    /// - antialiasing off while filling, for the same reason: a smoothed edge
    ///   is a blended edge.
    ///
    /// Square corners, not the rounded ones a rectangle markup gets: a rounded
    /// corner would leave the four corners of the region the user dragged
    /// showing.
    private static func drawRedaction(_ rect: NSRect, lineWidth: CGFloat) {
        guard rect.width > 0, rect.height > 0 else { return }
        let context = NSGraphicsContext.current
        let wasAntialiasing = context?.shouldAntialias ?? true
        context?.shouldAntialias = false
        NSColor.pinpointRedaction.setFill()
        rect.integral.fill(using: .copy)
        context?.shouldAntialias = wasAntialiasing

        // Inset by half the stroke width so the whole border sits inside the
        // bar; a centred stroke would spill outside the area the user drew.
        // Skipped on a bar too thin to hold one, where it would invert.
        let inset = rect.insetBy(dx: lineWidth / 2, dy: lineWidth / 2)
        guard inset.width > 0, inset.height > 0 else { return }
        NSColor.pinpointVermillon.setStroke()
        let border = NSBezierPath(rect: inset)
        border.lineWidth = lineWidth
        border.stroke()
    }

    /// The pixels of `image` under a normalized rect (top-left origin), averaged
    /// down to a handful of cells, then smoothed. The result is small and meant
    /// to be stretched back over the region, by the export and by the editor's
    /// preview alike.
    ///
    /// The averaging is what hides: the detail is thrown away before the
    /// Gaussian runs, so there is nothing left to deconvolve. The Gaussian only
    /// makes it look like a blur instead of a grid. Cells are sized in capture
    /// pixels, since that is what text is sized in: a third of the region's
    /// short side makes one line of text illegible at any size, and the cap
    /// keeps a large area looking blurred rather than flat.
    ///
    /// Still weaker than the solid bar — averages of a short, guessable string
    /// can be matched against candidates — which is why both exist.
    static func blurred(_ rect: CGRect, of image: NSImage) -> CGImage? {
        guard let source = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        let full = CGSize(width: source.width, height: source.height)
        let pixels = CGRect(x: rect.minX * full.width, y: rect.minY * full.height,
                            width: rect.width * full.width, height: rect.height * full.height)
            .integral.intersection(CGRect(origin: .zero, size: full))
        guard !pixels.isEmpty, let region = source.cropping(to: pixels) else { return nil }

        let cell = min(max(min(pixels.width, pixels.height) / 3, 24), 40)
        let width = max(1, Int((pixels.width / cell).rounded()))
        let height = max(1, Int((pixels.height / cell).rounded()))
        guard let context = bitmapContext(width: width, height: height, matching: image) else { return nil }
        context.interpolationQuality = .high
        context.draw(region, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let cells = context.makeImage(), let space = context.colorSpace else { return nil }

        // Clamped so the edges blur into themselves, not into transparency.
        let zoom: CGFloat = 8
        let smooth = CIImage(cgImage: cells).clampedToExtent()
            .transformed(by: CGAffineTransform(scaleX: zoom, y: zoom))
            .applyingGaussianBlur(sigma: zoom * 0.6)
        return blurContext.createCGImage(smooth, from: CGRect(x: 0, y: 0, width: CGFloat(width) * zoom,
                                                              height: CGFloat(height) * zoom),
                                         format: .RGBA8, colorSpace: space)
    }

    /// Kept around: creating one per blur would cost more than the blur.
    private static let blurContext = CIContext()

    /// Lays a blur over its region. `.copy`, `integral` and no antialiasing for
    /// the reasons given on `drawRedaction`: the original pixels are replaced,
    /// never blended with.
    private static func drawBlur(_ blur: CGImage, in rect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        context.saveGState()
        context.setBlendMode(.copy)
        context.setShouldAntialias(false)
        context.interpolationQuality = .high
        context.draw(blur, in: rect.integral)
        context.restoreGState()
    }

    /// Shifts `anchor` so the marker's badge stays fully within `size` (image
    /// space, y up). For the pointer the tip is at the anchor and the head sits
    /// above it (+y); disc/outline are centred on the anchor. Mirrors the
    /// clamping done on screen in `EditorView` so export and editor agree.
    private static func clampedMarkerAnchor(_ anchor: CGPoint, metrics: MarkupMetrics, style: PinStyle, in size: CGSize) -> CGPoint {
        let side = metrics.badgeHalfSide  // half-width incl. ring
        let x = clamp(anchor.x, side, size.width - side)
        switch style {
        case .disc, .outline:
            return CGPoint(x: x, y: clamp(anchor.y, side, size.height - side))
        case .pointer:
            // The head reaches anchor.y + pointerHeight upward; the tip is the low point.
            return CGPoint(x: x, y: clamp(anchor.y, 0, size.height - metrics.pointerHeight))
        }
    }

    private static func clamp(_ v: CGFloat, _ lo: CGFloat, _ hi: CGFloat) -> CGFloat {
        max(lo, min(v, max(lo, hi)))
    }

    /// Draws a numbered marker at `anchor` (image space) in the chosen style.
    /// `anchor` is the marker centre for disc/outline and the tip for pointer —
    /// matching the on-screen `PinMarker` so the export looks identical.
    private static func drawMarker(number: Int, anchor: CGPoint, metrics: MarkupMetrics, style: PinStyle) {
        let vermillon = NSColor.pinpointVermillon
        let radius = metrics.pinRadius
        let ringWidth = metrics.ringWidth

        switch style {
        case .disc:
            let rect = NSRect(x: anchor.x - radius, y: anchor.y - radius, width: radius * 2, height: radius * 2)
            vermillon.setFill()
            let circle = NSBezierPath(ovalIn: rect)
            circle.fill()
            NSColor.white.setStroke()
            circle.lineWidth = ringWidth
            circle.stroke()
            drawNumber(number, center: anchor, fontSize: metrics.numberFontSize, color: .white)

        case .outline:
            let rect = NSRect(x: anchor.x - radius, y: anchor.y - radius, width: radius * 2, height: radius * 2)
            let collar = NSBezierPath(ovalIn: rect)
            NSColor.white.setStroke()
            collar.lineWidth = ringWidth * 1.7
            collar.stroke()
            let ring = NSBezierPath(ovalIn: rect)
            vermillon.setStroke()
            ring.lineWidth = ringWidth
            ring.stroke()
            drawNumber(number, center: anchor, fontSize: metrics.numberFontSize, color: vermillon)

        case .pointer:
            // Tip at the anchor; head above it (image space y grows upward).
            let headCenter = CGPoint(x: anchor.x, y: anchor.y + metrics.pointerHeadOffset)
            let baseY = headCenter.y - radius * 0.55
            let halfWidth = radius * 0.7

            let stem = NSBezierPath()
            stem.move(to: CGPoint(x: headCenter.x - halfWidth, y: baseY))
            stem.line(to: anchor)
            stem.line(to: CGPoint(x: headCenter.x + halfWidth, y: baseY))
            stem.close()
            vermillon.setFill()
            stem.fill()

            let headRect = NSRect(x: headCenter.x - radius, y: headCenter.y - radius, width: radius * 2, height: radius * 2)
            let head = NSBezierPath(ovalIn: headRect)
            vermillon.setFill()
            head.fill()
            NSColor.white.setStroke()
            head.lineWidth = ringWidth
            head.stroke()
            drawNumber(number, center: headCenter, fontSize: metrics.numberFontSize, color: .white)
        }
    }

    private static func drawNumber(_ number: Int, center: CGPoint, fontSize: CGFloat, color: NSColor) {
        let label = "\(number)" as NSString
        let font = NSFont.systemFont(ofSize: fontSize, weight: .bold)
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: color
        ]
        let textSize = label.size(withAttributes: attrs)
        let textRect = NSRect(
            x: center.x - textSize.width / 2,
            y: center.y - textSize.height / 2,
            width: textSize.width,
            height: textSize.height
        )
        label.draw(in: textRect, withAttributes: attrs)
    }

    /// Builds the agent-ready text block referencing each annotation.
    ///
    /// Markdown-structured so an AI agent can parse it: image dimensions, then
    /// one line per numbered marker and one per shape (arrow/rectangle), each
    /// with a stable ID and its position both in pixels and in percent of the
    /// image (top-left origin), so the agent can locate every annotation
    /// without reading the pixels — then the user's instructions in their own
    /// section.
    static func buildText(pins: [Pin], shapes: [Markup] = [], context: String, imageSize: CGSize,
                          preset: TaskPreset = .raw, accessibility: AXSnapshot? = nil) -> String {
        let width = Int(imageSize.width.rounded())
        let height = Int(imageSize.height.rounded())
        let orderedPins = pins.sorted { $0.number < $1.number }

        var lines: [String] = []
        // POSIX locale so the dimensions stay raw digits: the user's locale would
        // group them ("2 560×1 440"), which is noise for the agent reading this.
        lines.append(String(localized: "export.header",
                            defaultValue: "# Annotated capture — \(width)×\(height) px",
                            locale: Locale(identifier: "en_US_POSIX")))
        lines.append("")

        if orderedPins.isEmpty {
            lines.append(String(localized: "An image is attached (no markers placed)."))
        } else {
            lines.append(String(localized: "An image is attached. Numbered (ringed) badges point to specific elements."))
        }
        if !orderedPins.isEmpty || !shapes.isEmpty {
            lines.append(String(localized: "export.coordinates", defaultValue: "Positions are given in pixels from the top-left corner (0, 0), then as a percentage of the image size."))
        }

        // What the user painted over (#50). Every accessibility lookup below
        // goes through it: the bar hides the pixels, and this hides the text
        // that describes the very same pixels — the leak this feature would
        // otherwise open, since a marker dropped on a hidden token would carry
        // the token's label and value into this file.
        let mask = RedactionMask(shapes)

        // Kept only when at least one marker actually resolves to an element:
        // an empty snapshot must not print a legend promising details that never
        // come, and must leave the text byte-identical to what it was before.
        let snapshot = accessibility.flatMap { candidate in
            orderedPins.contains {
                candidate.element(atNormalized: $0.position, hiddenBy: mask) != nil
            } ? candidate : nil
        }

        if !orderedPins.isEmpty {
            lines.append("")
            lines.append("## " + String(localized: "Markers"))
            lines.append(String(localized: "export.markers.legend", defaultValue: "M1, M2… are the numbers drawn on the image; the code in brackets is a stable ID for that marker."))
            if snapshot != nil {
                lines.append(String(localized: "export.markers.accessibility.legend", defaultValue: "“UI” lines name the interface element found under the marker in the macOS accessibility tree at capture time — its role, its label, the app owning it, and its box in this image. “Path” is the chain of containers around it."))
            }
            // Said once, and only when at least one marker actually carries a
            // read: a reader has to know that a quoted line came out of the
            // pixels rather than out of the user, and that a description may
            // have started as one. Same rule as the accessibility legend above —
            // no promise of details that never come.
            if orderedPins.contains(where: { $0.recognizedText(hiddenBy: mask) != nil }) {
                lines.append(String(localized: "export.markers.text.legend", defaultValue: "“Text” lines are what Pinpoint read in the pixels under the marker, on this Mac. A marker’s description may have been pre-filled from such a read and then edited by the user."))
            }
            lines.append("")
            for pin in orderedPins {
                let note = pin.note.trimmingCharacters(in: .whitespacesAndNewlines)
                let description = note.isEmpty ? String(localized: "(no description)") : note
                lines.append("- M\(pin.number) [\(pin.id.shortToken)] · \(description) — "
                             + "\(pixels(pin.position, in: imageSize)) px · \(percent(pin.position))")
                // The interface element the marker landed on, read from the
                // accessibility tree while the capture was taken (#55). Indented
                // under its marker so the association is positional and can't be
                // misread, and left out entirely when there's nothing to say.
                lines.append(contentsOf: accessibilityLines(for: pin.position, snapshot: snapshot,
                                                            mask: mask, imageSize: imageSize))
                lines.append(contentsOf: recognizedLines(for: pin, note: note, mask: mask))
            }
        }

        if !shapes.isEmpty {
            lines.append("")
            lines.append("## " + String(localized: "export.shapes.heading", defaultValue: "Shapes"))
            lines.append(String(localized: "export.shapes.legend", defaultValue: "Unnumbered outlines drawn on the image: rectangles are listed top-left → bottom-right, arrows tail → tip, followed by the size of their bounding box."))
            // Only when there is one, so a capture without redactions keeps the
            // text it had before. Says what a hidden area *is* — never what it
            // held — because an agent that doesn't know a region was painted
            // out would read the bar as part of the interface.
            if !mask.isEmpty {
                lines.append(String(localized: "export.shapes.redaction.legend", defaultValue: "A hidden area is a region the user painted over or blurred before sharing: what it held can’t be read in the image, and nothing was collected about what sat under it. Ask the user rather than guessing."))
            }
            // Said only when at least one shape actually carries a description
            // (#93) — same rule as every other legend line here: no promise of
            // details that never come. Without it the sentence sitting between
            // "Rectangle" and a pair of coordinates has no stated provenance,
            // and a reader weighing it has to guess whether Pinpoint wrote it.
            if shapes.contains(where: { $0.trimmedNote != nil }) {
                lines.append(String(localized: "export.shapes.note.legend", defaultValue: "The sentence between a shape’s kind and its coordinates is what the user wrote about that shape."))
            }
            lines.append("")
            for (index, shape) in shapes.enumerated() {
                let box = shape.rect
                let from: CGPoint, to: CGPoint
                switch shape.kind {
                case .rectangle, .redaction:
                    from = CGPoint(x: box.minX, y: box.minY)
                    to = CGPoint(x: box.maxX, y: box.maxY)
                case .arrow:
                    from = shape.start
                    to = shape.end
                }
                let boxWidth = Int((box.width * imageSize.width).rounded())
                let boxHeight = Int((box.height * imageSize.height).rounded())
                // The user's own words about this shape (#93), in the same slot
                // a marker's description occupies — right after the identifier,
                // before the geometry. Left out entirely when there is none, so
                // the export of a capture without descriptions stays exactly the
                // text it was before this field existed.
                let described = shape.trimmedNote.map { " · \($0)" } ?? ""
                lines.append("- S\(index + 1) [\(shape.id.shortToken)] · \(shape.label)\(described) — "
                             + "\(pixels(from, in: imageSize)) → \(pixels(to, in: imageSize)) px · "
                             + "\(percent(from)) → \(percent(to)) · \(boxWidth)×\(boxHeight) px")
            }
        }

        // The task framing (#53) sits directly above the user's own words: the
        // two are read together, and an agent that has just been told how to
        // work should meet the specifics of *this* capture next. `.raw` adds
        // nothing, which is what keeps the default export byte-identical to
        // what it was before presets existed.
        if let guidance = preset.guidance {
            lines.append("")
            lines.append("## " + preset.heading)
            lines.append(guidance)
        }

        let ctx = context.trimmingCharacters(in: .whitespacesAndNewlines)
        if !ctx.isEmpty {
            lines.append("")
            lines.append("## " + String(localized: "Instructions"))
            lines.append(ctx)
        }
        return lines.joined(separator: "\n")
    }

    /// The two-or-three indented lines describing what sits under a marker, or
    /// nothing at all when the snapshot has no element there.
    ///
    /// Written for both readers at once: a human scanning the file sees a
    /// sentence, an agent sees `key: value` fields it can lift verbatim. The
    /// role stays in its raw accessibility spelling (`AXButton`) because that is
    /// the vocabulary shared with every inspector, and with the code that
    /// created the element in the first place.
    private static func accessibilityLines(for position: CGPoint, snapshot: AXSnapshot?,
                                           mask: RedactionMask, imageSize: CGSize) -> [String] {
        guard let snapshot,
              let resolved = snapshot.element(atNormalized: position, hiddenBy: mask) else { return [] }
        let element = resolved.element

        var facts: [String] = [element.summary]
        if let identifier = element.identifier, identifier != element.name {
            facts.append("id=\(identifier)")
        }
        if let subrole = element.subrole { facts.append("subrole=\(subrole)") }
        if let bundle = resolved.application.bundleIdentifier ?? resolved.application.name {
            facts.append(bundle)
        }
        facts.append(box(element.frame, snapshot: snapshot, imageSize: imageSize))
        if element.enabled == false { facts.append(String(localized: "export.ax.disabled", defaultValue: "disabled")) }

        // `UI:`, `Value:` and `Path:` stay in English like `M1` and `px`: they
        // are field names in a machine-read file, not prose. Only the sentences
        // a human might read are localized.
        var lines = ["  - UI: " + facts.joined(separator: " · ")]
        if let value = element.value {
            lines.append("  - Value: “\(value)”")
        } else if let redaction = element.redaction {
            lines.append("  - Value: " + redactionNote(redaction))
        }
        lines.append("  - Path: " + resolved.path)
        return lines
    }

    /// The line quoting what Pinpoint read in the pixels under a marker (#49),
    /// or nothing when there is nothing left to add.
    ///
    /// Two reasons it can come to nothing, and they are different reasons.
    ///
    /// **Nothing to add.** The marker's own description already *is* that text,
    /// which is the common case: an empty description is pre-filled from the
    /// read, so printing both would put the same string twice under one marker.
    /// That is not corroboration — it is one source counted twice, and an agent
    /// weighing "the label says X and the pixels say X" would be weighing a
    /// copy of itself. The legend above says descriptions may come from a read;
    /// this line exists for when the two have since diverged, which is exactly
    /// when both are worth having.
    ///
    /// **Nothing allowed.** `recognizedText(hiddenBy:)` refuses a marker on a
    /// redacted region and a read a bar touches.
    ///
    /// The accessibility overlap — a native app whose tree already names the
    /// very string the pixels show — is settled earlier, in the editor, so that
    /// `pin.recognized` is nil rather than filtered here: the pre-filled note
    /// has to make the same choice, and one arbitration in one place is the
    /// only way the note and the export can't disagree.
    private static func recognizedLines(for pin: Pin, note: String, mask: RedactionMask) -> [String] {
        guard let recognized = pin.recognizedText(hiddenBy: mask),
              note.caseInsensitiveCompare(recognized.text) != .orderedSame else { return [] }
        // `Text:` stays in English alongside `UI:`, `Value:` and `Path:`: these
        // are field names in a machine-read file, not prose.
        return ["  - Text: “\(recognized.text)”"]
    }

    /// An element's screen frame restated in the image's own pixel grid, so it
    /// lines up with every other coordinate in this file. Not clamped: a box
    /// reaching past the edges is an element that sticks out of the capture,
    /// which is worth knowing rather than hiding.
    private static func box(_ frame: CGRect, snapshot: AXSnapshot, imageSize: CGSize) -> String {
        let rect = snapshot.normalizedRect(for: frame)
        let x = Int((rect.minX * imageSize.width).rounded())
        let y = Int((rect.minY * imageSize.height).rounded())
        let width = Int((rect.width * imageSize.width).rounded())
        let height = Int((rect.height * imageSize.height).rounded())
        return "box (\(x), \(y)) \(width)×\(height) px"
    }

    /// Says plainly that a value exists and was withheld, rather than leaving a
    /// silent gap an agent might read as "the field was empty".
    private static func redactionNote(_ redaction: AXSnapshot.Redaction) -> String {
        switch redaction {
        case .secureField:
            return String(localized: "export.ax.value.secure",
                          defaultValue: "withheld (secure field — Pinpoint never reads it)")
        case .textFieldPolicy:
            return String(localized: "export.ax.value.policy",
                          defaultValue: "withheld (text field — enable “Include what is typed in fields” in Pinpoint’s settings)")
        case .userRedaction:
            return String(localized: "export.ax.value.redacted",
                          defaultValue: "withheld (the user painted over this element — its name and its contents were left out)")
        }
    }

    /// The same facts as `buildText`, in the versioned JSON contract (#52).
    ///
    /// Deliberately not a second schema. `FileHandoff.Document` is already the
    /// thing the file handoff writes, the thing #55 hung the accessibility data
    /// off, and the thing the CLI (#56) and the MCP server (#57) are being built
    /// against — a rival shape for the clipboard would have meant two formats to
    /// keep in step and a coin toss for whoever consumes them. This is that
    /// document, serialized; `directory` is nil because an export chosen from a
    /// save panel has no triplet around it to point at.
    ///
    /// Returns nil only if encoding fails, which for this document means a
    /// programming error rather than a runtime condition — callers fall back to
    /// the Markdown, since shipping no text at all would be worse.
    static func buildJSON(pins: [Pin], shapes: [Markup] = [], context: String, imageSize: CGSize,
                          style: PinStyle, preset: TaskPreset = .raw,
                          accessibility: AXSnapshot? = nil) -> String? {
        let document = FileHandoff.Document(pins: pins, shapes: shapes, context: context,
                                            imageSize: imageSize, directory: nil,
                                            style: style, preset: preset,
                                            accessibility: accessibility)
        guard let data = try? FileHandoff.encoder.encode(document) else { return nil }
        return String(decoding: data, as: UTF8.self)
    }

    /// The text half of an export, in whichever format the user asked for.
    /// Falls back to the Markdown when the JSON can't be produced.
    static func agentText(format: AgentTextFormat, pins: [Pin], shapes: [Markup], context: String,
                          imageSize: CGSize, style: PinStyle, preset: TaskPreset,
                          accessibility: AXSnapshot?) -> String {
        if format == .json,
           let json = buildJSON(pins: pins, shapes: shapes, context: context, imageSize: imageSize,
                                style: style, preset: preset, accessibility: accessibility) {
            return json
        }
        return buildText(pins: pins, shapes: shapes, context: context, imageSize: imageSize,
                         preset: preset, accessibility: accessibility)
    }

    /// `(1075, 259)` — a normalized point in the image's pixel grid, top-left origin.
    private static func pixels(_ point: CGPoint, in size: CGSize) -> String {
        "(\(Int((point.x * size.width).rounded())), \(Int((point.y * size.height).rounded())))"
    }

    /// `(42 %, 18 %)` — the same point as a share of the image's width and height.
    private static func percent(_ point: CGPoint) -> String {
        "(\(Int((point.x * 100).rounded())) %, \(Int((point.y * 100).rounded())) %)"
    }

    /// The image to share with an agent: the annotated capture, optionally with
    /// a legend strip below it (numbered pin descriptions + instructions) so a
    /// single paste carries everything — most chat UIs paste only the image and
    /// drop the clipboard text.
    static func exportImage(base: NSImage, pins: [Pin], shapes: [Markup], context: String,
                            style: PinStyle, includeLegend: Bool, preset: TaskPreset = .raw) -> NSImage {
        let annotated = annotatedImage(base: base, pins: pins, shapes: shapes, style: style)
        guard includeLegend, let legend = legendString(pins: pins, shapes: shapes, context: context,
                                                       preset: preset, width: annotated.size.width) else {
            return annotated
        }

        let width = annotated.size.width
        let pad = max(18, width * 0.022)
        let textWidth = width - pad * 2
        let textHeight = ceil(legend.boundingRect(
            with: NSSize(width: textWidth, height: .greatestFiniteMagnitude),
            options: legendDrawingOptions).height)
        // Rounded up to a whole pixel: the capture is laid on top of this strip,
        // and a fractional offset would resample it against the grid it is
        // already aligned to.
        let panelHeight = (textHeight + pad * 2).rounded(.up)
        let totalHeight = annotated.size.height + panelHeight

        return drawn(size: NSSize(width: width, height: totalHeight), matching: base) {
            // Capture on top (image space is bottom-left origin, so the panel sits
            // at the bottom and the capture above it).
            annotated.draw(in: NSRect(x: 0, y: panelHeight, width: width, height: annotated.size.height))
            NSColor.white.setFill()
            NSRect(x: 0, y: 0, width: width, height: panelHeight).fill()
            NSColor.black.withAlphaComponent(0.10).setFill()
            NSRect(x: 0, y: panelHeight - 1, width: width, height: 1).fill()
            // .usesLineFragmentOrigin fills from the top edge of the rect downwards.
            legend.draw(with: NSRect(x: pad, y: pad, width: textWidth, height: textHeight),
                        options: legendDrawingOptions)
        }
    }

    /// `image` set on `backdrop`: padded, corners rounded (see
    /// `Backdrop.cornersKey`), a soft shadow under it. Returns `image` untouched
    /// for `.none`. Padding is a whole number of
    /// pixels so the capture keeps its own pixel grid.
    static func styled(_ image: NSImage, on backdrop: Backdrop,
                       corners: Double = Backdrop.defaultCorners) -> NSImage {
        guard backdrop != .none else { return image }
        let longest = max(image.size.width, image.size.height)
        let pad = (longest * 0.07).rounded()
        let radius = (longest * corners).rounded()
        let canvas = NSSize(width: image.size.width + pad * 2, height: image.size.height + pad * 2)
        let frame = NSRect(x: pad, y: pad, width: image.size.width, height: image.size.height)

        return drawn(size: canvas, matching: image) {
            backdrop.draw(in: NSRect(origin: .zero, size: canvas))
            guard let cg = NSGraphicsContext.current?.cgContext else { return }
            cg.saveGState()
            cg.setShadow(offset: CGSize(width: 0, height: -pad * 0.15), blur: pad * 0.5,
                         color: NSColor.black.withAlphaComponent(0.35).cgColor)
            // A transparency layer so the shadow follows the clipped capture
            // instead of being clipped away with it.
            cg.beginTransparencyLayer(auxiliaryInfo: nil)
            cg.saveGState()
            NSBezierPath(roundedRect: frame, xRadius: radius, yRadius: radius).addClip()
            image.draw(in: frame)
            cg.restoreGState()
            cg.endTransparencyLayer()
            cg.restoreGState()
        }
    }

    /// How the legend is laid out — used to measure it *and* to draw it.
    ///
    /// One constant for both on purpose. They used to disagree: the height was
    /// measured with `.usesFontLeading` and the text drawn without it, which lays
    /// out taller lines, so the panel came out a few points short of its own
    /// contents and the last line of the user's instructions was cut off by the
    /// bottom edge of the image. Whichever option is chosen, it has to be the
    /// same one twice.
    private static let legendDrawingOptions: NSString.DrawingOptions = [.usesLineFragmentOrigin]

    /// The legend rendered into the exported image, or nil if there's nothing to
    /// show (no pins, no described shapes, no instructions and no task framing).
    ///
    /// Shapes appear here only once they carry a description (#93). The reason
    /// they have to appear at all is that `includeLegend` defaults to `true`,
    /// and in that mode `copyToPasteboard` puts the PNG on the pasteboard and
    /// nothing else — so anything left out of this strip never reaches the
    /// agent in the default configuration (#69). A shape with nothing written
    /// about it stays out: its outline is already on the image, and a line
    /// saying "Rectangle" and no more would be the caption repeating the
    /// picture.
    private static func legendString(pins: [Pin], shapes: [Markup], context: String,
                                     preset: TaskPreset, width: CGFloat) -> NSAttributedString? {
        let trimmedContext = context.trimmingCharacters(in: .whitespacesAndNewlines)
        let orderedPins = pins.sorted { $0.number < $1.number }
        let describedShapes = shapes.filter { $0.trimmedNote != nil }
        guard !orderedPins.isEmpty || !describedShapes.isEmpty
                || !trimmedContext.isEmpty || preset.guidance != nil else { return nil }

        let bodySize = max(15, width * 0.016)
        let body = NSFont.systemFont(ofSize: bodySize)
        let number = NSFont.systemFont(ofSize: bodySize, weight: .bold)
        let heading = NSFont.systemFont(ofSize: bodySize * 0.8, weight: .bold)
        let dark = NSColor(srgbRed: 0.114, green: 0.114, blue: 0.122, alpha: 1)
        let secondary = NSColor(srgbRed: 0.43, green: 0.43, blue: 0.45, alpha: 1)

        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = bodySize * 0.22
        paragraph.paragraphSpacing = bodySize * 0.35

        let result = NSMutableAttributedString()
        func add(_ text: String, _ font: NSFont, _ color: NSColor) {
            result.append(NSAttributedString(string: text, attributes: [
                .font: font, .foregroundColor: color, .paragraphStyle: paragraph
            ]))
        }

        // Every section but the first is preceded by a blank line. Tracked
        // rather than restated at each step: the conditions were already a
        // cascade of "is anything above me?", and a fourth section would have
        // made every later one wrong the day it was added.
        var needsSeparator = false
        func startSection(_ title: String) {
            if needsSeparator { add("\n", body, dark) }
            add(title + "\n", heading, secondary)
            needsSeparator = true
        }

        if !orderedPins.isEmpty {
            startSection(String(localized: "legend.markers", defaultValue: "MARKERS"))
            for pin in orderedPins {
                let note = pin.note.trimmingCharacters(in: .whitespacesAndNewlines)
                add("\(pin.number)", number, .pinpointVermillon)
                add("   \(note.isEmpty ? String(localized: "(no description)") : note)\n", body, dark)
            }
        }
        // What the user wrote about the arrows, rectangles and hidden areas
        // (#93). Named by kind rather than by the "S1"/"S2" codes `buildText`
        // uses: those codes are nowhere on the image, so printing them here
        // would invite a reader to look for labels that were never drawn.
        if !describedShapes.isEmpty {
            startSection(String(localized: "legend.shapes", defaultValue: "ANNOTATIONS"))
            for shape in describedShapes {
                add(shape.label, number, .pinpointVermillon)
                add("   \(shape.trimmedNote ?? "")\n", body, dark)
            }
        }
        // The task framing belongs here for the same reason the legend exists at
        // all (#41, #69): with it embedded, the clipboard carries the image and
        // nothing else, so anything left out of the strip never reaches the
        // agent. Same order as `buildText` — framing, then the user's own words.
        if let guidance = preset.guidance {
            startSection(preset.heading.uppercased(with: .current))
            add(guidance + "\n", body, dark)
        }
        if !trimmedContext.isEmpty {
            startSection(String(localized: "legend.instructions", defaultValue: "INSTRUCTIONS"))
            add(trimmedContext, body, dark)
        }
        return result
    }

    /// Longest-edge cap (pixels) for the image placed on the pasteboard. Captures
    /// are stored at native Retina resolution, which makes the full-size PNG too
    /// large to paste into some targets (Claude, GitHub). The agent doesn't need
    /// that detail — the text carries each marker's position — so the clipboard
    /// image is downscaled to fit, while "Save image…" keeps full resolution.
    static let clipboardMaxDimension: CGFloat = 2000

    /// A rendered export: the PNG bytes and the pixel grid they are in.
    ///
    /// The two travel together on purpose. Every coordinate Pinpoint writes —
    /// the dimensions in `buildText`'s header, each marker's `px`, every box in
    /// the JSON — is expressed in *this* grid, so a caller that gets the bytes
    /// without the size has to guess, and guessing is precisely what #76 was:
    /// the text quoted `base.size` while the file next to it was twice that,
    /// then capped to `clipboardMaxDimension`.
    struct RenderedPNG {
        let data: Data
        /// Actual pixel dimensions of `data`, after any downscale.
        let pixelSize: CGSize
    }

    /// PNG data for the annotated image (with legend when `includeLegend`, set
    /// on `backdrop`), optionally downscaled so its longest edge is at most
    /// `maxDimension` pixels. Pass `nil` for full native resolution.
    static func renderPNG(base: NSImage, pins: [Pin], shapes: [Markup], context: String,
                          style: PinStyle, includeLegend: Bool, preset: TaskPreset = .raw,
                          backdrop: Backdrop = .none, corners: Double = Backdrop.defaultCorners,
                          maxDimension: CGFloat?) -> RenderedPNG? {
        let image = styled(exportImage(base: base, pins: pins, shapes: shapes, context: context,
                                       style: style, includeLegend: includeLegend, preset: preset),
                           on: backdrop, corners: corners)
        guard let rep = bitmapRep(of: image) else { return nil }
        let output = maxDimension.flatMap { downscaled(rep, maxDimension: $0) } ?? rep
        guard let data = output.representation(using: .png, properties: [:]) else { return nil }
        return RenderedPNG(data: data,
                           pixelSize: CGSize(width: output.pixelsWide, height: output.pixelsHigh))
    }

    /// The bytes alone, for callers that already know the grid (the full-res
    /// "Save image…", which writes the file and nothing else).
    static func pngData(base: NSImage, pins: [Pin], shapes: [Markup], context: String,
                        style: PinStyle, includeLegend: Bool, preset: TaskPreset = .raw,
                        backdrop: Backdrop = .none, corners: Double = Backdrop.defaultCorners,
                        maxDimension: CGFloat?) -> Data? {
        renderPNG(base: base, pins: pins, shapes: shapes, context: context,
                  style: style, includeLegend: includeLegend, preset: preset,
                  backdrop: backdrop, corners: corners, maxDimension: maxDimension)?.data
    }

    /// The bitmap behind a rendered export. `drawn(size:matching:)` builds the
    /// image around a single `NSBitmapImageRep`, so this is normally a lookup;
    /// the TIFF round trip is only there for an image that came from elsewhere.
    private static func bitmapRep(of image: NSImage) -> NSBitmapImageRep? {
        if let rep = image.representations.compactMap({ $0 as? NSBitmapImageRep }).first {
            return rep
        }
        return image.tiffRepresentation.flatMap { NSBitmapImageRep(data: $0) }
    }

    /// Returns `rep` shrunk so its longest pixel edge is `maxDimension`, or `rep`
    /// itself when it already fits. Works in pixels so the cap is exact regardless
    /// of the drawing context's scale.
    private static func downscaled(_ rep: NSBitmapImageRep, maxDimension: CGFloat) -> NSBitmapImageRep? {
        let longest = CGFloat(max(rep.pixelsWide, rep.pixelsHigh))
        guard longest > maxDimension else { return rep }
        let factor = maxDimension / longest
        let width = Int((CGFloat(rep.pixelsWide) * factor).rounded())
        let height = Int((CGFloat(rep.pixelsHigh) * factor).rounded())
        guard let dst = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return rep }
        dst.size = NSSize(width: width, height: height)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: dst)
        NSGraphicsContext.current?.imageInterpolation = .high
        rep.draw(in: NSRect(x: 0, y: 0, width: width, height: height))
        NSGraphicsContext.restoreGraphicsState()
        return dst
    }

    /// Puts the (optionally legend-bearing) annotated PNG on the general
    /// pasteboard, downscaled to `clipboardMaxDimension` so it stays pasteable.
    ///
    /// When the legend is baked into the image the PNG is self-contained, so we
    /// deliberately leave the plain instruction text off the pasteboard: a
    /// terminal (e.g. Claude Code) pastes text and silently drops the image when
    /// both share a pasteboard item, so the bare string would hide the capture.
    /// Only when the legend is *not* embedded do we add the text, since then it
    /// is the sole carrier of the marker descriptions and instructions.
    /// Returns `false` when nothing reached the pasteboard — rendering failed or
    /// every write was rejected — so callers don't report a copy that never
    /// happened.
    @discardableResult
    static func copyToPasteboard(base: NSImage, pins: [Pin], shapes: [Markup], context: String,
                                 style: PinStyle, includeLegend: Bool,
                                 preset: TaskPreset = .raw, format: AgentTextFormat = .markdown,
                                 accessibility: AXSnapshot? = nil) -> Bool {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()

        var wrote = false
        // The grid the text below will describe. Seeded with the base size only
        // so a failed render still produces coherent (if imageless) text.
        var pixelSize = base.size
        if let png = renderPNG(base: base, pins: pins, shapes: shapes, context: context,
                               style: style, includeLegend: includeLegend, preset: preset,
                               maxDimension: clipboardMaxDimension) {
            pixelSize = png.pixelSize
            wrote = pasteboard.setData(png.data, forType: .png)
        }

        if !includeLegend {
            // Measured off the PNG that just went on the pasteboard, never off
            // `base.size` (#76). Two separate things moved that grid: the render
            // used to double it on a Retina Mac, and `clipboardMaxDimension`
            // still caps it — a 2560 px capture is pasted 2000 px wide. Quoting
            // the capture's own dimensions there put every `px` in this text
            // 1.28× (or 2.56×) off the pixels it names.
            let text = agentText(format: format, pins: pins, shapes: shapes, context: context,
                                 imageSize: pixelSize, style: style, preset: preset,
                                 accessibility: accessibility)
            // Written as `.string` and nothing else, even for JSON. A pasteboard
            // item advertising several types lets the receiver choose, and the
            // ones that matter here choose badly — a terminal already drops the
            // image the moment text shares the item (see above). One type, one
            // outcome.
            wrote = pasteboard.setString(text, forType: .string) || wrote
        }

        return wrote
    }
}
