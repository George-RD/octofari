import AppKit
import SwiftUI

/// Main macOS configuration and onboarding window for Octofari.
public struct ConfigurationWindowView: View {
    @Bindable private var viewModel: OctofariViewModel
    @State private var hoveredQuadrant: Quadrant?

    public init(viewModel: OctofariViewModel) {
        self.viewModel = viewModel
    }

    public var body: some View {
        VStack(spacing: 0) {
            headerSection
                .padding(.horizontal, 24)
                .padding(.top, 20)
                .padding(.bottom, 14)

            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 18) {
                    if !viewModel.permissions.isFullyGranted {
                        PermissionsStepperBanner(viewModel: viewModel)
                    }

                    if viewModel.isEmptyProfilesState {
                        EmptyProfilesOnboardingView(viewModel: viewModel)
                    } else {
                        if viewModel.showOverflowLayers {
                            OverflowLayerTabBar(viewModel: viewModel)
                        }

                        InteractiveQuadrantPreview(
                            viewModel: viewModel,
                            hoveredQuadrant: $hoveredQuadrant
                        )

                        ProfileTraySection(viewModel: viewModel)
                    }
                }
                .padding(.horizontal, 24)
                .padding(.vertical, 6)
            }

            Divider()
                .opacity(0.6)

            footerSection
                .padding(.horizontal, 24)
                .padding(.vertical, 14)
        }
        .frame(minWidth: 520, idealWidth: 560, minHeight: 580, idealHeight: 640)
        .background(.windowBackground)
    }

    // MARK: - Header

    private var headerSection: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Octofari")
                    .font(.title2.weight(.semibold))
                Text(headerSubtitle)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            Button {
                viewModel.refreshProfiles()
            } label: {
                Label("Refresh", systemImage: "arrow.clockwise")
                    .labelStyle(.iconOnly)
            }
            .buttonStyle(.bordered)
            .controlSize(.regular)
            .help("Refresh Safari profiles and window states")
        }
    }

    private var headerSubtitle: String {
        let count = viewModel.profiles.count
        if count == 0 {
            return "4-quadrant Dock launcher for Safari profiles"
        } else if count == 1 {
            return "1 Safari profile detected · Drag quadrants to arrange"
        } else {
            return "\(count) Safari profiles detected · Drag quadrants to swap"
        }
    }

    // MARK: - Footer

    private var footerSection: some View {
        VStack(spacing: 10) {
            if !viewModel.dismissedNativeSafariTip {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "info.circle.fill")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .padding(.top, 1)

                    Text("Tip: macOS prevents hiding Safari's native Dock icon while Safari is running—you can unpin Safari from your Dock and keep Octofari pinned instead.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)

                    Spacer(minLength: 4)

                    Button {
                        withAnimation(.easeOut(duration: 0.2)) {
                            viewModel.dismissNativeSafariTip()
                        }
                    } label: {
                        Image(systemName: "xmark")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.tertiary)
                    }
                    .buttonStyle(.plain)
                    .help("Dismiss tip")
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.primary.opacity(0.045))
                )
            }

            HStack {
                if viewModel.showOverflowLayers {
                    Text("Hold ⌥ or ⌥⇧ while clicking the Dock icon for overflow layers")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Spacer()

                Button("Safari Profiles Settings…") {
                    viewModel.openSafariProfilesSettings()
                }
                .buttonStyle(.bordered)
                .controlSize(.regular)
            }
        }
    }
}

// MARK: - Permissions Stepper Banner

private struct PermissionsStepperBanner: View {
    let viewModel: OctofariViewModel
    @State private var copiedSafariPath = false

