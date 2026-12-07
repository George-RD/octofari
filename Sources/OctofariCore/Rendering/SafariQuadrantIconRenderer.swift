import AppKit
import CoreGraphics
import Foundation

/// Renders the live 4-quadrant Safari-inspired Dock icon for Octofari.
///
/// Mirrors the native macOS Safari icon silhouette: a dark charcoal continuous squircle
/// framing a full-bleed circular compass dial split into four profile-colored quadrants,
/// ringed with crisp white radial tick marks and topped with the classic red-and-white
/// Safari compass needle.
///
/// Rendering is performed directly into an sRGB `CGContext` with exact pixel dimensions
/// so it is thread-safe, `Sendable`, and crisp from 16×16 up to 1024×1024.
public struct SafariQuadrantIconRenderer: DockIconRendering, Sendable {
    public init() {}

    public func renderIcon(state: DockIconState, size: CGSize) -> NSImage {
        let width = max(Int(round(size.width)), 1)
        let height = max(Int(round(size.height)), 1)
        let pixelSize = CGSize(width: width, height: height)

        guard let cgImage = renderCGImage(state: state, pixelSize: pixelSize) else {
            return NSImage(size: size)
        }

        let rep = NSBitmapImageRep(cgImage: cgImage)
        rep.size = size
        let image = NSImage(size: size)
        image.addRepresentation(rep)
        return image
    }

    /// Renders directly to a `CGImage` at exact pixel dimensions.
    public func renderCGImage(state: DockIconState, pixelSize: CGSize) -> CGImage? {
        let width = max(Int(round(pixelSize.width)), 1)
        let height = max(Int(round(pixelSize.height)), 1)
        let s = CGFloat(min(width, height))
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()

        guard let ctx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return nil
        }

        ctx.interpolationQuality = .high
        ctx.setAllowsAntialiasing(true)
        ctx.setShouldAntialias(true)

        // Center a square drawing frame inside the canvas.
        let canvasOriginX = (CGFloat(width) - s) * 0.5
        let canvasOriginY = (CGFloat(height) - s) * 0.5
        let canvasRect = CGRect(x: canvasOriginX, y: canvasOriginY, width: s, height: s)

        // macOS Dock icon grid: ~9.6% inset margin around the squircle body.
        let margin = s * 0.096
        let squircleRect = canvasRect.insetBy(dx: margin, dy: margin)
        let squirclePath = Self.continuousSquirclePath(in: squircleRect)
        let center = CGPoint(x: squircleRect.midX, y: squircleRect.midY)
        let dialRadius = squircleRect.width * 0.415

        // 1. Layer 2 (⌥) / Layer 3 (⌥⇧) outer aura ring around the squircle.
        if state.layer != .primary {
            drawLayerOuterRing(
                in: ctx,
                squircleRect: squircleRect,
                layer: state.layer,
                scale: s,
                colorSpace: colorSpace
            )
        }

        // 2. Ambient drop shadow + dark obsidian macOS squircle base.
        drawSquircleShadow(in: ctx, path: squirclePath, scale: s)
        drawDarkSquircleBase(
            in: ctx,
            squircleRect: squircleRect,
            squirclePath: squirclePath,
            scale: s,
            colorSpace: colorSpace
        )

        // 3. Soft recessed shadow under the circular compass dial.
        drawDialShadow(in: ctx, center: center, radius: dialRadius, scale: s)

        // 4. Four profile-colored quadrant wedges clipped cleanly inside the circular dial.
        drawCompassDialQuadrants(
            in: ctx,
            center: center,
            radius: dialRadius,
            state: state,
            scale: s,
            colorSpace: colorSpace
        )

        // 5. Crisp white radial Safari tick marks around the dial perimeter.
        drawDialTicks(
            in: ctx,
            center: center,
            radius: dialRadius,
            scale: s
        )

        // 6. Focused quadrant bright rim arc (unmistakable active indicator without clutter).
        drawFocusedQuadrantArcs(
            in: ctx,
            center: center,
            radius: dialRadius,
            state: state,
            scale: s
        )

        // 7. Classic full-span angled red & white Safari compass needle + center pivot.
        drawSafariNeedle(
            in: ctx,
            center: center,
            dialRadius: dialRadius,
            scale: s,
            colorSpace: colorSpace
        )

