import AppKit
import CoreGraphics
import Foundation

/// Live hover and modifier state for Octofari's Dock icon.
public struct DockHoverState: Equatable, Sendable {
    public let isHovering: Bool
    public let hoveredQuadrant: Quadrant?
    public let activeLayer: DockLayer
    public let iconRectQuartz: CGRect?

    public static let idle = DockHoverState(
        isHovering: false,
        hoveredQuadrant: nil,
        activeLayer: .primary,
        iconRectQuartz: nil
    )

    public init(
        isHovering: Bool,
        hoveredQuadrant: Quadrant?,
        activeLayer: DockLayer,
        iconRectQuartz: CGRect? = nil
    ) {
        self.isHovering = isHovering
        self.hoveredQuadrant = hoveredQuadrant
        self.activeLayer = activeLayer
        self.iconRectQuartz = iconRectQuartz
    }
}

/// Monitors global mouse movement, modifier keys (`⌥`, `⌥⇧`), and clicks over Octofari's Dock icon
/// using an active session `CGEventTap`.
///
/// - Uses a coarse near-Dock hot-zone plus a 60 Hz refresh timer while near the Dock so Dock
///   Magnification updates `AXPosition`/`AXSize` smoothly while idle CPU remains ~0%.
/// - Swallows both `.leftMouseDown` and `.leftMouseUp` on plain, `⌥`, and `⌥⇧` clicks inside the
///   Dock icon so macOS never triggers "Option-click hides app" or steals focus to Octofari.
/// - Passes through `⌃`-click (context menu) and `⌘`-click (Reveal in Finder) untouched.
public final class DockInteractionMonitor: @unchecked Sendable {
    public typealias QuadrantClickHandler = @Sendable (DockLayer, Quadrant) -> Void
    public typealias HoverStateHandler = @Sendable (DockHoverState) -> Void

    private let locator: DockGeometryLocator
    private let callbackQueue: DispatchQueue
    private let pollQueue = DispatchQueue(label: "com.octofari.dock-interaction.poll", qos: .userInteractive)
    private let hotZoneMargin: CGFloat
    private let freshRectMaxAge: CFAbsoluteTime = 0.016

    private let stateLock = NSLock()
    private var eventTap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var hotZoneTimer: DispatchSourceTimer?

    private var lastCursorLocation: CGPoint = .zero
    private var optionPressed: Bool = false
    private var shiftPressed: Bool = false
    private var inHotZone: Bool = false
    private var swallowingMouseUp: Bool = false

    private var cachedIconRect: CGRect?
    private var cachedIconRectTimestamp: CFAbsoluteTime = 0

    private var cachedDisplayBounds: [CGRect] = []
    private var cachedDockOrientation: DockOrientation = .bottom
    private var cachedEnvironmentTimestamp: CFAbsoluteTime = 0

    private var lastPublishedHoverState: DockHoverState = .idle

    private var onQuadrantClick: QuadrantClickHandler?
    private var onHoverStateChange: HoverStateHandler?

    public init(
        locator: DockGeometryLocator = DockGeometryLocator(),
        hotZoneMargin: CGFloat = 180,
        callbackQueue: DispatchQueue = .main,
        onQuadrantClick: QuadrantClickHandler? = nil,
        onHoverStateChange: HoverStateHandler? = nil
    ) {
        self.locator = locator
        self.hotZoneMargin = hotZoneMargin
        self.callbackQueue = callbackQueue
        self.onQuadrantClick = onQuadrantClick
        self.onHoverStateChange = onHoverStateChange
    }

    deinit {
        stop()
    }