    private static let safariFolderPath = "~/Library/Containers/com.apple.Safari/Data/Library/Safari"

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "checkmark.shield.fill")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(.tint)
                Text("Permissions Setup")
                    .font(.headline)
                Spacer()
                Text(progressLabel)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
            }

            VStack(spacing: 10) {
                PermissionRow(
                    stepNumber: 1,
                    title: "Accessibility",
                    badge: "Required",
                    description: "Enables Dock quadrant hover, Option-click interception, and Safari profile switching.",
                    isGranted: viewModel.permissions.isAccessibilityGranted,
                    actionTitle: "Grant Accessibility"
                ) {
                    viewModel.requestAccessibility()
                }

                Divider()
                    .opacity(0.5)

                PermissionRow(
                    stepNumber: 2,
                    title: "Safari Folder Access",
                    badge: "Recommended",
                    description: "Reads exact Safari profile colors & symbols. When macOS prompts, click \"Choose Folders\" and grant only Safari's folder (⌘⇧G → paste path)—no full-disk bypass needed.",
                    isGranted: viewModel.permissions.isFullDiskAccessGranted,
                    actionTitle: "Open Settings"
                ) {
                    viewModel.openFullDiskAccessSettings()
                }

                if !viewModel.permissions.isFullDiskAccessGranted {
                    HStack(spacing: 8) {
                        Image(systemName: "folder")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Text(Self.safariFolderPath)
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer()
                        Button(copiedSafariPath ? "Copied!" : "Copy Path") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(Self.safariFolderPath, forType: .string)
                            copiedSafariPath = true
                            DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
                                copiedSafariPath = false
                            }
                        }
                        .controlSize(.small)
                        .buttonStyle(.bordered)
                    }
                    .padding(.leading, 38)
                }

                Divider()
                    .opacity(0.5)

                HStack(spacing: 8) {
                    Image(systemName: "arrow.up.forward.app")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text("Don't see Octofari in System Settings? Reveal it in Finder and drag it into the list.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Reveal App") {
                        viewModel.revealAppInFinder()
                    }
                    .controlSize(.small)
                    .buttonStyle(.bordered)
                }
            }
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(.regularMaterial)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
        )
    }

    private var progressLabel: String {
        let granted = (viewModel.permissions.isAccessibilityGranted ? 1 : 0)
            + (viewModel.permissions.isFullDiskAccessGranted ? 1 : 0)
        return "\(granted) of 2 granted"
    }
}

private struct PermissionRow: View {
    let stepNumber: Int
    let title: String
    let badge: String
    let description: String
    let isGranted: Bool
    let actionTitle: String
    let action: () -> Void

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            ZStack {
                Circle()
                    .fill(isGranted ? Color.green.opacity(0.18) : Color.accentColor.opacity(0.14))
                    .frame(width: 26, height: 26)
                if isGranted {
                    Image(systemName: "checkmark")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.green)
                } else {
                    Text("\(stepNumber)")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.tint)
                }
            }

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(title)
                        .font(.subheadline.weight(.semibold))
                    Text(badge)
                        .font(.caption2.weight(.medium))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(
                            Capsule()
                                .fill(isGranted ? Color.green.opacity(0.14) : Color.secondary.opacity(0.14))
                        )
                        .foregroundStyle(isGranted ? .green : .secondary)
                }
                Text(description)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 8)

            if isGranted {
                Text("Granted")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.green)
            } else {
                Button(actionTitle, action: action)
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
            }
        }
    }
}

// MARK: - Empty State Onboarding

private struct EmptyProfilesOnboardingView: View {
    let viewModel: OctofariViewModel

    var body: some View {
        VStack(spacing: 16) {
            ZStack {
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [Color.accentColor.opacity(0.18), Color.accentColor.opacity(0.06)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: 72, height: 72)

                Image(systemName: "safari.fill")
                    .font(.system(size: 34))
                    .foregroundStyle(.tint)
            }

            VStack(spacing: 6) {
                Text("No Safari Profiles Found")
                    .font(.title3.weight(.semibold))
                Text("Create profiles in Safari (Safari → Settings → Profiles) and Octofari will automatically arrange them into your 4-quadrant Dock icon.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 400)
            }

            HStack(spacing: 10) {
                Button {
                    viewModel.openSafariProfilesSettings()
                } label: {
                    Label("Open Safari Profiles Settings", systemImage: "safari")
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)

                if !viewModel.permissions.isFullDiskAccessGranted {
                    Button("Grant Full Disk Access") {
                        viewModel.openFullDiskAccessSettings()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.large)
                }
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 36)
        .padding(.horizontal, 24)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(.regularMaterial)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
        )
    }
}

// MARK: - Overflow Layer Tabs

private struct OverflowLayerTabBar: View {
    @Bindable var viewModel: OctofariViewModel
    @State private var targetedLayer: DockLayer?