        // 8. Layer 2 (⌥) / Layer 3 (⌥⇧) frosted pill badge docked at bottom edge.
        if state.layer != .primary {
            drawLayerPillBadge(
                in: ctx,
                canvasRect: canvasRect,
                squircleRect: squircleRect,
                layer: state.layer,
                scale: s,
                colorSpace: colorSpace
            )
        }

        return ctx.makeImage()
    }

    // MARK: - Squircle Geometry

    /// Builds a smooth macOS continuous-corner squircle path inside `rect`.
    static func continuousSquirclePath(in rect: CGRect) -> CGPath {
        let path = CGMutablePath()
        let cx = rect.midX
        let cy = rect.midY
        let rx = rect.width * 0.5
        let ry = rect.height * 0.5
        let n: CGFloat = 5.0
        let invN = 2.0 / n
        let steps = 160

        for i in 0...steps {
            let theta = (CGFloat(i) / CGFloat(steps)) * (.pi * 2.0)
            let cosT = cos(theta)
            let sinT = sin(theta)
            let x = cx + rx * (cosT >= 0 ? 1 : -1) * pow(abs(cosT), invN)
            let y = cy + ry * (sinT >= 0 ? 1 : -1) * pow(abs(sinT), invN)
            if i == 0 {
                path.move(to: CGPoint(x: x, y: y))
            } else {
                path.addLine(to: CGPoint(x: x, y: y))
            }
        }
        path.closeSubpath()
        return path
    }

    // MARK: - Squircle Base & Bevel

    private func drawSquircleShadow(in ctx: CGContext, path: CGPath, scale s: CGFloat) {
        ctx.saveGState()
        ctx.setShadow(
            offset: CGSize(width: 0, height: -s * 0.022),
            blur: s * 0.045,
            color: CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.48)
        )
        ctx.addPath(path)
        ctx.setFillColor(CGColor(srgbRed: 0.09, green: 0.09, blue: 0.10, alpha: 1.0))
        ctx.fillPath()
        ctx.restoreGState()
    }

    private func drawDarkSquircleBase(
        in ctx: CGContext,
        squircleRect: CGRect,
        squirclePath: CGPath,
        scale s: CGFloat,
        colorSpace: CGColorSpace
    ) {
        ctx.saveGState()
        ctx.addPath(squirclePath)
        ctx.clip()

        // Smooth dark charcoal vertical gradient matching Apple's dark Safari icon base.
        let topColor = CGColor(srgbRed: 0.165, green: 0.170, blue: 0.185, alpha: 1.0)
        let midColor = CGColor(srgbRed: 0.115, green: 0.118, blue: 0.130, alpha: 1.0)
        let botColor = CGColor(srgbRed: 0.075, green: 0.078, blue: 0.088, alpha: 1.0)
        if let gradient = CGGradient(
            colorsSpace: colorSpace,
            colors: [topColor, midColor, botColor] as CFArray,
            locations: [0.0, 0.55, 1.0]
        ) {
            ctx.drawLinearGradient(
                gradient,
                start: CGPoint(x: squircleRect.midX, y: squircleRect.maxY),
                end: CGPoint(x: squircleRect.midX, y: squircleRect.minY),
                options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
            )
        }

        // Subtle glass rim highlight along the inner squircle edge.
        let innerRect = squircleRect.insetBy(dx: max(s * 0.008, 0.6), dy: max(s * 0.008, 0.6))
        let innerPath = Self.continuousSquirclePath(in: innerRect)
        ctx.addPath(innerPath)
        ctx.setStrokeColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.16))
        ctx.setLineWidth(max(s * 0.012, 0.9))
        ctx.strokePath()

        ctx.restoreGState()
    }

    // MARK: - Circular 4-Quadrant Compass Dial

    private func drawDialShadow(in ctx: CGContext, center: CGPoint, radius: CGFloat, scale s: CGFloat) {
        let dialRect = CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)
        ctx.saveGState()
        ctx.setShadow(
            offset: CGSize(width: 0, height: -s * 0.012),
            blur: s * 0.032,
            color: CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.55)
        )
        ctx.setFillColor(CGColor(srgbRed: 0.08, green: 0.08, blue: 0.09, alpha: 1.0))
        ctx.fillEllipse(in: dialRect)
        ctx.restoreGState()
    }

    private func drawCompassDialQuadrants(
        in ctx: CGContext,
        center: CGPoint,
        radius: CGFloat,
        state: DockIconState,
        scale s: CGFloat,
        colorSpace: CGColorSpace
    ) {
        let dialRect = CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)

        ctx.saveGState()
        ctx.addEllipse(in: dialRect)
        ctx.clip()

        // Dark backing inside the dial to prevent any seam halo.
        ctx.setFillColor(CGColor(srgbRed: 0.11, green: 0.12, blue: 0.14, alpha: 1.0))
        ctx.fill(dialRect)

        // Draw each quadrant cleanly clipped to its 90° quarter of the dial.
        for quadrant in Quadrant.allCases {
            let qRect = dialQuadrantRect(for: quadrant, center: center, radius: radius)
            let info = state[quadrant]

            ctx.saveGState()
            ctx.clip(to: qRect)

            if let profile = info.profile {
                drawPopulatedWedge(
                    in: ctx,
                    qRect: qRect,
                    profile: profile,
                    activity: info.activity,
                    isHovered: info.isHovered,
                    colorSpace: colorSpace
                )
            } else {
                drawEmptyWedge(
                    in: ctx,
                    qRect: qRect,
                    isHovered: info.isHovered,
                    colorSpace: colorSpace
                )
            }

            ctx.restoreGState()
        }

        // Subtle inner shadow around the outer rim of the circular dial for realistic depth.
        ctx.setStrokeColor(CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.24))
        ctx.setLineWidth(max(s * 0.014, 1.0))
        ctx.strokeEllipse(in: dialRect.insetBy(dx: max(s * 0.004, 0.4), dy: max(s * 0.004, 0.4)))

        ctx.restoreGState()
    }

    /// Returns the CGContext (bottom-left origin) rect for a quadrant inside the circular dial.
    private func dialQuadrantRect(for quadrant: Quadrant, center: CGPoint, radius: CGFloat) -> CGRect {
        let pad: CGFloat = 1.0
        switch quadrant {
        case .topLeft:
            return CGRect(x: center.x - radius - pad, y: center.y, width: radius + pad, height: radius + pad)
        case .topRight:
            return CGRect(x: center.x, y: center.y, width: radius + pad, height: radius + pad)
        case .bottomLeft:
            return CGRect(x: center.x - radius - pad, y: center.y - radius - pad, width: radius + pad, height: radius + pad)
        case .bottomRight:
            return CGRect(x: center.x, y: center.y - radius - pad, width: radius + pad, height: radius + pad)
        }
    }

    private func drawPopulatedWedge(
        in ctx: CGContext,
        qRect: CGRect,
        profile: SafariProfile,
        activity: ProfileActivityState,
        isHovered: Bool,
        colorSpace: CGColorSpace
    ) {
        let (r, g, b) = adjustedRGB(for: profile.color, activity: activity, isHovered: isHovered)

        // Subtle directional tonal gradient so each quadrant feels luminous and tactile like Safari's dial.
        let topLift: CGFloat = activity == .closed ? 0.04 : (activity == .focused ? 0.14 : 0.09)
        let botShade: CGFloat = activity == .closed ? 0.06 : 0.08

        let topColor = CGColor(
            srgbRed: clamp01(r + topLift),
            green: clamp01(g + topLift),
            blue: clamp01(b + topLift),
            alpha: 1.0
        )
        let bottomColor = CGColor(
            srgbRed: clamp01(r * (1.0 - botShade)),
            green: clamp01(g * (1.0 - botShade)),
            blue: clamp01(b * (1.0 - botShade)),
            alpha: 1.0
        )

        if let gradient = CGGradient(
            colorsSpace: colorSpace,
            colors: [topColor, bottomColor] as CFArray,
            locations: [0.0, 1.0]
        ) {
            ctx.drawLinearGradient(
                gradient,
                start: CGPoint(x: qRect.midX, y: qRect.maxY),
                end: CGPoint(x: qRect.midX, y: qRect.minY),
                options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
            )
        } else {
            ctx.setFillColor(CGColor(srgbRed: r, green: g, blue: b, alpha: 1.0))
            ctx.fill(qRect)
        }

        if isHovered {
            ctx.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.14))
            ctx.fill(qRect)
        }
    }

    private func drawEmptyWedge(
        in ctx: CGContext,
        qRect: CGRect,
        isHovered: Bool,
        colorSpace: CGColorSpace
    ) {
        let lift: CGFloat = isHovered ? 0.07 : 0.0
        let top = CGColor(srgbRed: 0.20 + lift, green: 0.21 + lift, blue: 0.24 + lift, alpha: 1.0)
        let bot = CGColor(srgbRed: 0.15 + lift, green: 0.16 + lift, blue: 0.19 + lift, alpha: 1.0)
        if let gradient = CGGradient(
            colorsSpace: colorSpace,
            colors: [top, bot] as CFArray,
            locations: [0.0, 1.0]
        ) {
            ctx.drawLinearGradient(
                gradient,
                start: CGPoint(x: qRect.midX, y: qRect.maxY),
                end: CGPoint(x: qRect.midX, y: qRect.minY),
                options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
            )
        }
    }

    // MARK: - Radial Safari Tick Marks

    private func drawDialTicks(
        in ctx: CGContext,
        center: CGPoint,
        radius: CGFloat,
        scale s: CGFloat
    ) {
        // 36 crisp rounded ticks (every 10°); longer cardinal ticks at 0°, 90°, 180°, 270°
        // matching the clean proportions of the native Safari compass dial.
        let tickCount = 36
        let outerR = radius * 0.915

        ctx.saveGState()
        ctx.setLineCap(.round)
        ctx.setShadow(
            offset: CGSize(width: 0, height: -s * 0.002),
            blur: s * 0.006,
            color: CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.22)
        )

        for i in 0..<tickCount {
            let angle = (CGFloat(i) / CGFloat(tickCount)) * (.pi * 2.0)
            let isCardinal = (i % 9 == 0)
            let innerR = radius * (isCardinal ? 0.775 : 0.825)
            let lineWidth = max(s * (isCardinal ? 0.0125 : 0.0095), 0.75)

            let start = CGPoint(x: center.x + cos(angle) * innerR, y: center.y + sin(angle) * innerR)
            let end = CGPoint(x: center.x + cos(angle) * outerR, y: center.y + sin(angle) * outerR)

            ctx.setStrokeColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: isCardinal ? 0.96 : 0.88))
            ctx.setLineWidth(lineWidth)
            ctx.beginPath()
            ctx.move(to: start)
            ctx.addLine(to: end)
            ctx.strokePath()
        }

        ctx.restoreGState()
    }

    // MARK: - Focused Quadrant Arc Highlight

    private func drawFocusedQuadrantArcs(
        in ctx: CGContext,
        center: CGPoint,
        radius: CGFloat,
        state: DockIconState,
        scale s: CGFloat
    ) {
        for quadrant in Quadrant.allCases {
            let info = state[quadrant]
            guard info.profile != nil, info.activity == .focused else { continue }

            // CGContext angles (0 = right, π/2 = top, π = left, 3π/2 = bottom).
            let (startAngle, endAngle): (CGFloat, CGFloat) = switch quadrant {
            case .topRight: (0.0, .pi * 0.5)
            case .topLeft: (.pi * 0.5, .pi)
            case .bottomLeft: (.pi, .pi * 1.5)
            case .bottomRight: (.pi * 1.5, .pi * 2.0)
            }

            let arcRadius = radius - max(s * 0.010, 0.8)
            let insetAngle: CGFloat = 0.03

            ctx.saveGState()
            ctx.setLineCap(.round)
            ctx.setShadow(
                offset: .zero,
                blur: s * 0.022,
                color: CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.85)
            )
            ctx.setStrokeColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.95))
            ctx.setLineWidth(max(s * 0.020, 1.5))
            ctx.addArc(
                center: center,
                radius: arcRadius,
                startAngle: startAngle + insetAngle,
                endAngle: endAngle - insetAngle,
                clockwise: false
            )
            ctx.strokePath()
            ctx.restoreGState()
        }
    }

    // MARK: - Classic Full-Span Safari Compass Needle

    private func drawSafariNeedle(
        in ctx: CGContext,
        center: CGPoint,
        dialRadius: CGFloat,
        scale s: CGFloat,
        colorSpace: CGColorSpace
    ) {
        let needleLength = dialRadius * 0.83
        let needleHalfWidth = dialRadius * 0.145

        ctx.saveGState()
        ctx.translateBy(x: center.x, y: center.y)
        // Classic Safari needle angle: pointing North-East (+45°).
        ctx.rotate(by: .pi * 0.25)

        // Soft drop shadow beneath the entire needle.
        ctx.saveGState()
        ctx.setShadow(
            offset: CGSize(width: 0, height: -s * 0.014),
            blur: s * 0.030,
            color: CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.42)
        )
        let fullNeedle = CGMutablePath()
        fullNeedle.move(to: CGPoint(x: needleLength, y: 0))
        fullNeedle.addLine(to: CGPoint(x: 0, y: needleHalfWidth))
        fullNeedle.addLine(to: CGPoint(x: -needleLength, y: 0))
        fullNeedle.addLine(to: CGPoint(x: 0, y: -needleHalfWidth))
        fullNeedle.closeSubpath()
        ctx.addPath(fullNeedle)
        ctx.setFillColor(CGColor(srgbRed: 0.9, green: 0.1, blue: 0.05, alpha: 1.0))
        ctx.fillPath()
        ctx.restoreGState()

        // Red North-East tip (upper & lower facets for subtle 3D crease).
        let redTop = CGMutablePath()
        redTop.move(to: CGPoint(x: needleLength, y: 0))
        redTop.addLine(to: CGPoint(x: 0, y: needleHalfWidth))
        redTop.addLine(to: CGPoint(x: 0, y: 0))
        redTop.closeSubpath()
        ctx.addPath(redTop)
        ctx.setFillColor(CGColor(srgbRed: 1.0, green: 0.14, blue: 0.08, alpha: 1.0))
        ctx.fillPath()

        let redBottom = CGMutablePath()
        redBottom.move(to: CGPoint(x: needleLength, y: 0))
        redBottom.addLine(to: CGPoint(x: 0, y: 0))
        redBottom.addLine(to: CGPoint(x: 0, y: -needleHalfWidth))
        redBottom.closeSubpath()
        ctx.addPath(redBottom)
        ctx.setFillColor(CGColor(srgbRed: 0.88, green: 0.07, blue: 0.03, alpha: 1.0))
        ctx.fillPath()

        // White South-West tail (upper & lower facets).
        let whiteTop = CGMutablePath()
        whiteTop.move(to: CGPoint(x: -needleLength, y: 0))
        whiteTop.addLine(to: CGPoint(x: 0, y: needleHalfWidth))
        whiteTop.addLine(to: CGPoint(x: 0, y: 0))
        whiteTop.closeSubpath()
        ctx.addPath(whiteTop)
        ctx.setFillColor(CGColor(srgbRed: 1.0, green: 1.0, blue: 1.0, alpha: 1.0))
        ctx.fillPath()

        let whiteBottom = CGMutablePath()
        whiteBottom.move(to: CGPoint(x: -needleLength, y: 0))
        whiteBottom.addLine(to: CGPoint(x: 0, y: 0))
        whiteBottom.addLine(to: CGPoint(x: 0, y: -needleHalfWidth))
        whiteBottom.closeSubpath()
        ctx.addPath(whiteBottom)
        ctx.setFillColor(CGColor(srgbRed: 0.90, green: 0.92, blue: 0.95, alpha: 1.0))
        ctx.fillPath()

        // Center pivot hub (bold red outer circle + soft coral inner center dot).
        let hubR = dialRadius * 0.135
        let hubRect = CGRect(x: -hubR, y: -hubR, width: hubR * 2, height: hubR * 2)
        if let hubGrad = CGGradient(
            colorsSpace: colorSpace,
            colors: [
                CGColor(srgbRed: 1.0, green: 0.15, blue: 0.08, alpha: 1.0),
                CGColor(srgbRed: 0.86, green: 0.06, blue: 0.03, alpha: 1.0)
            ] as CFArray,
            locations: [0.0, 1.0]
        ) {
            ctx.saveGState()
            ctx.addEllipse(in: hubRect)
            ctx.clip()
            ctx.drawLinearGradient(
                hubGrad,
                start: CGPoint(x: 0, y: hubR),
                end: CGPoint(x: 0, y: -hubR),
                options: []
            )
            ctx.restoreGState()
        }

        let innerDotR = hubR * 0.52
        let innerDotRect = CGRect(x: -innerDotR, y: -innerDotR, width: innerDotR * 2, height: innerDotR * 2)
        ctx.setFillColor(CGColor(srgbRed: 1.0, green: 0.56, blue: 0.52, alpha: 0.95))
        ctx.fillEllipse(in: innerDotRect)

        ctx.restoreGState()
    }

    // MARK: - Layer 2 (⌥) & Layer 3 (⌥⇧) Indicators

    private func drawLayerOuterRing(
        in ctx: CGContext,
        squircleRect: CGRect,
        layer: DockLayer,
        scale s: CGFloat,
        colorSpace: CGColorSpace
    ) {
        let expand = s * 0.032
        let ringRect = squircleRect.insetBy(dx: -expand, dy: -expand)
        let ringPath = Self.continuousSquirclePath(in: ringRect)
        let ringWidth = max(s * 0.026, 2.0)

        let (startColor, endColor, glowColor): (CGColor, CGColor, CGColor) = switch layer {
        case .primary:
            (
                CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0),
                CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0),
                CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0)
            )
        case .option:
            (
                CGColor(srgbRed: 1.0, green: 0.78, blue: 0.30, alpha: 0.98),
                CGColor(srgbRed: 0.90, green: 0.92, blue: 0.96, alpha: 0.95),
                CGColor(srgbRed: 1.0, green: 0.75, blue: 0.25, alpha: 0.55)
            )
        case .optionShift:
            (
                CGColor(srgbRed: 0.69, green: 0.38, blue: 0.98, alpha: 0.98),
                CGColor(srgbRed: 0.22, green: 0.85, blue: 0.96, alpha: 0.98),
                CGColor(srgbRed: 0.52, green: 0.54, blue: 1.0, alpha: 0.62)
            )
        }

        ctx.saveGState()
        ctx.setShadow(offset: .zero, blur: s * 0.026, color: glowColor)
        ctx.addPath(ringPath)
        ctx.setLineWidth(ringWidth)
        ctx.replacePathWithStrokedPath()
        ctx.clip()

        if let gradient = CGGradient(
            colorsSpace: colorSpace,
            colors: [startColor, endColor] as CFArray,
            locations: [0.0, 1.0]
        ) {
            ctx.drawLinearGradient(
                gradient,
                start: CGPoint(x: ringRect.minX, y: ringRect.maxY),
                end: CGPoint(x: ringRect.maxX, y: ringRect.minY),
                options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
            )
        }
        ctx.restoreGState()
    }

    private func drawLayerPillBadge(
        in ctx: CGContext,
        canvasRect: CGRect,
        squircleRect: CGRect,
        layer: DockLayer,
        scale s: CGFloat,
        colorSpace: CGColorSpace
    ) {
        guard let badgeText = layer.shortBadge else { return }

        let pillHeight = max(s * 0.175, 14.0)
        let pillWidth = badgeText.count > 1 ? max(s * 0.33, 28.0) : max(s * 0.24, 20.0)
        let pillX = canvasRect.midX - pillWidth * 0.5
        let pillY = max(canvasRect.minY + s * 0.022, squircleRect.minY - pillHeight * 0.24)
        let pillRect = CGRect(x: pillX, y: pillY, width: pillWidth, height: pillHeight)
        let pillPath = CGPath(
            roundedRect: pillRect,
            cornerWidth: pillHeight * 0.5,
            cornerHeight: pillHeight * 0.5,
            transform: nil
        )

        let (borderColor, fillTop, fillBottom): (CGColor, CGColor, CGColor) = switch layer {
        case .primary:
            (
                CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.4),
                CGColor(srgbRed: 0.1, green: 0.1, blue: 0.12, alpha: 0.9),
                CGColor(srgbRed: 0.05, green: 0.05, blue: 0.07, alpha: 0.95)
            )
        case .option:
            (
                CGColor(srgbRed: 1.0, green: 0.80, blue: 0.34, alpha: 0.95),
                CGColor(srgbRed: 0.16, green: 0.14, blue: 0.11, alpha: 0.94),
                CGColor(srgbRed: 0.09, green: 0.08, blue: 0.07, alpha: 0.96)
            )
        case .optionShift:
            (
                CGColor(srgbRed: 0.48, green: 0.82, blue: 1.0, alpha: 0.95),
                CGColor(srgbRed: 0.16, green: 0.12, blue: 0.26, alpha: 0.95),
                CGColor(srgbRed: 0.09, green: 0.10, blue: 0.20, alpha: 0.97)
            )
        }

        ctx.saveGState()
        ctx.setShadow(
            offset: CGSize(width: 0, height: -s * 0.012),
            blur: s * 0.026,
            color: CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.55)
        )
        ctx.addPath(pillPath)
        ctx.setFillColor(fillBottom)
        ctx.fillPath()
        ctx.restoreGState()

        ctx.saveGState()
        ctx.addPath(pillPath)
        ctx.clip()
        if let grad = CGGradient(
            colorsSpace: colorSpace,
            colors: [fillTop, fillBottom] as CFArray,
            locations: [0.0, 1.0]
        ) {
            ctx.drawLinearGradient(
                grad,
                start: CGPoint(x: pillRect.midX, y: pillRect.maxY),
                end: CGPoint(x: pillRect.midX, y: pillRect.minY),
                options: []
            )
        }
        ctx.restoreGState()

        ctx.saveGState()
        ctx.addPath(pillPath)
        ctx.setStrokeColor(borderColor)
        ctx.setLineWidth(max(s * 0.012, 1.0))
        ctx.strokePath()
        ctx.restoreGState()

        // Centered crisp modifier glyph(s).
        let fontSize = pillHeight * 0.62
        let font = NSFont.systemFont(ofSize: fontSize, weight: .bold)
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: NSColor.white
        ]
        let attributed = NSAttributedString(string: badgeText, attributes: attrs)
        let textSize = attributed.size()
        let drawPoint = CGPoint(
            x: pillRect.midX - textSize.width * 0.5,
            y: pillRect.midY - textSize.height * 0.5
        )

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        attributed.draw(at: drawPoint)
        NSGraphicsContext.restoreGraphicsState()
    }

    // MARK: - Color Adjustments

    /// Computes sRGB components tuned for Closed (muted/dimmed), Open (vibrant), and Focused (radiant).
    private func adjustedRGB(
        for color: ProfileColor,
        activity: ProfileActivityState,
        isHovered: Bool
    ) -> (CGFloat, CGFloat, CGFloat) {
        let r = CGFloat(color.red)
        let g = CGFloat(color.green)
        let b = CGFloat(color.blue)

        var outR: CGFloat
        var outG: CGFloat
        var outB: CGFloat

        switch activity {
        case .closed:
            // Desaturate and dim noticeably so closed quadrants recede quietly.
            let gray = 0.2126 * r + 0.7152 * g + 0.0722 * b
            let desatR = gray + (r - gray) * 0.36
            let desatG = gray + (g - gray) * 0.36
            let desatB = gray + (b - gray) * 0.36
            outR = desatR * 0.42 + 0.07
            outG = desatG * 0.42 + 0.075
            outB = desatB * 0.42 + 0.085

        case .open:
            // Clean, vivid Safari profile color.
            outR = clamp01(r * 0.96 + 0.04)
            outG = clamp01(g * 0.96 + 0.04)
            outB = clamp01(b * 0.96 + 0.04)

        case .focused:
            // Brighter, radiant fill for the currently active Safari profile.
            outR = clamp01(r * 0.92 + 0.14)
            outG = clamp01(g * 0.92 + 0.14)
            outB = clamp01(b * 0.92 + 0.14)
        }

        if isHovered {
            outR = clamp01(outR + 0.08)
            outG = clamp01(outG + 0.08)
            outB = clamp01(outB + 0.08)
        }

        return (outR, outG, outB)
    }

    private func clamp01(_ value: CGFloat) -> CGFloat {
        min(max(value, 0.0), 1.0)
    }
}
