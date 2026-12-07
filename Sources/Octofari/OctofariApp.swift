import AppKit
import OctofariCore
import SwiftUI

@main
enum OctofariMain {
    static func main() {
        let arguments = CommandLine.arguments

        // Build-time helper: export AppIcon.icns for Octofari.app bundle.
        if let flagIndex = arguments.firstIndex(of: "--export-icns"),
           arguments.indices.contains(flagIndex + 1) {
            let outputURL = URL(fileURLWithPath: arguments[flagIndex + 1])
            do {
                let exporter = AppIconExporter()
                try exporter.exportICNS(to: outputURL)
                print("Exported AppIcon.icns to \(outputURL.path)")
                Foundation.exit(0)
            } catch {
                fputs("Failed to export AppIcon.icns: \(error.localizedDescription)\n", stderr)
                Foundation.exit(1)
            }
        }

        // Verification helper: render Dock icon states and SwiftUI ConfigurationWindowView previews.
        if let flagIndex = arguments.firstIndex(of: "--render-previews"),
           arguments.indices.contains(flagIndex + 1) {
            let outputDir = URL(fileURLWithPath: arguments[flagIndex + 1], isDirectory: true)
            let app = NSApplication.shared
            app.setActivationPolicy(.prohibited)
            MainActor.assumeIsolated {
                do {
                    try PreviewRenderer.renderAll(to: outputDir)
                    print("Rendered previews to \(outputDir.path)")
                    Foundation.exit(0)
                } catch {
                    fputs("Failed to render previews: \(error.localizedDescription)\n", stderr)
                    Foundation.exit(1)
                }
            }
        }

        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        MainActor.assumeIsolated {
            let delegate = OctofariAppDelegate()
            app.delegate = delegate
            withExtendedLifetime(delegate) {
                app.run()
            }
        }
    }
}