    var body: some View {
        HStack(spacing: 6) {
            ForEach(DockLayer.allCases, id: \.self) { layer in
                let isSelected = viewModel.selectedLayer == layer
                let isTargeted = targetedLayer == layer

                Button {
                    withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
                        viewModel.selectedLayer = layer
                    }
                } label: {
                    HStack(spacing: 5) {
                        Text(layer.displayTitle)
                            .font(.caption.weight(isSelected ? .semibold : .medium))
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 7)
                    .padding(.horizontal, 8)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(tabFill(isSelected: isSelected, isTargeted: isTargeted))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(
                                isTargeted ? Color.accentColor : Color.clear,
                                lineWidth: 1.5
                            )
                    )
                }
                .buttonStyle(.plain)
                .foregroundStyle(isSelected ? .primary : .secondary)
                .dropDestination(for: String.self) { items, _ in
                    guard let payload = items.first else { return false }
                    return viewModel.handleDrop(payload: payload, onto: layer)
                } isTargeted: { targeted in
                    targetedLayer = targeted ? layer : (targetedLayer == layer ? nil : targetedLayer)
                }
            }
        }
        .padding(4)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(Color.primary.opacity(0.06))
        )
    }

    private func tabFill(isSelected: Bool, isTargeted: Bool) -> Color {
        if isTargeted {
            return Color.accentColor.opacity(0.18)
        }
        if isSelected {
            return Color(nsColor: .controlBackgroundColor)
        }
        return .clear
    }
}

// MARK: - Interactive 4-Quadrant Icon Preview

private struct InteractiveQuadrantPreview: View {
    let viewModel: OctofariViewModel
    @Binding var hoveredQuadrant: Quadrant?

    private let iconSize: CGFloat = 264
    private let cornerRadius: CGFloat = 58

    var body: some View {
        VStack(spacing: 10) {
            ZStack {
                VStack(spacing: 2) {
                    HStack(spacing: 2) {
                        quadrantTile(for: .topLeft)
                        quadrantTile(for: .topRight)
                    }
                    HStack(spacing: 2) {
                        quadrantTile(for: .bottomLeft)
                        quadrantTile(for: .bottomRight)
                    }
                }
                .background(Color.black.opacity(0.28))
                .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.22), lineWidth: 1.25)
                )
                .shadow(color: Color.black.opacity(0.22), radius: 18, x: 0, y: 10)

                SafariCompassCenterBadge()
                    .allowsHitTesting(false)

                if let badge = viewModel.selectedLayer.shortBadge {
                    VStack {
                        HStack {
                            Spacer()
                            Text(badge)
                                .font(.caption.weight(.bold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(
                                    Capsule()
                                        .fill(Color.black.opacity(0.65))
                                )
                                .padding(12)
                        }
                        Spacer()
                    }
                    .allowsHitTesting(false)
                }
            }
            .frame(width: iconSize, height: iconSize)

            Text("Drag any quadrant onto another to swap · Click an empty quadrant to assign")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 6)
    }

    private func quadrantTile(for quadrant: Quadrant) -> some View {
        let coord = SlotCoordinate(layer: viewModel.selectedLayer, quadrant: quadrant)
        return QuadrantTileView(
            viewModel: viewModel,
            coordinate: coord,
            isHovered: hoveredQuadrant == quadrant,
            onHoverChange: { hovering in
                hoveredQuadrant = hovering ? quadrant : (hoveredQuadrant == quadrant ? nil : hoveredQuadrant)
            }
        )
    }
}

private struct QuadrantTileView: View {
    let viewModel: OctofariViewModel
    let coordinate: SlotCoordinate
    let isHovered: Bool
    let onHoverChange: (Bool) -> Void

    @State private var isDropTargeted = false
    @State private var showingAssignPopover = false

    private var profile: SafariProfile? {
        viewModel.profile(at: coordinate)
    }

    private var activity: ProfileActivityState {
        profile.map { viewModel.activityState(for: $0) } ?? .closed
    }

