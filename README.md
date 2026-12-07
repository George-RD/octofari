# Octofari

**A single 4-quadrant Safari Dock icon for macOS that launches and focuses up to 12 Safari profiles.**

Octofari is an open-source, non-sandboxed macOS utility (macOS 14+) that splits a Safari-inspired Dock icon into four colored quadrants inheriting your exact Safari profile colors and SF Symbols. Click any quadrant to launch or focus that profile, or hold **Option (`⌥`)** or **Option + Shift (`⌥⇧`)** while hovering to reveal overflow layers (Profiles 5–8 and 9–12) in the same Dock footprint.

<p align="center">
  <img src="docs/images/dock-icon-states.png" alt="Octofari Live 4-Quadrant Dock Icon States" width="760" />
</p>

## Features

- **Zero-Config First Launch**: Automatically detects all Safari profiles and inherits their exact native Safari colors and SF Symbols (`Profiles 1–4` → Default, `5–8` → Layer 2 `⌥`, `9–12` → Layer 3 `⌥⇧`).
- **Live Profile Sync**: Watches Safari's profile store in real time—adding, renaming, recoloring, or removing profiles in Safari updates the Dock icon and configuration screen automatically without restarting.
- **Live 4-Quadrant Safari Dock Icon**:
  - **Closed**: Muted/dimmed quadrant.
  - **Open (in background)**: Vibrant profile color with an active corner indicator dot.
  - **Focused (active window)**: Distinct luminous highlight border and halo indicator.
  - **Layer Indicators**: Sleek outer ring and pill badge (`⌥` / `⌥⇧`) when viewing overflow layers.
- **Seamless Hover, Modifiers & Option+Click Routing**:
  - Works whether you press `⌥` / `⌥⇧` while hovering or hold them as your cursor enters the icon, resetting to Profiles 1–4 as soon as you leave or release.
  - Intercepts **Option + Click** via an active session `CGEventTap` so triggering Layer 2/3 profiles never activates macOS's default "Option-click hides app" behavior.
  - Clicking an open profile brings it to front (and cycles through multiple windows of that profile on repeated clicks); clicking a closed profile launches Safari if needed and opens a new window in that profile.
  - Works accurately across **Bottom, Left, and Right Dock positions**, **multi-monitor setups**, and **Dock Magnification**.
- **Visual Drag-and-Drop Configuration**:
  - Accessible on first launch, when clicking an empty quadrant, or anytime via the Dock icon's right-click menu.
  - Drag quadrants to swap positions, drag remaining profiles from the tray onto any quadrant, or drop profiles directly onto overflow layer tabs (`⌥` / `⌥⇧`).
  - Overflow tabs stay tucked away when you have 4 or fewer profiles.

<p align="center">
  <img src="docs/images/config-ui-populated.png" alt="Octofari Configuration Window" width="420" />
  &nbsp;&nbsp;
  <img src="docs/images/config-ui-empty-onboarding.png" alt="Octofari Permissions & Empty State Onboarding" width="420" />
</p>

## Requirements

- **macOS 14.0 (Sonoma) or later** (Apple Silicon & Intel)
- **Safari 17+** with Safari Profiles enabled
- **Permissions** (guided automatically in-app on first launch):
  - **Accessibility** (*Required*): Used to locate Octofari's live Dock icon geometry, intercept quadrant clicks (including Option+Click), and focus/launch Safari profile windows.
  - **Full Disk Access** (*Recommended*): Used for read-only access to Safari's `SafariTabs.db` to read exact profile colors, SF Symbols, and profiles while Safari is quit. Without Full Disk Access, Octofari falls back to discovering profiles from Safari's `File → New Window` menu when Safari is running.

> **Note on Safari's native Dock icon:** macOS System Integrity Protection prevents third-party apps from hiding Safari's native Dock icon while Safari is running. For the cleanest Dock, you can unpin Safari from your Dock (*Right-click Safari → Options → Remove from Dock*) and keep Octofari pinned instead.

## Building from Source

Requires Swift 6.0+ / Xcode 16+ on macOS.

```bash
git clone https://github.com/George-RD/octofari.git
cd octofari

# Run unit tests
swift test

# Build a signed (ad-hoc, non-sandboxed) Octofari.app bundle
./scripts/build-app.sh release

# Launch the app
open dist/Octofari.app
```

To install into `/Applications`:

```bash
cp -R dist/Octofari.app /Applications/
open /Applications/Octofari.app
```

## Architecture

Octofari is structured as a modular Swift Package (`OctofariCore` library + `Octofari` app executable) with full unit test coverage:

- `Sources/OctofariCore/Models/` — `SafariProfile`, `ProfileColor`, `Quadrant`, `DockLayer`, `SlotAssignment`, and core protocols.
- `Sources/OctofariCore/Profiles/` — Read-only `SafariTabs.db` SQLite3 reader (with defensive `bplist00` decoding), Accessibility menu fallback, live FSEvents/`DispatchSource` watcher, and TCC `PermissionsManager`.
- `Sources/OctofariCore/Dock/` — Live `AXUIElement` Dock icon locator (Quartz coordinate space), active `.cgSessionEventTap` hover/modifier/Option+Click interceptor, and `SafariWindowController` (window state tracking, cycling, and `AXPress` profile launching).
- `Sources/OctofariCore/Rendering/` — CoreGraphics live 4-quadrant Safari compass Dock icon renderer and `AppIcon.icns` exporter.
- `Sources/OctofariCore/UI/` — SwiftUI visual onboarding, drag-and-drop configuration window, and native `NSMenu` Dock right-click menu builder.

See [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) for the detailed macOS technical reference.

## License

Octofari is released under the [MIT License](LICENSE).