@MainActor
final class OctofariAppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private static let hasLaunchedBeforeKey = "com.octofari.hasLaunchedBefore.v1"

    private let permissionsManager = PermissionsManager()
    private let databaseReader = SafariProfileDatabaseReader()
    private lazy var profileWatcher = SafariProfileWatcher(reader: databaseReader)
    private lazy var windowController = SafariWindowController(
        openWindowProfileIDsProvider: { [databaseReader] in
            databaseReader.readOpenWindowProfileIDs()
        }
    )
    private let iconRenderer = SafariQuadrantIconRenderer()
    private let dockMonitor = DockInteractionMonitor()
    private let dockMenuBuilder = DockMenuBuilder()
    private let viewModel: OctofariViewModel

    private var configWindow: NSWindow?
    private var hoverState: DockHoverState = .idle
    private var lastRenderedIconState: DockIconState?
    private var hasPromptedAccessibility = false
    private var activityTimer: Timer?
    private var permissionsTimer: Timer?
    private var workspaceObservers: [NSObjectProtocol] = []

    override init() {
        self.viewModel = OctofariViewModel()
        super.init()
        configureViewModelCallbacks()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        setupMainMenu()
        refreshPermissions()
        refreshProfiles()
        refreshActivityStates()
        updateDockIcon(force: true)

        startProfileWatching()
        startDockMonitoringIfPermitted()
        startTimersAndWorkspaceObservers()

        let hasLaunchedBefore = UserDefaults.standard.bool(forKey: Self.hasLaunchedBeforeKey)
        if !hasLaunchedBefore || !viewModel.permissions.isAccessibilityGranted || viewModel.profiles.isEmpty {
            UserDefaults.standard.set(true, forKey: Self.hasLaunchedBeforeKey)
            showConfigurationWindow()
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        dockMonitor.stop()
        profileWatcher.stopWatching()
        activityTimer?.invalidate()
        permissionsTimer?.invalidate()
        let center = NSWorkspace.shared.notificationCenter
        for observer in workspaceObservers {
            center.removeObserver(observer)
        }
        workspaceObservers.removeAll()
    }

    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
        dockMenuBuilder.buildMenu(viewModel: viewModel) { [weak self] in
            self?.showConfigurationWindow()
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        // Fallback click routing when the active CGEventTap isn't intercepting (e.g. before Accessibility).
        if viewModel.permissions.isAccessibilityGranted,
           let quadrant = dockMonitor.reopenFallbackQuadrant() {
            let flags = NSEvent.modifierFlags
            let layer = DockLayer.from(
                optionPressed: flags.contains(.option),
                shiftPressed: flags.contains(.shift)
            )
            handleQuadrantClick(layer: layer, quadrant: quadrant)
            return false
        }

        showConfigurationWindow()
        return true
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        // Stay alive in the Dock after the configuration window is closed.
        false
    }

    // MARK: - Wiring

    private func configureViewModelCallbacks() {
        viewModel.onOpenSafariProfilesSettings = { [weak self] in
            self?.windowController.openSafariProfilesSettings()
        }
        viewModel.onRequestAccessibility = { [weak self] in
            guard let self else { return }
            // First click: trigger macOS's native Accessibility prompt, which registers Octofari
            // in System Settings -> Accessibility and offers macOS's own "Open System Settings"
            // button without System Settings stealing focus prematurely.
            // Subsequent clicks: open System Settings directly (macOS suppresses repeat prompts).
            self.permissionsManager.requestAccessibilityPrompt()
            if self.hasPromptedAccessibility {
                self.permissionsManager.openAccessibilitySettings()
            } else {
                self.hasPromptedAccessibility = true
            }
        }
        viewModel.onOpenAccessibilitySettings = { [weak self] in
            self?.permissionsManager.openAccessibilitySettings()
        }
        viewModel.onOpenFullDiskAccessSettings = { [weak self] in
            self?.permissionsManager.openFullDiskAccessSettings()
        }
        viewModel.onRevealAppInFinder = { [weak self] in
            self?.permissionsManager.revealAppInFinder()
        }
        viewModel.onLaunchProfile = { [weak self] profile in
            self?.launchProfile(profile)
        }
        viewModel.onRefreshProfiles = { [weak self] in
            self?.refreshPermissions()
            self?.refreshProfiles()
            self?.refreshActivityStates()
        }
        viewModel.onSlotAssignmentChanged = { [weak self] _ in
            self?.updateDockIcon(force: false)
        }
    }

    private func startProfileWatching() {
        profileWatcher.startWatching { [weak self] profiles in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.viewModel.updateProfiles(profiles)
                self.refreshActivityStates()
                self.updateDockIcon(force: false)
            }
        }
    }

    private func startDockMonitoringIfPermitted() {
        guard viewModel.permissions.isAccessibilityGranted, !dockMonitor.isRunning else { return }

        dockMonitor.setHandlers(
            onQuadrantClick: { [weak self] layer, quadrant in
                Task { @MainActor [weak self] in
                    self?.handleQuadrantClick(layer: layer, quadrant: quadrant)
                }
            },
            onHoverStateChange: { [weak self] newState in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.hoverState = newState
                    self.updateDockIcon(force: false)
                }
            }
        )
        _ = dockMonitor.start()
    }

    private func startTimersAndWorkspaceObservers() {
        let activityTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refreshActivityStates()
            }
        }
        activityTimer.tolerance = 0.25
        self.activityTimer = activityTimer

        let permissionsTimer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.pollPermissionsIfNeeded()
            }
        }
        permissionsTimer.tolerance = 0.4
        self.permissionsTimer = permissionsTimer

        let center = NSWorkspace.shared.notificationCenter
        let names: [NSNotification.Name] = [
            NSWorkspace.didActivateApplicationNotification,
            NSWorkspace.didLaunchApplicationNotification,
            NSWorkspace.didTerminateApplicationNotification
        ]
        for name in names {
            let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.refreshActivityStates()
                }
            }
            workspaceObservers.append(token)
        }
    }

    // MARK: - Refresh & Actions

    private func refreshPermissions() {
        let snapshot = permissionsManager.currentSnapshot()
        let previous = viewModel.permissions
        viewModel.updatePermissions(snapshot)

        if snapshot.isAccessibilityGranted && !dockMonitor.isRunning {
            startDockMonitoringIfPermitted()
        }
        if snapshot.isFullDiskAccessGranted && !previous.isFullDiskAccessGranted {
            refreshProfiles()
        }
    }

    private func pollPermissionsIfNeeded() {
        if viewModel.permissions.isFullyGranted { return }
        refreshPermissions()
    }

    private func refreshProfiles() {
        let profiles = profileWatcher.loadProfiles()
        viewModel.updateProfiles(profiles)
        updateDockIcon(force: false)
    }

    private func refreshActivityStates() {
        guard !viewModel.profiles.isEmpty else {
            if !viewModel.activityStates.isEmpty {
                viewModel.updateActivityStates([:])
                updateDockIcon(force: false)
            }
            return
        }
        let states = windowController.activityStates(for: viewModel.profiles)
        if states != viewModel.activityStates {
            viewModel.updateActivityStates(states)
            updateDockIcon(force: false)
        }
    }

    private func handleQuadrantClick(layer: DockLayer, quadrant: Quadrant) {
        let coord = SlotCoordinate(layer: layer, quadrant: quadrant)
        if let profile = viewModel.profile(at: coord) {
            launchProfile(profile)
        } else {
            // Clicking an empty quadrant opens Configuration (where user can assign or add Safari profiles).
            viewModel.selectedLayer = layer
            showConfigurationWindow()
        }
    }

    private func launchProfile(_ profile: SafariProfile) {
        let controller = windowController
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            controller.focusOrLaunch(profile: profile)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                self?.refreshActivityStates()
            }
        }
    }

    private func updateDockIcon(force: Bool) {
        let activeLayer: DockLayer = hoverState.isHovering ? hoverState.activeLayer : .primary
        let hoveredQuadrant: Quadrant? = hoverState.isHovering ? hoverState.hoveredQuadrant : nil
        let iconState = viewModel.dockIconState(for: activeLayer, hoveredQuadrant: hoveredQuadrant)

        if !force, iconState == lastRenderedIconState {
            return
        }
        lastRenderedIconState = iconState
        let image = iconRenderer.renderIcon(state: iconState, size: CGSize(width: 256, height: 256))
        NSApplication.shared.applicationIconImage = image
    }

    // MARK: - Configuration Window & Menu Bar

    @objc private func showConfigurationWindow() {
        if let existing = configWindow {
            existing.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let rootView = ConfigurationWindowView(viewModel: viewModel)
        let hostingController = NSHostingController(rootView: rootView)
        let window = NSWindow(contentViewController: hostingController)
        window.title = "Octofari"
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
        window.titlebarAppearsTransparent = true
        window.isReleasedWhenClosed = false
        window.setContentSize(NSSize(width: 580, height: 680))
        window.minSize = NSSize(width: 500, height: 560)
        window.center()
        window.delegate = self

        configWindow = window
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func setupMainMenu() {
        let mainMenu = NSMenu()
        let appMenuItem = NSMenuItem()
        mainMenu.addItem(appMenuItem)

        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "About Octofari", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        let settingsItem = NSMenuItem(title: "Configure Octofari…", action: #selector(showConfigurationWindow), keyEquivalent: ",")
        settingsItem.target = self
        appMenu.addItem(settingsItem)
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Hide Octofari", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        appMenu.addItem(withTitle: "Quit Octofari", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appMenuItem.submenu = appMenu

        let windowMenuItem = NSMenuItem()
        mainMenu.addItem(windowMenuItem)
        let windowMenu = NSMenu(title: "Window")
        windowMenu.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        windowMenuItem.submenu = windowMenu

        NSApp.mainMenu = mainMenu
    }
}

// MARK: - Visual Preview Renderer (for CI & Visual Verification)

@MainActor
private enum PreviewRenderer {
    static func renderAll(to directory: URL) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        let sampleProfiles: [SafariProfile] = [
            SafariProfile(id: "DefaultProfile", name: "Personal", color: .blue, symbolName: "person.fill", isDefault: true, orderIndex: 0),
            SafariProfile(id: "work", name: "Work", color: .purple, symbolName: "briefcase.fill", orderIndex: 1),
            SafariProfile(id: "dev", name: "Dev", color: .green, symbolName: "hammer.fill", orderIndex: 2),
            SafariProfile(id: "finance", name: "Finance", color: .orange, symbolName: "creditcard.fill", orderIndex: 3),
            SafariProfile(id: "research", name: "Research", color: .teal, symbolName: "book.fill", orderIndex: 4),
            SafariProfile(id: "shopping", name: "Shopping", color: .pink, symbolName: "bag.fill", orderIndex: 5)
        ]

        // 1. Render 2x3 Dock Icon states contact sheet.
        let renderer = SafariQuadrantIconRenderer()
        let iconStates: [(String, DockIconState)] = [
            ("Layer 1 — Focused & Open", DockIconState(
                layer: .primary,
                topLeft: .init(profile: sampleProfiles[0], activity: .focused),
                topRight: .init(profile: sampleProfiles[1], activity: .open),
                bottomLeft: .init(profile: sampleProfiles[2], activity: .closed),
                bottomRight: .init(profile: sampleProfiles[3], activity: .open)
            )),
            ("Layer 1 — All Closed", DockIconState(
                layer: .primary,
                topLeft: .init(profile: sampleProfiles[0], activity: .closed),
                topRight: .init(profile: sampleProfiles[1], activity: .closed),
                bottomLeft: .init(profile: sampleProfiles[2], activity: .closed),
                bottomRight: .init(profile: sampleProfiles[3], activity: .closed)
            )),
            ("Layer 2 (⌥) — Hovering TL", DockIconState(
                layer: .option,
                topLeft: .init(profile: sampleProfiles[4], activity: .open, isHovered: true),
                topRight: .init(profile: sampleProfiles[5], activity: .closed),
                bottomLeft: .init(profile: nil, activity: .closed),
                bottomRight: .init(profile: nil, activity: .closed)
            )),
            ("Layer 3 (⌥⇧) — Overflow", DockIconState(
                layer: .optionShift,
                topLeft: .init(profile: SafariProfile(id: "p9", name: "Design", color: .yellow, symbolName: "paintbrush.fill"), activity: .focused),
                topRight: .init(profile: SafariProfile(id: "p10", name: "Social", color: .red, symbolName: "bubble.left.fill"), activity: .open),
                bottomLeft: .init(profile: SafariProfile(id: "p11", name: "Travel", color: .mint, symbolName: "airplane"), activity: .closed),
                bottomRight: .init(profile: SafariProfile(id: "p12", name: "Archive", color: .brown, symbolName: "archivebox.fill"), activity: .closed)
            )),
            ("Partial (<4 Profiles)", DockIconState(
                layer: .primary,
                topLeft: .init(profile: sampleProfiles[0], activity: .focused),
                topRight: .init(profile: sampleProfiles[1], activity: .closed),
                bottomLeft: .init(profile: nil, activity: .closed),
                bottomRight: .init(profile: nil, activity: .closed)
            )),
            ("Empty State (0 Profiles)", DockIconState(
                layer: .primary,
                topLeft: .init(profile: nil, activity: .closed),
                topRight: .init(profile: nil, activity: .closed),
                bottomLeft: .init(profile: nil, activity: .closed),
                bottomRight: .init(profile: nil, activity: .closed)
            ))
        ]

        let contactSheet = renderIconContactSheet(items: iconStates, renderer: renderer)
        try AppIconExporter().savePNG(contactSheet, to: directory.appendingPathComponent("dock-icon-states.png"))

        // 2. Render SwiftUI ConfigurationWindowView previews (6 profiles with overflow + empty state).
        let grantedPerms = PermissionsSnapshot(accessibility: .granted, fullDiskAccess: .granted)
        let suiteName = "com.octofari.preview.\(UUID().uuidString)"
        let previewDefaults = UserDefaults(suiteName: suiteName)!
        defer { previewDefaults.removePersistentDomain(forName: suiteName) }

        let populatedVM = OctofariViewModel(
            profiles: sampleProfiles,
            slotStore: SlotAssignmentStore(defaults: previewDefaults, key: "populated"),
            defaults: previewDefaults,
            permissions: grantedPerms,
            activityStates: [
                "DefaultProfile": .focused,
                "work": .open,
                "dev": .closed,
                "finance": .open,
                "research": .closed,
                "shopping": .closed
            ]
        )
        try renderSwiftUIView(
            ConfigurationWindowView(viewModel: populatedVM).frame(width: 580, height: 680),
            size: NSSize(width: 580, height: 680),
            to: directory.appendingPathComponent("config-ui-populated.png")
        )

        let emptyVM = OctofariViewModel(
            profiles: [],
            slotStore: SlotAssignmentStore(defaults: previewDefaults, key: "empty"),
            defaults: previewDefaults,
            permissions: PermissionsSnapshot(accessibility: .denied, fullDiskAccess: .denied)
        )
        try renderSwiftUIView(
            ConfigurationWindowView(viewModel: emptyVM).frame(width: 580, height: 640),
            size: NSSize(width: 580, height: 640),
            to: directory.appendingPathComponent("config-ui-empty-onboarding.png")
        )
    }

    private static func renderSwiftUIView<V: View>(_ view: V, size: NSSize, to url: URL) throws {
        let hostingView = NSHostingView(rootView: view.background(Color(nsColor: .windowBackgroundColor)))
        hostingView.frame = NSRect(origin: .zero, size: size)
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.appearance = NSAppearance(named: .darkAqua)
        window.contentView = hostingView
        hostingView.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        hostingView.layoutSubtreeIfNeeded()

        guard let rep = hostingView.bitmapImageRepForCachingDisplay(in: hostingView.bounds) else {
            throw AppIconExportError.imageEncodingFailed
        }
        hostingView.cacheDisplay(in: hostingView.bounds, to: rep)
        guard let pngData = rep.representation(using: .png, properties: [:]) else {
            throw AppIconExportError.imageEncodingFailed
        }
        try pngData.write(to: url, options: .atomic)
    }

    private static func renderIconContactSheet(
        items: [(String, DockIconState)],
        renderer: SafariQuadrantIconRenderer
    ) -> NSImage {
        let cols = 3
        let rows = 2
        let tileSize: CGFloat = 256
        let cellW: CGFloat = 320
        let cellH: CGFloat = 330
        let padding: CGFloat = 32
        let totalW = CGFloat(cols) * cellW + padding * 2
        let totalH = CGFloat(rows) * cellH + padding * 2

        let image = NSImage(size: NSSize(width: totalW, height: totalH))
        image.lockFocus()

        NSColor(srgbRed: 0.11, green: 0.11, blue: 0.13, alpha: 1.0).setFill()
        NSBezierPath(rect: NSRect(x: 0, y: 0, width: totalW, height: totalH)).fill()

        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 16, weight: .semibold),
            .foregroundColor: NSColor.white.withAlphaComponent(0.92)
        ]

        for (index, (label, state)) in items.enumerated() {
            let col = index % cols
            let row = index / cols
            let cellX = padding + CGFloat(col) * cellW
            let cellY = totalH - padding - CGFloat(row + 1) * cellH

            let icon = renderer.renderIcon(state: state, size: CGSize(width: tileSize, height: tileSize))
            let iconRect = NSRect(
                x: cellX + (cellW - tileSize) / 2,
                y: cellY + 46,
                width: tileSize,
                height: tileSize
            )
            icon.draw(in: iconRect)

            let attributed = NSAttributedString(string: label, attributes: attrs)
            let textSize = attributed.size()
            let textPoint = NSPoint(
                x: cellX + (cellW - textSize.width) / 2,
                y: cellY + 14
            )
            attributed.draw(at: textPoint)
        }

        image.unlockFocus()
        return image
    }
}