    var body: some View {
        Group {
            if let profile {
                occupiedContent(profile: profile)
                    .draggable(OctofariViewModel.DragPayload.slot(coordinate).rawValue) {
                        DragBadgePreview(profile: profile)
                    }
                    .contextMenu {
                        Button("Launch / Focus \(profile.name)") {
                            viewModel.launchProfile(profile)
                        }
                        Divider()
                        Button("Clear Quadrant", role: .destructive) {
                            viewModel.clearSlot(coordinate)
                        }
                        Button("Open Safari Profiles Settings…") {
                            viewModel.openSafariProfilesSettings()
                        }
                    }
            } else {
                emptyContent
                    .onTapGesture {
                        showingAssignPopover = true
                    }
                    .popover(isPresented: $showingAssignPopover, arrowEdge: .bottom) {
                        EmptyQuadrantAssignPopover(
                            viewModel: viewModel,
                            target: coordinate,
                            isPresented: $showingAssignPopover
                        )
                    }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(
            Rectangle()
                .strokeBorder(
                    isDropTargeted ? Color.white : (isHovered ? Color.white.opacity(0.4) : Color.clear),
                    lineWidth: isDropTargeted ? 3 : 1.5
                )
        )
        .scaleEffect(isDropTargeted ? 0.96 : 1.0)
        .animation(.easeOut(duration: 0.14), value: isDropTargeted)
        .onHover(perform: onHoverChange)
        .dropDestination(for: String.self) { items, _ in
            guard let payload = items.first else { return false }
            return viewModel.handleDrop(payload: payload, onto: coordinate)
        } isTargeted: { targeted in
            isDropTargeted = targeted
        }
    }

    private func occupiedContent(profile: SafariProfile) -> some View {
        let fg: Color = profile.color.isLightColor ? Color.black.opacity(0.85) : .white
        let baseColor = profile.color.swiftUIColor

        return ZStack {
            LinearGradient(
                colors: [baseColor.opacity(0.92), baseColor],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

            VStack(spacing: 5) {
                profileGlyph(for: profile)
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(fg)

                Text(profile.name)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(fg)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .padding(.horizontal, 10)

                statusPill(activity: activity, foreground: fg)
            }
            .padding(8)
        }
    }

    private var emptyContent: some View {
        ZStack {
            Color(nsColor: .controlBackgroundColor).opacity(0.85)

            VStack(spacing: 4) {
                Image(systemName: "plus.circle.dashed")
                    .font(.system(size: 22, weight: .regular))
                    .foregroundStyle(.secondary)
                Text("Empty")
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private func profileGlyph(for profile: SafariProfile) -> some View {
        if let symbolName = profile.symbolName,
           !symbolName.isEmpty,
           NSImage(systemSymbolName: symbolName, accessibilityDescription: nil) != nil {
            Image(systemName: symbolName)
        } else {
            Text(profile.initials)
                .font(.system(size: 18, weight: .bold, design: .rounded))
        }
    }

    @ViewBuilder
    private func statusPill(activity: ProfileActivityState, foreground: Color) -> some View {
        switch activity {
        case .focused:
            HStack(spacing: 4) {
                Circle()
                    .fill(foreground)
                    .frame(width: 5, height: 5)
                Text("Focused")
                    .font(.system(size: 9, weight: .semibold))
            }
            .foregroundStyle(foreground)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Capsule().fill(foreground.opacity(0.18)))

        case .open:
            HStack(spacing: 4) {
                Circle()
                    .strokeBorder(foreground, lineWidth: 1.2)
                    .frame(width: 5, height: 5)
                Text("Open")
                    .font(.system(size: 9, weight: .medium))
            }
            .foregroundStyle(foreground.opacity(0.9))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Capsule().fill(foreground.opacity(0.12)))

        case .closed:
            Text("Closed")
                .font(.system(size: 9, weight: .medium))
                .foregroundStyle(foreground.opacity(0.65))
        }
    }
}

private struct SafariCompassCenterBadge: View {
    var body: some View {
        ZStack {
            Circle()
                .fill(.ultraThinMaterial)
                .frame(width: 44, height: 44)
                .overlay(
                    Circle()
                        .strokeBorder(Color.white.opacity(0.75), lineWidth: 1.5)
                )
                .shadow(color: Color.black.opacity(0.28), radius: 5, x: 0, y: 2)

            // Compass needle
            VStack(spacing: 0) {
                CompassNeedleHalf()
                    .fill(Color(red: 0.96, green: 0.26, blue: 0.21))
                    .frame(width: 8, height: 14)
                CompassNeedleHalf()
                    .fill(Color.white)
                    .rotationEffect(.degrees(180))
                    .frame(width: 8, height: 14)
            }
            .rotationEffect(.degrees(45))

            Circle()
                .fill(Color.white)
                .frame(width: 4, height: 4)
        }
    }
}

private struct CompassNeedleHalf: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.midX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.closeSubpath()
        return path
    }
}

// MARK: - Empty Quadrant Assign Popover

private struct EmptyQuadrantAssignPopover: View {
    let viewModel: OctofariViewModel
    let target: SlotCoordinate
    @Binding var isPresented: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Assign to \(target.quadrant.displayName)")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 6)

            if viewModel.profiles.isEmpty {
                Text("No profiles available")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(viewModel.profiles) { profile in
                            Button {
                                viewModel.assignProfile(id: profile.id, to: target)
                                isPresented = false
                            } label: {
                                HStack(spacing: 8) {
                                    Circle()
                                        .fill(profile.color.swiftUIColor)
                                        .frame(width: 10, height: 10)
                                    Text(profile.name)
                                        .font(.callout)
                                        .lineLimit(1)
                                    Spacer()
                                    if let badge = viewModel.assignedLayer(for: profile.id)?.shortBadge {
                                        Text(badge)
                                            .font(.caption2.weight(.semibold))
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                .padding(.horizontal, 8)
                                .padding(.vertical, 5)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .frame(maxHeight: 180)
            }

            Divider()

            Button {
                isPresented = false
                viewModel.openSafariProfilesSettings()
            } label: {
                Label("Open Safari Profiles Settings…", systemImage: "safari")
                    .font(.callout)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
            }
            .buttonStyle(.plain)
        }
        .padding(10)
        .frame(width: 230)
    }
}

// MARK: - Profile Tray

private struct ProfileTraySection: View {
    let viewModel: OctofariViewModel

    private let columns = [
        GridItem(.adaptive(minimum: 155, maximum: 220), spacing: 8)
    ]

    var body: some View {
        if !viewModel.trayProfiles.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Profile Tray")
                        .font(.subheadline.weight(.semibold))
                    Spacer()
                    Text("Drag onto any quadrant to swap")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                LazyVGrid(columns: columns, alignment: .leading, spacing: 8) {
                    ForEach(viewModel.trayProfiles) { profile in
                        ProfileTrayChip(
                            profile: profile,
                            layerBadge: viewModel.assignedLayer(for: profile.id)?.shortBadge,
                            activity: viewModel.activityState(for: profile)
                        )
                        .draggable(OctofariViewModel.DragPayload.profile(profile.id).rawValue) {
                            DragBadgePreview(profile: profile)
                        }
                    }
                }
            }
            .padding(12)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(.regularMaterial)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.07), lineWidth: 1)
            )
        }
    }
}