    /// Whether the active `CGEventTap` is currently installed and running.
    public var isRunning: Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        return eventTap != nil
    }

    /// Current published hover state.
    public var currentHoverState: DockHoverState {
        stateLock.lock()
        defer { stateLock.unlock() }
        return lastPublishedHoverState
    }

    /// Updates the click and hover callbacks.
    public func setHandlers(
        onQuadrantClick: QuadrantClickHandler?,
        onHoverStateChange: HoverStateHandler?
    ) {
        stateLock.lock()
        self.onQuadrantClick = onQuadrantClick
        self.onHoverStateChange = onHoverStateChange
        stateLock.unlock()
    }

    /// Starts the active `.cgSessionEventTap`. Returns `true` if successfully created and enabled,
    /// or `false` if Accessibility permission is not granted.
    @discardableResult
    public func start() -> Bool {
        stateLock.lock()
        if eventTap != nil {
            stateLock.unlock()
            return true
        }

        let mask: CGEventMask =
            (1 << CGEventType.leftMouseDown.rawValue) |
            (1 << CGEventType.leftMouseUp.rawValue) |
            (1 << CGEventType.flagsChanged.rawValue) |
            (1 << CGEventType.mouseMoved.rawValue)

        let userInfo = Unmanaged.passUnretained(self).toOpaque()
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: DockInteractionMonitor.eventTapCallback,
            userInfo: userInfo
        ) else {
            stateLock.unlock()
            return false
        }

        guard let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0) else {
            CFMachPortInvalidate(tap)
            stateLock.unlock()
            return false
        }

        // Seed current modifier state so holding ⌥ or ⌥⇧ before hover starts works immediately.
        let initialFlags = CGEventSource.flagsState(.combinedSessionState)
        optionPressed = initialFlags.contains(.maskAlternate)
        shiftPressed = initialFlags.contains(.maskShift)
        if let initialLocation = CGEvent(source: nil)?.location {
            lastCursorLocation = initialLocation
        }

        eventTap = tap
        runLoopSource = source
        stateLock.unlock()

        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        return true
    }

    /// Stops the event tap, cancels the 60 Hz hot-zone timer, and resets hover state to `.idle`.
    public func stop() {
        stateLock.lock()
        let tap = eventTap
        let source = runLoopSource
        let timer = hotZoneTimer

        eventTap = nil
        runLoopSource = nil
        hotZoneTimer = nil
        inHotZone = false
        swallowingMouseUp = false
        stateLock.unlock()

        timer?.cancel()

        if let tap {
            CGEvent.tapEnable(tap: tap, enable: false)
            CFMachPortInvalidate(tap)
        }
        if let source {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
        }

        publishHoverStateIfChanged(.idle)
    }

    /// Fallback for `NSApplicationDelegate.applicationShouldHandleReopen(_:hasVisibleWindows:)`
    /// when the event tap is temporarily unavailable. Maps the current pointer location against
    /// Octofari's live Dock icon rect.
    public func reopenFallbackQuadrant() -> Quadrant? {
        guard let location = CGEvent(source: nil)?.location,
              let rect = locator.liveIconRect() else {
            return nil
        }
        return QuadrantHitTester.quadrant(at: location, in: rect)
    }

    /// Returns the currently active `DockLayer` from live session modifier flags.
    public func currentModifierLayer() -> DockLayer {
        let flags = CGEventSource.flagsState(.combinedSessionState)
        return DockLayer.from(
            optionPressed: flags.contains(.maskAlternate),
            shiftPressed: flags.contains(.maskShift)
        )
    }

    // MARK: - CGEventTap Callback

    private static let eventTapCallback: CGEventTapCallBack = { _, type, event, userInfo in
        guard let userInfo else {
            return Unmanaged.passUnretained(event)
        }
        let monitor = Unmanaged<DockInteractionMonitor>.fromOpaque(userInfo).takeUnretainedValue()
        return monitor.handleEvent(type: type, event: event)
    }

    private func handleEvent(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            stateLock.lock()
            let tap = eventTap
            stateLock.unlock()
            if let tap {
                CGEvent.tapEnable(tap: tap, enable: true)
            }
            return Unmanaged.passUnretained(event)

        case .mouseMoved:
            handleMouseMoved(event)
            return Unmanaged.passUnretained(event)

        case .flagsChanged:
            handleFlagsChanged(event)
            return Unmanaged.passUnretained(event)

        case .leftMouseDown:
            return handleLeftMouseDown(event)

        case .leftMouseUp:
            return handleLeftMouseUp(event)

        default:
            return Unmanaged.passUnretained(event)
        }
    }

    private func handleMouseMoved(_ event: CGEvent) {
        let location = event.location
        let flags = event.flags
        let isNear = isPointInHotZone(location)

        stateLock.lock()
        lastCursorLocation = location
        optionPressed = flags.contains(.maskAlternate)
        shiftPressed = flags.contains(.maskShift)
        let wasInHotZone = inHotZone
        inHotZone = isNear
        stateLock.unlock()

        if isNear && !wasInHotZone {
            startHotZoneTimer()
            pollQueue.async { [weak self] in
                self?.refreshHoverState()
            }
        } else if !isNear && wasInHotZone {
            stopHotZoneTimer()
            publishHoverStateIfChanged(.idle)
        }
    }

    private func handleFlagsChanged(_ event: CGEvent) {
        let flags = event.flags
        let opt = flags.contains(.maskAlternate)
        let shift = flags.contains(.maskShift)

        stateLock.lock()
        let changed = (optionPressed != opt) || (shiftPressed != shift)
        optionPressed = opt
        shiftPressed = shift
        let activeHotZone = inHotZone
        let wasHovering = lastPublishedHoverState.isHovering
        stateLock.unlock()

        guard changed else { return }

        if activeHotZone || wasHovering {
            pollQueue.async { [weak self] in
                self?.refreshHoverState()
            }
        } else {
            publishHoverStateIfChanged(.idle)
        }
    }

    private func handleLeftMouseDown(_ event: CGEvent) -> Unmanaged<CGEvent>? {
        // Ignore non-primary mouse buttons.
        guard event.getIntegerValueField(.mouseEventButtonNumber) == 0 else {
            return Unmanaged.passUnretained(event)
        }

        let flags = event.flags
        // Pass through Control-click (Dock context menu) and Command-click (Reveal in Finder).
        if flags.contains(.maskControl) || flags.contains(.maskCommand) {
            return Unmanaged.passUnretained(event)
        }

        let location = event.location
        guard let iconRect = freshOrLiveIconRect(),
              let quadrant = QuadrantHitTester.quadrant(at: location, in: iconRect) else {
            return Unmanaged.passUnretained(event)
        }

        let layer = DockLayer.from(
            optionPressed: flags.contains(.maskAlternate),
            shiftPressed: flags.contains(.maskShift)
        )

        stateLock.lock()
        swallowingMouseUp = true
        let clickHandler = onQuadrantClick
        stateLock.unlock()

        if let clickHandler {
            callbackQueue.async {
                clickHandler(layer, quadrant)
            }
        }

        // Swallow .leftMouseDown so macOS never triggers Option-click hide or focuses Octofari.
        return nil
    }

    private func handleLeftMouseUp(_ event: CGEvent) -> Unmanaged<CGEvent>? {
        stateLock.lock()
        let shouldSwallow = swallowingMouseUp
        if shouldSwallow {
            swallowingMouseUp = false
        }
        stateLock.unlock()

        return shouldSwallow ? nil : Unmanaged.passUnretained(event)
    }

    // MARK: - Hot-Zone & 60 Hz Magnification Polling

    private func startHotZoneTimer() {
        stateLock.lock()
        if hotZoneTimer != nil {
            stateLock.unlock()
            return
        }
        let timer = DispatchSource.makeTimerSource(queue: pollQueue)
        timer.schedule(deadline: .now(), repeating: .milliseconds(16), leeway: .milliseconds(1))
        timer.setEventHandler { [weak self] in
            self?.refreshHoverState()
        }
        hotZoneTimer = timer
        stateLock.unlock()
        timer.resume()
    }

    private func stopHotZoneTimer() {
        stateLock.lock()
        let timer = hotZoneTimer
        hotZoneTimer = nil
        stateLock.unlock()
        timer?.cancel()
    }

    private func refreshHoverState() {
        let now = CFAbsoluteTimeGetCurrent()
        let rect = locator.liveIconRect()

        stateLock.lock()
        if let rect {
            cachedIconRect = rect
            cachedIconRectTimestamp = now
        }
        let cursor = lastCursorLocation
        let opt = optionPressed
        let shift = shiftPressed
        let stillInHotZone = inHotZone
        stateLock.unlock()

        guard stillInHotZone, let rect else {
            publishHoverStateIfChanged(.idle)
            return
        }

        if let quadrant = QuadrantHitTester.quadrant(at: cursor, in: rect) {
            let layer = DockLayer.from(optionPressed: opt, shiftPressed: shift)
            let state = DockHoverState(
                isHovering: true,
                hoveredQuadrant: quadrant,
                activeLayer: layer,
                iconRectQuartz: rect
            )
            publishHoverStateIfChanged(state)
        } else {
            publishHoverStateIfChanged(.idle)
        }
    }

    private func freshOrLiveIconRect() -> CGRect? {
        let now = CFAbsoluteTimeGetCurrent()
        stateLock.lock()
        let cached = cachedIconRect
        let age = now - cachedIconRectTimestamp
        stateLock.unlock()

        if let cached, age <= freshRectMaxAge {
            return cached
        }

        guard let live = locator.liveIconRect() else {
            return nil
        }

        stateLock.lock()
        cachedIconRect = live
        cachedIconRectTimestamp = now
        stateLock.unlock()
        return live
    }

    private func isPointInHotZone(_ point: CGPoint) -> Bool {
        let now = CFAbsoluteTimeGetCurrent()

        stateLock.lock()
        let knownRect = cachedIconRect
        var displays = cachedDisplayBounds
        var orientation = cachedDockOrientation
        let needsEnvRefresh = (now - cachedEnvironmentTimestamp) > 1.0 || displays.isEmpty
        stateLock.unlock()

        if let knownRect, QuadrantHitTester.isPoint(point, nearRect: knownRect, margin: hotZoneMargin) {
            return true
        }

        if needsEnvRefresh {
            displays = Self.activeDisplayBounds()
            orientation = locator.currentDockOrientation()
            stateLock.lock()
            cachedDisplayBounds = displays
            cachedDockOrientation = orientation
            cachedEnvironmentTimestamp = now
            stateLock.unlock()
        }

        for bounds in displays {
            if QuadrantHitTester.isPoint(point, nearDockEdge: orientation, inDisplayBounds: bounds, margin: hotZoneMargin) {
                return true
            }
        }
        return false
    }

    private func publishHoverStateIfChanged(_ newState: DockHoverState) {
        stateLock.lock()
        guard newState != lastPublishedHoverState else {
            stateLock.unlock()
            return
        }
        lastPublishedHoverState = newState
        let handler = onHoverStateChange
        stateLock.unlock()

        if let handler {
            callbackQueue.async {
                handler(newState)
            }
        }
    }

    private static func activeDisplayBounds() -> [CGRect] {
        var displayCount: UInt32 = 0
        guard CGGetActiveDisplayList(0, nil, &displayCount) == .success, displayCount > 0 else {
            return [CGDisplayBounds(CGMainDisplayID())]
        }
        var displayIDs = Array(repeating: CGDirectDisplayID(0), count: Int(displayCount))
        guard CGGetActiveDisplayList(displayCount, &displayIDs, &displayCount) == .success else {
            return [CGDisplayBounds(CGMainDisplayID())]
        }
        return displayIDs.prefix(Int(displayCount)).map { CGDisplayBounds($0) }
    }
}
