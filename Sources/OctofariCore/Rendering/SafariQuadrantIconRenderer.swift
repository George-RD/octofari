import AppKit
import CoreGraphics
import Foundation

/// Renders the live 4-quadrant Safari-inspired Dock icon for Octofari.
///
/// Rendering is performed directly into an sRGB `CGContext` with exact pixel dimensions
/// so it is thread-safe, `Sendable`, and produces crisp output from 16×16 up to 1024×1024.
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

        // macOS Big Sur–Tahoe Dock icon grid: ~9.8% inset margin around the squircle body.
        let margin = s * 0.098
        let squircleRect = canvasRect.insetBy(dx: margin, dy: margin)
        let squirclePath = Self.continuousSquirclePath(in: squircleRect)

        // 1. Layer 2 (⌥) / Layer 3 (⌥⇧) outer aura ring (behind/around squircle).
        if state.layer != .primary {
            drawLayerOuterRing(in: ctx, squircleRect: squircleRect, layer: state.layer, scale: s, colorSpace: colorSpace)
        }

        // 2. Ambient drop shadow + opaque squircle base.
        drawSquircleShadow(in: ctx, path: squirclePath, scale: s)

        // 3. Four quadrants clipped cleanly to the macOS squircle.
        ctx.saveGState()
        ctx.addPath(squirclePath)
        ctx.clip()

        // Solid dark backing to prevent any antialiasing halo at seams.
        ctx.setFillColor(CGColor(srgbRed: 0.11, green: 0.12, blue: 0.14, alpha: 1.0))
        ctx.fill(squircleRect)

        for quadrant in Quadrant.allCases {
            let qRect = quadrantRect(for: quadrant, in: squircleRect)
            let info = state[quadrant]
            drawQuadrant(
                in: ctx,
                quadrant: quadrant,
                rect: qRect,
                squircleRect: squircleRect,
                squirclePath: squirclePath,
                info: info,
                scale: s,
                colorSpace: colorSpace
            )
        }

        // 4. Crisp subtle glass dividers between the 4 quadrants.
        drawGlassDividers(in: ctx, squircleRect: squircleRect, scale: s)

        // 5. Subtle macOS inner glass bevel & top specular rim on the squircle.
        drawSquircleGlassFinish(in: ctx, squircleRect: squircleRect, squirclePath: squirclePath, scale: s, colorSpace: colorSpace)

        ctx.restoreGState()

        // 6. Centered Safari frosted compass bezel, ticks & classic red/white needle.
        drawSafariCompass(in: ctx, center: CGPoint(x: squircleRect.midX, y: squircleRect.midY), scale: s, colorSpace: colorSpace)

        // 7. Layer 2 (⌥) / Layer 3 (⌥⇧) frosted pill badge docked at bottom edge.
        if state.layer != .primary {
            drawLayerPillBadge(in: ctx, canvasRect: canvasRect, squircleRect: squircleRect, layer: state.layer, scale: s, colorSpace: colorSpace)
        }

        return ctx.makeImage()
    }

    // MARK: - Squircle Geometry

    /// Builds a smooth macOS continuous-corner squircle path inside `rect`.
    static func continuousSquirclePath(in rect: CGRect) -> CGPath {
        // Superellipse approximation matching Apple's continuous-curvature Big Sur–Tahoe icon silhouette.
        let path = CGMutablePath()
        let cx = rect.midX
        let cy = rect.midY
        let rx = rect.width * 0.5
        let ry = rect.height * 0.5
        let exponent: CGFloat = 4.85
        let invExp = 2.0 / exponent
        let steps = 160

        for i in 0...steps {
            let theta = (CGFloat(i) / CGFloat(steps)) * (.pi * 2.0)
            let cosT = cos(theta)
            let sinT = sin(theta)
            let x = cx + rx * (cosT >= 0 ? 1 : -1) * pow(abs(cosT), invExp)
            let y = cy + ry * (sinT >= 0 ? 1 : -1) * pow(abs(sinT), invExp)
            if i == 0 {
                path.move(to: CGPoint(x: x, y: y))
            } else {
                path.addLine(to: CGPoint(x: x, y: y))
            }
        }
        path.closeSubpath()
        return path
    }

    private func quadrantRect(for quadrant: Quadrant, in squircleRect: CGRect) -> CGRect {
        let halfW = squircleRect.width * 0.5
        let halfH = squircleRect.height * 0.5
        // Unflipped CoreGraphics coordinates: y increases upward.
        switch quadrant {
        case .topLeft:
            return CGRect(x: squircleRect.minX, y: squircleRect.midY, width: halfW, height: halfH)
        case .topRight:
            return CGRect(x: squircleRect.midX, y: squircleRect.midY, width: halfW, height: halfH)
        case .bottomLeft:
            return CGRect(x: squircleRect.minX, y: squircleRect.minY, width: halfW, height: halfH)
        case .bottomRight:
            return CGRect(x: squircleRect.midX, y: squircleRect.minY, width: halfW, height: halfH)
        }
    }

    private func quadrantSigns(_ quadrant: Quadrant) -> (dx: CGFloat, dy: CGFloat) {
        switch quadrant {
        case .topLeft: return (-1, 1)
        case .topRight: return (1, 1)
        case .bottomLeft: return (-1, -1)
        case .bottomRight: return (1, -1)
        }
    }

    // MARK: - Ambient Shadow & Layer Outer Ring

    private func drawSquircleShadow(in ctx: CGContext, path: CGPath, scale s: CGFloat) {
        // Soft ambient drop shadow.
        ctx.saveGState()
        ctx.setShadow(
            offset: CGSize(width: 0, height: -s * 0.018),
            blur: s * 0.034,
            color: CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.30)
        )
        ctx.addPath(path)
        ctx.setFillColor(CGColor(srgbRed: 0.12, green: 0.13, blue: 0.15, alpha: 1.0))
        ctx.fillPath()
        ctx.restoreGState()

        // Tighter contact shadow.
        ctx.saveGState()
        ctx.setShadow(
            offset: CGSize(width: 0, height: -s * 0.005),
            blur: s * 0.010,
            color: CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.18)
        )
        ctx.addPath(path)
        ctx.setFillColor(CGColor(srgbRed: 0.12, green: 0.13, blue: 0.15, alpha: 1.0))
        ctx.fillPath()
        ctx.restoreGState()
    }

    private func drawLayerOuterRing(
        in ctx: CGContext,
        squircleRect: CGRect,
        layer: DockLayer,
        scale s: CGFloat,
        colorSpace: CGColorSpace
    ) {
        let ringExpand = s * 0.036
        let ringRect = squircleRect.insetBy(dx: -ringExpand, dy: -ringExpand)
        let ringPath = Self.continuousSquirclePath(in: ringRect)
        let ringWidth = max(s * 0.032, 1.5)

        let gradientColors: [CGColor]
        let glowColor: CGColor

        switch layer {
        case .option:
            // Sleek warm amber / luminous silver ring for Layer 2 (⌥).
            gradientColors = [
                CGColor(srgbRed: 1.00, green: 0.87, blue: 0.56, alpha: 1.0),
                CGColor(srgbRed: 0.96, green: 0.68, blue: 0.22, alpha: 1.0),
                CGColor(srgbRed: 0.84, green: 0.87, blue: 0.93, alpha: 1.0)
            ]
            glowColor = CGColor(srgbRed: 1.00, green: 0.74, blue: 0.25, alpha: 0.55)
        case .optionShift:
            // Vivid violet / luminous cyan ring for Layer 3 (⌥⇧).
            gradientColors = [
                CGColor(srgbRed: 0.75, green: 0.42, blue: 1.00, alpha: 1.0),
                CGColor(srgbRed: 0.44, green: 0.48, blue: 1.00, alpha: 1.0),
                CGColor(srgbRed: 0.13, green: 0.85, blue: 0.96, alpha: 1.0)
            ]
            glowColor = CGColor(srgbRed: 0.56, green: 0.44, blue: 1.00, alpha: 0.62)
        case .primary:
            return
        }

        // Soft outer glow behind the ring.
        ctx.saveGState()
        ctx.setShadow(offset: .zero, blur: s * 0.028, color: glowColor)
        ctx.addPath(ringPath)
        ctx.setLineWidth(ringWidth)
        ctx.setStrokeColor(gradientColors[0])
        ctx.strokePath()
        ctx.restoreGState()

        // Crisp gradient-stroked ring.
        ctx.saveGState()
        ctx.addPath(ringPath)
        ctx.setLineWidth(ringWidth)
        ctx.replacePathWithStrokedPath()
        ctx.clip()

        if let grad = CGGradient(colorsSpace: colorSpace, colors: gradientColors as CFArray, locations: [0.0, 0.52, 1.0]) {
            ctx.drawLinearGradient(
                grad,
                start: CGPoint(x: ringRect.minX, y: ringRect.maxY),
                end: CGPoint(x: ringRect.maxX, y: ringRect.minY),
                options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
            )
        }
        ctx.restoreGState()
    }

    // MARK: - Quadrant Rendering

    private func drawQuadrant(
        in ctx: CGContext,
        quadrant: Quadrant,
        rect: CGRect,
        squircleRect: CGRect,
        squirclePath: CGPath,
        info: DockIconState.QuadrantRenderInfo,
        scale s: CGFloat,
        colorSpace: CGColorSpace
    ) {
        ctx.saveGState()
        ctx.clip(to: rect)

        let signs = quadrantSigns(quadrant)
        let center = CGPoint(x: squircleRect.midX, y: squircleRect.midY)
        let outerCorner = CGPoint(
            x: signs.dx < 0 ? rect.minX : rect.maxX,
            y: signs.dy < 0 ? rect.minY : rect.maxY
        )

        if let profile = info.profile {
            drawPopulatedQuadrant(
                in: ctx,
                profile: profile,
                activity: info.activity,
                isHovered: info.isHovered,
                quadrant: quadrant,
                rect: rect,
                center: center,
                outerCorner: outerCorner,
                squircleRect: squircleRect,
                squirclePath: squirclePath,
                scale: s,
                colorSpace: colorSpace
            )
        } else {
            drawEmptyQuadrant(
                in: ctx,
                isHovered: info.isHovered,
                quadrant: quadrant,
                rect: rect,
                center: center,
                scale: s,
                colorSpace: colorSpace
            )
        }

        ctx.restoreGState()
    }

    private func drawPopulatedQuadrant(
        in ctx: CGContext,
        profile: SafariProfile,
        activity: ProfileActivityState,
        isHovered: Bool,
        quadrant: Quadrant,
        rect: CGRect,
        center: CGPoint,
        outerCorner: CGPoint,
        squircleRect: CGRect,
        squirclePath: CGPath,
        scale s: CGFloat,
        colorSpace: CGColorSpace
    ) {
        let palette = quadrantTonalColors(for: profile.color, activity: activity)

        // Smooth directional gradient from outer corner toward center for rich macOS depth.
        if let grad = CGGradient(
            colorsSpace: colorSpace,
            colors: [palette.outer, palette.mid, palette.inner] as CFArray,
            locations: [0.0, 0.55, 1.0]
        ) {
            ctx.drawLinearGradient(
                grad,
                start: outerCorner,
                end: center,
                options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
            )
        }

        // Focused state: luminous radial energy boost inside the quadrant.
        if activity == .focused {
            let glowCenter = CGPoint(
                x: center.x + quadrantSigns(quadrant).dx * s * 0.22,
                y: center.y + quadrantSigns(quadrant).dy * s * 0.22
            )
            let glowColors = [
                CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.30),
                CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.0)
            ]
            if let radial = CGGradient(colorsSpace: colorSpace, colors: glowColors as CFArray, locations: [0.0, 1.0]) {
                ctx.drawRadialGradient(
                    radial,
                    startCenter: glowCenter,
                    startRadius: 0,
                    endCenter: glowCenter,
                    endRadius: rect.width * 0.95,
                    options: []
                )
            }
        }

        // Hover lift: crisp bright luminous overlay.
        if isHovered {
            let hoverColors = [
                CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.28),
                CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.12)
            ]
            if let hoverGrad = CGGradient(colorsSpace: colorSpace, colors: hoverColors as CFArray, locations: [0.0, 1.0]) {
                ctx.drawLinearGradient(
                    hoverGrad,
                    start: outerCorner,
                    end: center,
                    options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
                )
            }
        }

        // Focused state: distinct bright inner highlight border & glow ring framing this quadrant.
        if activity == .focused {
            drawFocusedQuadrantFrame(
                in: ctx,
                rect: rect,
                squirclePath: squirclePath,
                scale: s
            )
        }

        // Per-quadrant mini-glyph (SF Symbol or initials) in the quadrant pocket.
        let useDarkForeground = profile.color.isLightColor && activity != .closed
        let glyphAlpha: CGFloat = switch activity {
        case .closed: 0.56
        case .open: 0.90
        case .focused: 0.98
        }
        drawQuadrantMiniGlyph(
            in: ctx,
            profile: profile,
            quadrant: quadrant,
            center: center,
            useDarkForeground: useDarkForeground,
            alpha: glyphAlpha,
            scale: s
        )

        // Active indicator dot in outer corner for .open and .focused states.
        if activity == .open || activity == .focused {
            drawActiveIndicatorDot(
                in: ctx,
                quadrant: quadrant,
                center: center,
                isFocused: activity == .focused,
                useDarkContrast: useDarkForeground,
                scale: s
            )
        }
    }

    private func drawEmptyQuadrant(
        in ctx: CGContext,
        isHovered: Bool,
        quadrant: Quadrant,
        rect: CGRect,
        center: CGPoint,
        scale s: CGFloat,
        colorSpace: CGColorSpace
    ) {
        let topBoost: CGFloat = isHovered ? 0.08 : 0.0
        let colors = [
            CGColor(srgbRed: 0.25 + topBoost, green: 0.27 + topBoost, blue: 0.31 + topBoost, alpha: 1.0),
            CGColor(srgbRed: 0.17 + topBoost, green: 0.18 + topBoost, blue: 0.21 + topBoost, alpha: 1.0)
        ]
        if let grad = CGGradient(colorsSpace: colorSpace, colors: colors as CFArray, locations: [0.0, 1.0]) {
            ctx.drawLinearGradient(
                grad,
                start: CGPoint(x: rect.midX, y: rect.maxY),
                end: CGPoint(x: rect.midX, y: rect.minY),
                options: []
            )
        }

        // Subtle dashed ring + plus motif tucked in the quadrant pocket.
        let signs = quadrantSigns(quadrant)
        let motifCenter = CGPoint(
            x: center.x + signs.dx * s * 0.235,
            y: center.y + signs.dy * s * 0.235
        )
        let ringRadius = s * 0.058
        let motifAlpha: CGFloat = isHovered ? 0.50 : 0.28

        ctx.saveGState()
        ctx.setStrokeColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: motifAlpha))
        ctx.setLineWidth(max(s * 0.009, 1.0))
        ctx.setLineDash(phase: 0, lengths: [s * 0.022, s * 0.016])
        ctx.addEllipse(in: CGRect(
            x: motifCenter.x - ringRadius,
            y: motifCenter.y - ringRadius,
            width: ringRadius * 2,
            height: ringRadius * 2
        ))
        ctx.strokePath()

        // Plus cross inside the dashed ring.
        ctx.setLineDash(phase: 0, lengths: [])
        ctx.setLineCap(.round)
        let arm = s * 0.026
        ctx.move(to: CGPoint(x: motifCenter.x - arm, y: motifCenter.y))
        ctx.addLine(to: CGPoint(x: motifCenter.x + arm, y: motifCenter.y))
        ctx.move(to: CGPoint(x: motifCenter.x, y: motifCenter.y - arm))
        ctx.addLine(to: CGPoint(x: motifCenter.x, y: motifCenter.y + arm))
        ctx.strokePath()
        ctx.restoreGState()
    }

    private func drawFocusedQuadrantFrame(
        in ctx: CGContext,
        rect: CGRect,
        squirclePath: CGPath,
        scale s: CGFloat
    ) {
        // Soft inner glow along both the quadrant edges and the outer squircle arc.
        ctx.saveGState()
        ctx.setShadow(
            offset: .zero,
            blur: s * 0.024,
            color: CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.70)
        )
        ctx.setStrokeColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.94))
        ctx.setLineWidth(max(s * 0.030, 1.8))
        ctx.addPath(squirclePath)
        ctx.strokePath()
        ctx.restoreGState()

        // Crisp inner highlight along the straight quadrant borders as well.
        ctx.saveGState()
        ctx.setStrokeColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.88))
        ctx.setLineWidth(max(s * 0.022, 1.4))
        ctx.stroke(rect.insetBy(dx: s * 0.004, dy: s * 0.004))
        ctx.restoreGState()
    }

    private func drawActiveIndicatorDot(
        in ctx: CGContext,
        quadrant: Quadrant,
        center: CGPoint,
        isFocused: Bool,
        useDarkContrast: Bool,
        scale s: CGFloat
    ) {
        let signs = quadrantSigns(quadrant)
        // Positioned cleanly in the outer corner pocket inside the squircle's curved corner.
        let dotCenter = CGPoint(
            x: center.x + signs.dx * s * 0.308,
            y: center.y + signs.dy * s * 0.308
        )
        let dotRadius = isFocused ? s * 0.032 : s * 0.024

        // Luminous halo behind the dot.
        ctx.saveGState()
        let glowAlpha: CGFloat = isFocused ? 0.85 : 0.55
        ctx.setShadow(
            offset: .zero,
            blur: isFocused ? s * 0.026 : s * 0.016,
            color: CGColor(srgbRed: 1, green: 1, blue: 1, alpha: glowAlpha)
        )

        let dotRect = CGRect(
            x: dotCenter.x - dotRadius,
            y: dotCenter.y - dotRadius,
            width: dotRadius * 2,
            height: dotRadius * 2
        )

        // Subtle outer contrast ring so the luminous dot reads clearly even on bright yellow/orange.
        if useDarkContrast {
            ctx.setFillColor(CGColor(srgbRed: 0.10, green: 0.11, blue: 0.13, alpha: 0.35))
            ctx.fillEllipse(in: dotRect.insetBy(dx: -s * 0.008, dy: -s * 0.008))
        }

        ctx.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: isFocused ? 1.0 : 0.94))
        ctx.fillEllipse(in: dotRect)

        // Focused outer crisp halo ring.
        if isFocused {
            ctx.setShadow(offset: .zero, blur: 0, color: nil)
            ctx.setStrokeColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.65))
            ctx.setLineWidth(max(s * 0.008, 0.8))
            ctx.strokeEllipse(in: dotRect.insetBy(dx: -s * 0.013, dy: -s * 0.013))
        }
        ctx.restoreGState()
    }

    private func drawQuadrantMiniGlyph(
        in ctx: CGContext,
        profile: SafariProfile,
        quadrant: Quadrant,
        center: CGPoint,
        useDarkForeground: Bool,
        alpha: CGFloat,
        scale s: CGFloat
    ) {
        // Skip tiny glyphs at very small icon sizes (<= 24px) to avoid pixel clutter.
        guard s >= 24 else { return }

        let signs = quadrantSigns(quadrant)
        let glyphCenter = CGPoint(
            x: center.x + signs.dx * s * 0.218,
            y: center.y + signs.dy * s * 0.214
        )

        let fgNSColor = useDarkForeground
            ? NSColor(srgbRed: 0.09, green: 0.10, blue: 0.13, alpha: alpha)
            : NSColor(srgbRed: 1.0, green: 1.0, blue: 1.0, alpha: alpha)

        let shadowColor = useDarkForeground
            ? CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.25)
            : CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.30)

        // Try SF Symbol first if provided and resolvable.
        if let symbolName = profile.symbolName, !symbolName.isEmpty,
           let baseSymbol = NSImage(systemSymbolName: symbolName, accessibilityDescription: profile.name) {
            let pointSize = s * 0.096
            let config = NSImage.SymbolConfiguration(pointSize: pointSize, weight: .semibold)
                .applying(.init(paletteColors: [fgNSColor]))
            let configured = baseSymbol.withSymbolConfiguration(config) ?? baseSymbol
            let targetBox = s * 0.125
            let symSize = configured.size
            let aspect = symSize.height > 0 ? (symSize.width / symSize.height) : 1.0
            let drawW = aspect >= 1 ? targetBox : targetBox * aspect
            let drawH = aspect >= 1 ? targetBox / aspect : targetBox
            let drawRect = CGRect(
                x: glyphCenter.x - drawW * 0.5,
                y: glyphCenter.y - drawH * 0.5,
                width: drawW,
                height: drawH
            )

            ctx.saveGState()
            ctx.setShadow(offset: CGSize(width: 0, height: -s * 0.004), blur: s * 0.010, color: shadowColor)
            drawNSImage(configured, in: drawRect, cgContext: ctx)
            ctx.restoreGState()
            return
        }

        // Fallback: clean uppercase initials.
        let initials = profile.initials
        guard !initials.isEmpty else { return }

        let fontSize = initials.count > 1 ? s * 0.088 : s * 0.102
        let font = NSFont.systemFont(ofSize: fontSize, weight: .bold)
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: fgNSColor
        ]
        let attrStr = NSAttributedString(string: initials, attributes: attrs)
        let textSize = attrStr.size()
        let drawPoint = CGPoint(
            x: glyphCenter.x - textSize.width * 0.5,
            y: glyphCenter.y - textSize.height * 0.5
        )

        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -s * 0.004), blur: s * 0.010, color: shadowColor)
        drawAttributedString(attrStr, at: drawPoint, cgContext: ctx)
        ctx.restoreGState()
    }

    // MARK: - Glass Dividers & Squircle Specular Finish

    private func drawGlassDividers(in ctx: CGContext, squircleRect: CGRect, scale s: CGFloat) {
        let midX = squircleRect.midX
        let midY = squircleRect.midY

        // Subtle dark groove for crisp separation.
        ctx.saveGState()
        ctx.setStrokeColor(CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.22))
        ctx.setLineWidth(max(s * 0.012, 1.0))
        ctx.move(to: CGPoint(x: midX, y: squircleRect.minY))
        ctx.addLine(to: CGPoint(x: midX, y: squircleRect.maxY))
        ctx.move(to: CGPoint(x: squircleRect.minX, y: midY))
        ctx.addLine(to: CGPoint(x: squircleRect.maxX, y: midY))
        ctx.strokePath()

        // Crisp translucent glass highlight down the center of the divider.
        ctx.setStrokeColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.34))
        ctx.setLineWidth(max(s * 0.005, 0.75))
        ctx.move(to: CGPoint(x: midX, y: squircleRect.minY))
        ctx.addLine(to: CGPoint(x: midX, y: squircleRect.maxY))
        ctx.move(to: CGPoint(x: squircleRect.minX, y: midY))
        ctx.addLine(to: CGPoint(x: squircleRect.maxX, y: midY))
        ctx.strokePath()
        ctx.restoreGState()
    }

    private func drawSquircleGlassFinish(
        in ctx: CGContext,
        squircleRect: CGRect,
        squirclePath: CGPath,
        scale s: CGFloat,
        colorSpace: CGColorSpace
    ) {
        // Subtle top-down ambient glass sheen across the entire squircle.
        ctx.saveGState()
        let sheenColors = [
            CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.14),
            CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.02),
            CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.08)
        ]
        if let sheen = CGGradient(colorsSpace: colorSpace, colors: sheenColors as CFArray, locations: [0.0, 0.48, 1.0]) {
            ctx.drawLinearGradient(
                sheen,
                start: CGPoint(x: squircleRect.midX, y: squircleRect.maxY),
                end: CGPoint(x: squircleRect.midX, y: squircleRect.minY),
                options: []
            )
        }

        // Crisp specular inner rim along the squircle edge.
        ctx.addPath(squirclePath)
        ctx.setLineWidth(max(s * 0.014, 1.0))
        ctx.setStrokeColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.24))
        ctx.strokePath()
        ctx.restoreGState()
    }

    // MARK: - Safari Compass Motif

    private func drawSafariCompass(
        in ctx: CGContext,
        center: CGPoint,
        scale s: CGFloat,
        colorSpace: CGColorSpace
    ) {
        let radius = s * 0.188
        let dialRect = CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)

        // 1. Subtle floating shadow behind compass medallion.
        ctx.saveGState()
        ctx.setShadow(
            offset: CGSize(width: 0, height: -s * 0.008),
            blur: s * 0.024,
            color: CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.34)
        )
        ctx.setFillColor(CGColor(srgbRed: 0.08, green: 0.11, blue: 0.16, alpha: 0.50))
        ctx.fillEllipse(in: dialRect)
        ctx.restoreGState()

        // 2. Frosted translucent glass interior so quadrant colors glow gently underneath.
        ctx.saveGState()
        ctx.addEllipse(in: dialRect)
        ctx.clip()

        let glassColors = [
            CGColor(srgbRed: 0.95, green: 0.97, blue: 1.00, alpha: 0.32),
            CGColor(srgbRed: 0.14, green: 0.18, blue: 0.26, alpha: 0.44),
            CGColor(srgbRed: 0.07, green: 0.10, blue: 0.16, alpha: 0.56)
        ]
        if let glassGrad = CGGradient(colorsSpace: colorSpace, colors: glassColors as CFArray, locations: [0.0, 0.68, 1.0]) {
            ctx.drawRadialGradient(
                glassGrad,
                startCenter: CGPoint(x: center.x, y: center.y + radius * 0.22),
                startRadius: radius * 0.05,
                endCenter: center,
                endRadius: radius,
                options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
            )
        }

        // Top glass crescent highlight inside the bezel.
        let crescentColors = [
            CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.24),
            CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.0)
        ]
        if let crescent = CGGradient(colorsSpace: colorSpace, colors: crescentColors as CFArray, locations: [0.0, 1.0]) {
            ctx.drawLinearGradient(
                crescent,
                start: CGPoint(x: center.x, y: dialRect.maxY),
                end: CGPoint(x: center.x, y: center.y),
                options: []
            )
        }
        ctx.restoreGState()

        // 3. Metallic frosted outer bezel rim.
        ctx.saveGState()
        let rimWidth = max(s * 0.015, 1.0)
        ctx.addEllipse(in: dialRect.insetBy(dx: rimWidth * 0.5, dy: rimWidth * 0.5))
        ctx.setLineWidth(rimWidth)
        ctx.replacePathWithStrokedPath()
        ctx.clip()

        let rimColors = [
            CGColor(srgbRed: 1.0, green: 1.0, blue: 1.0, alpha: 0.92),
            CGColor(srgbRed: 0.85, green: 0.90, blue: 0.98, alpha: 0.65),
            CGColor(srgbRed: 1.0, green: 1.0, blue: 1.0, alpha: 0.82)
        ]
        if let rimGrad = CGGradient(colorsSpace: colorSpace, colors: rimColors as CFArray, locations: [0.0, 0.55, 1.0]) {
            ctx.drawLinearGradient(
                rimGrad,
                start: CGPoint(x: center.x, y: dialRect.maxY),
                end: CGPoint(x: center.x, y: dialRect.minY),
                options: []
            )
        }
        ctx.restoreGState()

        // 4. Subtle degree tick marks around the inner compass perimeter.
        ctx.saveGState()
        ctx.setLineCap(.round)
        let tickCount = 36
        for i in 0..<tickCount {
            let angle = (CGFloat(i) / CGFloat(tickCount)) * (.pi * 2.0)
            let isMajor = (i % 3 == 0)
            let outerR = radius * 0.88
            let innerR = isMajor ? radius * 0.72 : radius * 0.80
            ctx.setStrokeColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: isMajor ? 0.86 : 0.45))
            ctx.setLineWidth(max(s * (isMajor ? 0.0065 : 0.004), 0.6))
            ctx.move(to: CGPoint(x: center.x + cos(angle) * innerR, y: center.y + sin(angle) * innerR))
            ctx.addLine(to: CGPoint(x: center.x + cos(angle) * outerR, y: center.y + sin(angle) * outerR))
            ctx.strokePath()
        }
        ctx.restoreGState()

        // 5. Classic Safari angled Red / White compass needle (45° NE / SW) with 3D two-facet bevel.
        ctx.saveGState()
        ctx.translateBy(x: center.x, y: center.y)
        ctx.rotate(by: .pi / 4.0) // +45° points toward top-right (NE) in unflipped CG space.

        let needleLen = radius * 0.78
        let needleHalfW = radius * 0.17

        // Drop shadow under needle.
        ctx.saveGState()
        ctx.setShadow(
            offset: CGSize(width: 0, height: -s * 0.005),
            blur: s * 0.014,
            color: CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.38)
        )
        let fullNeedle = CGMutablePath()
        fullNeedle.move(to: CGPoint(x: needleLen, y: 0))
        fullNeedle.addLine(to: CGPoint(x: 0, y: needleHalfW))
        fullNeedle.addLine(to: CGPoint(x: -needleLen, y: 0))
        fullNeedle.addLine(to: CGPoint(x: 0, y: -needleHalfW))
        fullNeedle.closeSubpath()
        ctx.addPath(fullNeedle)
        ctx.setFillColor(CGColor(srgbRed: 0.95, green: 0.25, blue: 0.22, alpha: 1.0))
        ctx.fillPath()
        ctx.restoreGState()

        // North-East (Red) upper bright facet.
        ctx.beginPath()
        ctx.move(to: CGPoint(x: needleLen, y: 0))
        ctx.addLine(to: CGPoint(x: 0, y: needleHalfW))
        ctx.addLine(to: CGPoint(x: 0, y: 0))
        ctx.closePath()
        ctx.setFillColor(CGColor(srgbRed: 1.00, green: 0.30, blue: 0.24, alpha: 1.0))
        ctx.fillPath()

        // North-East (Red) lower shaded facet.
        ctx.beginPath()
        ctx.move(to: CGPoint(x: needleLen, y: 0))
        ctx.addLine(to: CGPoint(x: 0, y: -needleHalfW))
        ctx.addLine(to: CGPoint(x: 0, y: 0))
        ctx.closePath()
        ctx.setFillColor(CGColor(srgbRed: 0.84, green: 0.15, blue: 0.13, alpha: 1.0))
        ctx.fillPath()

        // South-West (White) upper bright facet.
        ctx.beginPath()
        ctx.move(to: CGPoint(x: -needleLen, y: 0))
        ctx.addLine(to: CGPoint(x: 0, y: needleHalfW))
        ctx.addLine(to: CGPoint(x: 0, y: 0))
        ctx.closePath()
        ctx.setFillColor(CGColor(srgbRed: 1.00, green: 1.00, blue: 1.00, alpha: 1.0))
        ctx.fillPath()

        // South-West (Silver) lower shaded facet.
        ctx.beginPath()
        ctx.move(to: CGPoint(x: -needleLen, y: 0))
        ctx.addLine(to: CGPoint(x: 0, y: -needleHalfW))
        ctx.addLine(to: CGPoint(x: 0, y: 0))
        ctx.closePath()
        ctx.setFillColor(CGColor(srgbRed: 0.83, green: 0.86, blue: 0.90, alpha: 1.0))
        ctx.fillPath()

        // Centered metallic pivot pin.
        let pinR = radius * 0.115
        let pinRect = CGRect(x: -pinR, y: -pinR, width: pinR * 2, height: pinR * 2)
        ctx.setFillColor(CGColor(srgbRed: 0.96, green: 0.97, blue: 0.99, alpha: 1.0))
        ctx.fillEllipse(in: pinRect)
        ctx.setStrokeColor(CGColor(srgbRed: 0.15, green: 0.18, blue: 0.24, alpha: 0.35))
        ctx.setLineWidth(max(s * 0.004, 0.5))
        ctx.strokeEllipse(in: pinRect)

        ctx.restoreGState()
    }

    // MARK: - Layer Pill Badge (⌥ / ⌥⇧)

    private func drawLayerPillBadge(
        in ctx: CGContext,
        canvasRect: CGRect,
        squircleRect: CGRect,
        layer: DockLayer,
        scale s: CGFloat,
        colorSpace: CGColorSpace
    ) {
        guard let badgeText = layer.shortBadge else { return }

        let pillHeight = s * 0.168
        let pillWidth = layer == .option ? s * 0.255 : s * 0.355
        let pillOriginY = max(canvasRect.minY + s * 0.022, squircleRect.minY - pillHeight * 0.34)
        let pillRect = CGRect(
            x: squircleRect.midX - pillWidth * 0.5,
            y: pillOriginY,
            width: pillWidth,
            height: pillHeight
        )
        let pillPath = CGPath(
            roundedRect: pillRect,
            cornerWidth: pillHeight * 0.5,
            cornerHeight: pillHeight * 0.5,
            transform: nil
        )

        let bgColors: [CGColor]
        let borderColors: [CGColor]

        switch layer {
        case .option:
            bgColors = [
                CGColor(srgbRed: 0.18, green: 0.14, blue: 0.09, alpha: 0.92),
                CGColor(srgbRed: 0.10, green: 0.08, blue: 0.06, alpha: 0.95)
            ]
            borderColors = [
                CGColor(srgbRed: 1.00, green: 0.88, blue: 0.58, alpha: 0.96),
                CGColor(srgbRed: 0.95, green: 0.67, blue: 0.22, alpha: 0.92)
            ]
        case .optionShift:
            bgColors = [
                CGColor(srgbRed: 0.14, green: 0.09, blue: 0.24, alpha: 0.92),
                CGColor(srgbRed: 0.07, green: 0.12, blue: 0.22, alpha: 0.95)
            ]
            borderColors = [
                CGColor(srgbRed: 0.78, green: 0.48, blue: 1.00, alpha: 0.96),
                CGColor(srgbRed: 0.16, green: 0.86, blue: 0.98, alpha: 0.95)
            ]
        case .primary:
            return
        }

        // Shadow behind pill.
        ctx.saveGState()
        ctx.setShadow(
            offset: CGSize(width: 0, height: -s * 0.008),
            blur: s * 0.022,
            color: CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.45)
        )
        ctx.addPath(pillPath)
        ctx.setFillColor(bgColors[1])
        ctx.fillPath()
        ctx.restoreGState()

        // Frosted dark fill.
        ctx.saveGState()
        ctx.addPath(pillPath)
        ctx.clip()
        if let bgGrad = CGGradient(colorsSpace: colorSpace, colors: bgColors as CFArray, locations: [0.0, 1.0]) {
            ctx.drawLinearGradient(
                bgGrad,
                start: CGPoint(x: pillRect.midX, y: pillRect.maxY),
                end: CGPoint(x: pillRect.midX, y: pillRect.minY),
                options: []
            )
        }
        ctx.restoreGState()

        // Crisp tinted border around pill.
        ctx.saveGState()
        ctx.addPath(pillPath)
        ctx.setLineWidth(max(s * 0.015, 1.0))
        ctx.replacePathWithStrokedPath()
        ctx.clip()
        if let borderGrad = CGGradient(colorsSpace: colorSpace, colors: borderColors as CFArray, locations: [0.0, 1.0]) {
            ctx.drawLinearGradient(
                borderGrad,
                start: CGPoint(x: pillRect.minX, y: pillRect.maxY),
                end: CGPoint(x: pillRect.maxX, y: pillRect.minY),
                options: []
            )
        }
        ctx.restoreGState()

        // Legible badge text ("⌥" or "⌥⇧").
        let fontSize = s * 0.104
        let font = NSFont.systemFont(ofSize: fontSize, weight: .bold)
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: NSColor(srgbRed: 1.0, green: 1.0, blue: 1.0, alpha: 0.98)
        ]
        let attrStr = NSAttributedString(string: badgeText, attributes: attrs)
        let textSize = attrStr.size()
        let drawPoint = CGPoint(
            x: pillRect.midX - textSize.width * 0.5,
            y: pillRect.midY - textSize.height * 0.5
        )
        drawAttributedString(attrStr, at: drawPoint, cgContext: ctx)
    }

    // MARK: - Color Tonal Derivation

    private struct QuadrantPalette {
        let outer: CGColor
        let mid: CGColor
        let inner: CGColor
    }

    private func quadrantTonalColors(for color: ProfileColor, activity: ProfileActivityState) -> QuadrantPalette {
        let baseNS = color.nsColor.usingColorSpace(.sRGB) ?? NSColor(srgbRed: color.red, green: color.green, blue: color.blue, alpha: 1.0)
        var h: CGFloat = 0
        var sat: CGFloat = 0
        var bri: CGFloat = 0
        var alpha: CGFloat = 0
        baseNS.getHue(&h, saturation: &sat, brightness: &bri, alpha: &alpha)

        func hsbColor(_ h: CGFloat, _ s: CGFloat, _ b: CGFloat) -> CGColor {
            let clampedS = min(max(s, 0), 1)
            let clampedB = min(max(b, 0), 1)
            return NSColor(hue: h, saturation: clampedS, brightness: clampedB, alpha: 1.0)
                .usingColorSpace(.sRGB)?.cgColor
                ?? CGColor(srgbRed: color.red, green: color.green, blue: color.blue, alpha: 1.0)
        }

        switch activity {
        case .closed:
            // Dimmed & muted so closed profiles sit quietly.
            let mutedSat = sat * 0.34
            let mutedBri = max(bri * 0.46, 0.24)
            return QuadrantPalette(
                outer: hsbColor(h, mutedSat * 0.95, mutedBri * 1.12),
                mid: hsbColor(h, mutedSat, mutedBri),
                inner: hsbColor(h, mutedSat * 1.08, mutedBri * 0.80)
            )
        case .open:
            // Rich, vibrant profile color with smooth depth.
            let richSat = min(sat * 1.02, 1.0)
            return QuadrantPalette(
                outer: hsbColor(h, richSat * 0.88, min(bri * 1.06, 1.0)),
                mid: hsbColor(h, richSat, bri),
                inner: hsbColor(h, min(richSat * 1.08, 1.0), bri * 0.78)
            )
        case .focused:
            // Full luminous vibrancy — noticeably brighter and more radiant than .open.
            let vividSat = min(sat * 1.08, 1.0)
            return QuadrantPalette(
                outer: hsbColor(h, vividSat * 0.72, min(bri * 1.24 + 0.10, 1.0)),
                mid: hsbColor(h, vividSat * 0.95, min(bri * 1.14 + 0.04, 1.0)),
                inner: hsbColor(h, vividSat, min(bri * 0.96, 1.0))
            )
        }
    }

    // MARK: - AppKit Drawing Bridge into CGContext

    private func drawAttributedString(_ string: NSAttributedString, at point: CGPoint, cgContext: CGContext) {
        NSGraphicsContext.saveGraphicsState()
        let nsContext = NSGraphicsContext(cgContext: cgContext, flipped: false)
        NSGraphicsContext.current = nsContext
        string.draw(at: point)
        NSGraphicsContext.restoreGraphicsState()
    }

    private func drawNSImage(_ image: NSImage, in rect: CGRect, cgContext: CGContext) {
        NSGraphicsContext.saveGraphicsState()
        let nsContext = NSGraphicsContext(cgContext: cgContext, flipped: false)
        NSGraphicsContext.current = nsContext
        image.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1.0, respectFlipped: false, hints: [
            .interpolation: NSNumber(value: NSImageInterpolation.high.rawValue)
        ])
        NSGraphicsContext.restoreGraphicsState()
    }
}