private struct ProfileTrayChip: View {
    let profile: SafariProfile
    let layerBadge: String?
    let activity: ProfileActivityState

    var body: some View {
        HStack(spacing: 7) {
            ZStack {
                Circle()
                    .fill(profile.color.swiftUIColor)
                    .frame(width: 20, height: 20)

                if let symbolName = profile.symbolName,
                   !symbolName.isEmpty,
                   NSImage(systemSymbolName: symbolName, accessibilityDescription: nil) != nil {
                    Image(systemName: symbolName)
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(profile.color.isLightColor ? .black : .white)
                } else {
                    Text(String(profile.initials.prefix(1)))
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(profile.color.isLightColor ? .black : .white)
                }
            }

            Text(profile.name)
                .font(.caption.weight(.medium))
                .lineLimit(1)
                .truncationMode(.tail)

            Spacer(minLength: 2)

            if activity == .focused {
                Circle()
                    .fill(Color.accentColor)
                    .frame(width: 6, height: 6)
            } else if activity == .open {
                Circle()
                    .strokeBorder(Color.secondary, lineWidth: 1.2)
                    .frame(width: 6, height: 6)
            }

            if let layerBadge {
                Text(layerBadge)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 4)
                    .padding(.vertical, 1)
                    .background(Capsule().fill(Color.primary.opacity(0.08)))
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(profile.color.swiftUIColor.opacity(0.35), lineWidth: 1)
        )
    }
}

private struct DragBadgePreview: View {
    let profile: SafariProfile

    var body: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(profile.color.swiftUIColor)
                .frame(width: 12, height: 12)
            Text(profile.name)
                .font(.caption.weight(.semibold))
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(
            Capsule()
                .fill(Color(nsColor: .controlBackgroundColor))
        )
        .overlay(
            Capsule()
                .strokeBorder(profile.color.swiftUIColor, lineWidth: 1)
        )
    }
}
