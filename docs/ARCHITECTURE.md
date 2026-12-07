# Octofari — macOS Technical Architecture Reference

This document specifies the exact macOS APIs, file paths, coordinate conversions, and edge-case mitigations required to build **Octofari** (a non-sandboxed Swift/AppKit/SwiftUI utility for Safari profile quadrant Dock launching on macOS 14–27 / Safari 17+).

> **Sandbox Requirement:** Octofari **must be non-sandboxed** (`com.apple.security.app-sandbox = false`). App Sandbox blocks `AXUIElement` inspection of `com.apple.dock` / `com.apple.Safari`, active `CGEventTap` interception, and Full Disk Access reads of Safari's SQLite database.

---

## 1. Safari Profile Storage, Colors & Live Watching

### 1.1 Database Paths & Probe Order

Safari stores profiles, tab groups, and window state in `SafariTabs.db` (SQLite in WAL mode). On macOS 14–27, Safari is sandboxed and writes inside its container, though legacy/sync paths may also exist:

1. **Primary:** `~/Library/Containers/com.apple.Safari/Data/Library/Safari/SafariTabs.db`
2. **Secondary:** `~/Library/Safari/SafariTabs.db`

Probe both paths; if both exist and are readable, prefer the one with the newer modification timestamp (`SafariTabs.db` or `SafariTabs.db-wal`). Isolated per-profile data directories live at `~/Library/Containers/com.apple.Safari/Data/Library/Safari/Profiles/<external_uuid>/`.

### 1.2 SQLite Schema & Querying

Always open the database **read-only** (`sqlite3_open_v2` with `SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX` and `sqlite3_busy_timeout(db, 250)` so Safari's WAL writes never cause spurious `SQLITE_BUSY` errors). Never write to `SafariTabs.db`.

Profiles are stored as root rows in the `bookmarks` table:

```sql
SELECT id, title, external_uuid, order_index, extra_attributes, local_attributes
FROM bookmarks
WHERE type = 1 AND subtype = 2
ORDER BY order_index ASC, id ASC;
```

- **Schema resilience:** Inspect `PRAGMA table_info(bookmarks)` on open; if a `deleted` column exists, append `AND (deleted = 0 OR deleted IS NULL)`.
- **Default Profile:** Identified by `external_uuid = 'DefaultProfile'`. Its `title` is `''` (empty string) unless the user renamed it; display `"Personal"` as the fallback name when empty.
- **Secondary Profiles:** `title` holds the user-assigned profile name; `external_uuid` holds a UUID string.
- **Decoding `extra_attributes` / `local_attributes` (`BLOB`):**
  - Contains a binary property list (`bplist00`), occasionally preceded by a short version/length header (e.g., 4 bytes) depending on schema version.
  - **Defensive parser:** Search the `Data` buffer for the magic bytes `"bplist00"` (`Data([0x62, 0x70, 0x6C, 0x69, 0x73, 0x74, 0x30, 0x30])`) and slice from that offset before calling `PropertyListSerialization.propertyList(from:options:format:)`.
  - Extract visual metadata defensively across macOS versions:
    - **Symbol:** Look for `symbolImageName` / `SymbolImageName` (SF Symbol name, e.g., `"person"`, `"briefcase"`, `"graduationcap"`).
    - **Color:** Look for `colorTag` / `ColorTag` / `color` / `colorName` (string name, integer tag, or nested `WBSNamedColorOption` dictionary with `colorName` or `red`/`green`/`blue` floats).
    - **Favorites folder (optional):** `customFavoritesFolderServerID` / `CustomFavoritesFolderServerID`.

### 1.3 Full Disk Access & AX-Only Fallback

Both `~/Library/Containers/com.apple.Safari/Data/Library/Safari/` and `~/Library/Safari/` are TCC-protected (`com.apple.macl`), returning `EPERM` (`Operation not permitted`) without **Full Disk Access (FDA)**.

| Mode | Permissions Needed | Capabilities |
| :--- | :--- | :--- |
| **Full (Primary)** | Accessibility + Full Disk Access | Reads all profiles, exact colors, SF Symbols, UUIDs, and open window state even when Safari is quit. |
| **Degraded Fallback** | Accessibility only | Discovers profile names & order by inspecting Safari's `AXMenuBar` → `File` → `New Window` submenu (`New <Profile> Window` items) when Safari is running. Assigns deterministic fallback colors from the Safari palette by index/name hash. |

### 1.4 Safari Profile Color Palette

Safari's profile color picker maps to Apple's macOS HIG system accent palette. Use these canonical sRGB values (with light/dark vibrancy adjustments as needed for Dock tile rendering):

| Color Key | Hex | RGB (0–255) | Notes |
| :--- | :--- | :--- | :--- |
| `default` / `blue` | `#007AFF` | `(0, 122, 255)` | Default profile tint (or macOS system accent) |
| `red` | `#FF3B30` | `(255, 59, 48)` | System red |
| `orange` | `#FF9500` | `(255, 149, 0)` | System orange |
| `yellow` | `#FFCC00` | `(255, 204, 0)` | System yellow (use dark glyph contrast) |
| `green` | `#34C759` | `(52, 199, 89)` | System green |
| `mint` | `#00C7BE` | `(0, 199, 190)` | System mint / teal |
| `teal` / `cyan` | `#32ADE6` | `(50, 173, 230)` | System cyan / light blue |
| `indigo` | `#5856D6` | `(88, 86, 214)` | System indigo |
| `purple` | `#AF52DE` | `(175, 82, 222)` | System purple |
| `pink` | `#FF2D55` | `(255, 45, 85)` | System pink |
| `brown` | `#A2845E` | `(162, 132, 94)` | System brown |
| `gray` / `graphite` | `#8E8E93` | `(142, 142, 147)` | System gray |

If `extra_attributes` provides explicit float RGB components (`redComponent`/`greenComponent`/`blueComponent` in `0.0...1.0`), prefer those directly over the lookup table.

### 1.5 Watching for Live Profile Changes

1. **Primary Watcher:** Watch the **parent directory** (`~/Library/Containers/com.apple.Safari/Data/Library/Safari/`) using `FSEvents` (`FSEventStreamCreate` with `kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagNoDefer`) or `DispatchSource.makeFileSystemObjectSource` (events: `[.write, .rename, .delete, .extend]`). Watching the directory rather than only the `.db` file descriptor catches SQLite WAL commits (`SafariTabs.db-wal`) and atomic file replacements without losing the descriptor.
2. **Debounce:** Coalesce rapid write bursts with a 300–500 ms debounce timer before re-querying `SafariTabs.db`.
3. **Fallback Polling:** When FDA is not yet granted (directory `open()` fails with `EPERM`), run a lightweight 3–5 s timer that re-probes `SafariTabs.db` readability (and refreshes AX menu profiles if Safari is running) so granting FDA in System Settings takes effect automatically.

---

## 2. Dock Icon Geometry, Hover, Modifiers & Option+Click Interception

### 2.1 Locating Octofari's Dock Icon via `AXUIElement`

1. Find the Dock process: `NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first`.
2. Create `let dockApp = AXUIElementCreateApplication(pid)`.
3. Read `kAXChildrenAttribute` on `dockApp` and find the child with `kAXRoleAttribute == "AXList"`.
4. Iterate its `kAXChildrenAttribute` where `kAXRoleAttribute == "AXDockItem"`.
5. Match Octofari's item robustly:
   - **Primary:** Compare `kAXURLAttribute` (`URL`) standardized file path against `Bundle.main.bundleURL.standardizedFileURL`.
   - **Fallback:** Compare `kAXTitleAttribute` against `Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName")` or `"CFBundleName"`.
6. Cache the matched `AXUIElement` handle (invalidate and re-resolve if any `AXUIElementCopyAttributeValue` returns `.invalidUIElement` or `.cannotComplete`, or if `com.apple.dock` restarts with a new PID).
7. Read live frame via `kAXPositionAttribute` (`AXValueType.cgPoint`) and `kAXSizeAttribute` (`AXValueType.cgSize`).

### 2.2 Coordinate Systems, Multi-Monitor & Dock Orientation

- **Quartz / CoreGraphics / Accessibility (`CGEvent.location`, `AXPosition`, `AXSize`):** Global coordinate space with origin `(0, 0)` at the **top-left of the primary display** (`CGMainDisplayID()`), Y increasing **downward**.
- **Cocoa / AppKit (`NSEvent.mouseLocation`, `NSWindow.frame`, `NSScreen.frame`):** Global coordinate space with origin `(0, 0)` at the **bottom-left of the primary display**, Y increasing **upward**.
- **Rule:** Perform **all** Dock hit-testing and quadrant math in **Quartz coordinates** so `CGEvent.location` and `AXPosition`/`AXSize` are compared directly without conversion errors.
- **Conversion to Cocoa (only when positioning an `NSWindow` / hover HUD):**
  ```swift
  let primaryHeight = NSScreen.screens.first(where: { $0.frame.origin == .zero })?.frame.height
      ?? CGDisplayBounds(CGMainDisplayID()).height
  let cocoaRect = CGRect(
      x: quartzRect.origin.x,
      y: primaryHeight - quartzRect.origin.y - quartzRect.height,
      width: quartzRect.width,
      height: quartzRect.height
  )
  ```
- **Dock Orientation & Settings:** Read `UserDefaults(suiteName: "com.apple.dock")`:
  - `orientation`: `"bottom"` (default when key is absent), `"left"`, or `"right"`.
  - `autohide`: `Bool`, `magnification`: `Bool`, `tilesize`: `Int`, `largesize`: `Int`.
  - `AXPosition`/`AXSize` automatically reflect the Dock's current monitor, edge, and auto-hide state. Use `orientation` to anchor any hover tooltip/popover away from the Dock edge.

### 2.3 Handling Dock Magnification

When Dock Magnification is enabled, `AXPosition` and `AXSize` update continuously as the cursor approaches and moves across the icon.

- **Never** hit-test against a cached resting rect.
- Query `AXPosition` and `AXSize` on the cached `AXDockItem` **live** during hover tracking and again at the moment of `.leftMouseDown` (a direct attribute read on a cached `AXUIElement` takes ~0.1–0.3 ms).

### 2.4 Global Hover & Modifier Tracking (`⌥`, `⌥⇧`)

To keep idle CPU near 0% while remaining responsive during magnification:

1. Monitor `.mouseMoved` and `.flagsChanged` globally (via the active `CGEventTap` or `NSEvent.addGlobalMonitorForEvents` + `addLocalMonitorForEvents`).
2. Maintain a coarse "near Dock" hot-zone check (within ~180 pt of the Dock edge or last known icon rect).
3. While the pointer is inside the hot-zone, run a lightweight 30–60 Hz `DispatchSourceTimer` that refreshes the cached `AXDockItem`'s live `AXPosition`/`AXSize`, tests pointer containment, computes the hovered quadrant, and tracks active modifiers (`⌥` = `.maskAlternate`, `⌥⇧` = `[.maskAlternate, .maskShift]`).
4. When the pointer leaves the hot-zone, pause the timer and clear hover state.

### 2.5 Intercepting Clicks & Option+Click via `CGEventTap`

Native macOS Option-clicking a Dock icon hides the previously active app. To intercept Option+Click, Option+Shift+Click, and plain quadrant clicks cleanly:

1. **Create an active session event tap:**
   ```swift
   let mask: CGEventMask =
       (1 << CGEventType.leftMouseDown.rawValue) |
       (1 << CGEventType.leftMouseUp.rawValue) |
       (1 << CGEventType.flagsChanged.rawValue) |
       (1 << CGEventType.mouseMoved.rawValue)

   let tap = CGEvent.tapCreate(
       tap: .cgSessionEventTap,      // Works with Accessibility (no root / Input Monitoring required)
       place: .headInsertEventTap,   // Sees events before com.apple.dock
       options: .defaultTap,         // Active tap: can swallow events by returning nil
       eventsOfInterest: mask,
       callback: eventTapCallback,
       userInfo: contextPtr
   )
   ```
   Attach via `CFMachPortCreateRunLoopSource` on a dedicated high-priority thread/runloop (or main runloop, keeping callback work <1 ms).
2. **Handle tap timeouts:** If `type == .tapDisabledByTimeout || type == .tapDisabledByUserInput`, immediately call `CGEvent.tapEnable(tap: tap, enable: true)` and return the event unmodified.
3. **Click routing in `.leftMouseDown`:**
   - Ignore synthetic/non-primary events.
   - Check modifiers:
     - **Pass through untouched** if `.maskControl` (Control-click context menu) or `.maskCommand` (Command-click Reveal in Finder) is set.
   - Check if `event.location` (Quartz coords) lies inside Octofari's live `AXDockItem` rect (read fresh or from hover cache <16 ms old).
   - If **inside**:
     - Map `(nx, ny)` in `[0, 1] × [0, 1]`:
       - `nx < 0.5 && ny < 0.5` → **Top-Left (Q0)**
       - `nx >= 0.5 && ny < 0.5` → **Top-Right (Q1)**
       - `nx < 0.5 && ny >= 0.5` → **Bottom-Left (Q2)**
       - `nx >= 0.5 && ny >= 0.5` → **Bottom-Right (Q3)**
     - Record `swallowingMouseUp = true`, dispatch the quadrant action asynchronously (passing modifier state: plain vs `⌥` vs `⌥⇧`), and **return `nil`** to swallow `.leftMouseDown`.
     - On the subsequent `.leftMouseUp`, if `swallowingMouseUp` is true, reset it and **return `nil`**.
   - Swallowing both events prevents `com.apple.dock` from seeing Option-click (so macOS never hides the current app) and prevents plain clicks from stealing focus to Octofari when launching/focusing Safari.
4. **Fallback when tap is unavailable:** Implement `NSApplicationDelegate.applicationShouldHandleReopen(_:hasVisibleWindows:)` using `CGEvent(source: nil)?.location` mapped against the Dock icon rect so plain clicks still route to the clicked quadrant if the tap is temporarily disabled.
5. **Right-click:** Never tap `.rightMouseDown`; native `applicationDockMenu(_:)` continues to work uninterrupted.

---

## 3. Safari Window State Tracking & Profile Launching / Focusing

### 3.1 Per-Profile Window State (`Closed` / `Open` / `Focused`)

Important pitfall: **Safari does not prepend the profile name to window `AXTitle` strings** (`AXTitle` reflects only the active webpage title). Do not parse window titles to identify profiles.

1. **Check if Safari is running:**
   `let safari = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.Safari").first`
   If `nil`, every profile is **Closed**.
2. **Enumerate Safari windows via `AXUIElement`:**
   - Query `kAXWindowsAttribute` on `AXUIElementCreateApplication(safari.processIdentifier)`.
   - Filter to standard browser windows (`kAXSubroleAttribute == "AXStandardWindow"`, skipping Settings/Downloads/auxiliary panels).
   - **Identify each window's profile:**
     1. Read `kAXToolbarAttribute` (or find the child with `kAXRoleAttribute == "AXToolbar"`).
     2. Search toolbar children (`AXButton` / `AXPopUpButton` / `AXGroup` descendants) for the **Profile indicator button** whose `kAXTitleAttribute` matches a known profile name or whose `kAXDescriptionAttribute` contains `"Profile"` / the profile name.
     3. **Single-profile / Default edge case:** When only one profile exists (or for unbadged default windows), Safari omits the toolbar profile button; classify standard non-private windows without a profile button as `DefaultProfile`.
   - **Corroborate with `SafariTabs.db` (when FDA is granted):**
     Query `windows` (`WHERE date_closed IS NULL`) joined via `active_tab_group_id` / `local_tab_group_id` → `bookmarks` parent chain up to the root row (`type = 1 AND subtype = 2`) to detect open windows that live on other macOS Spaces (which `AXWindows` may omit when on an inactive Space).
3. **Classify state:**
   - **Focused:** `NSWorkspace.shared.frontmostApplication?.bundleIdentifier == "com.apple.Safari"` **and** Safari's `kAXFocusedWindowAttribute` (or `kAXMainWindowAttribute`, `AXWindows.first`) maps to this profile.
   - **Open (background):** At least one open Safari window maps to this profile, and it is not the Focused window.
   - **Closed:** No open Safari windows map to this profile.

### 3.2 Focusing & Cycling Windows for a Profile

Given the matching `AXUIElement` windows `[w0, w1, ...]` for a target profile (in Z-order):

- If the profile is **not Focused**, target `w0` (most recently used window for that profile).
- If the profile **is already Focused** and has `count > 1`, target `windows.last` (bottom-most window of that profile in Z-order) so repeated clicks cycle cleanly through every window in that profile without ping-ponging between only two.
- **Raise sequence:**
  1. If `kAXMinimizedAttribute == true`, set `kAXMinimizedAttribute` to `kCFBooleanFalse`.
  2. `AXUIElementPerformAction(targetWindow, kAXRaiseAction as CFString)`
  3. `AXUIElementSetAttributeValue(targetWindow, kAXMainAttribute as CFString, kCFBooleanTrue)`
  4. Activate Safari: on macOS 14+, call `NSApp.yieldActivation(to: safari)` (if Octofari is active) followed by `safari.activate()`.

### 3.3 Opening a New Safari Window in a Specific Profile

Safari provides **no** CLI flag, URL scheme, or AppleScript dictionary command to open a specific profile directly. Use **direct `AXUIElement` menu pressing** (requires only Accessibility—no Automation TCC prompt for System Events):

1. **Resolve & launch Safari if quit:**
   - Resolve bundle URL dynamically via `NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Safari")` (do **not** hardcode `/Applications/Safari.app`; on macOS 14–27 Cryptex-delivered Safari may reside at `/System/Volumes/Preboot/Cryptexes/App/System/Applications/Safari.app`).
   - Launch with `NSWorkspace.shared.openApplication(at: safariURL, configuration: config)`.
   - Poll briefly (e.g., 50 ms intervals up to 3 s) until `safariAXApp`'s `kAXMenuBarAttribute` returns populated menus.
2. **Trigger `File` → `New Window` → `New <Profile> Window`:**
   - Read `kAXMenuBarAttribute` → `kAXChildrenAttribute` → locate the `File` menu (`AXMenuBarItem` at index 2 after Apple & Safari menus, or matching `"File"`).
   - Traverse its `AXMenu` → locate `"New Window"` submenu item (`AXMenuItem` that owns a child `AXMenu`).
   - Inside that submenu's `AXMenu`, locate the `AXMenuItem` whose `kAXTitleAttribute` equals `"New \(profile.displayName) Window"` (or matches `profile.displayName`, falling back to the `⌘⌥⇧0` item for `DefaultProfile` when localized).
   - Call `AXUIElementPerformAction(menuItem, kAXPressAction as CFString)`.
   - If the user only has one profile (no `"New Window"` submenu exists), press the top-level `File` → `"New Window"` (`AXMenuItemCmdChar == "N"`, Command-only modifier) item instead.
   - *Why `AXPress` over synthetic `⌘⌥⇧0..9` keystrokes:* `AXPress` works for >10 profiles, does not collide with physically held modifier keys (like `⌥` during Option+Click!), and does not require Safari to already be frontmost before invocation.
3. Activate Safari (`safari.activate()`).

### 3.4 Opening Safari Directly to Settings → Profiles

1. Ensure Safari is running and activated.
2. Traverse `safariAXApp` → `kAXMenuBarAttribute` → `Safari` menu (index 1) → find the `AXMenuItem` with `kAXMenuItemCmdCharAttribute == ","` (localization-safe lookup for **Settings…**), and perform `kAXPressAction`.
3. Poll `kAXWindowsAttribute` briefly (up to 1.5 s) for the Settings window (identified by an `AXToolbar` containing tab buttons like `"General"`, `"Tabs"`, `"Profiles"`).
4. Locate the `AXButton` in that toolbar whose `kAXTitleAttribute == "Profiles"` (or `kAXDescriptionAttribute == "Profiles"`), and perform `kAXPressAction`.

---

## 4. Permissions & TCC

| Permission | Required? | Runtime Check | System Settings Deep-Link |
| :--- | :--- | :--- | :--- |
| **Accessibility** | **Required** (Dock geometry, `CGEventTap`, Safari window/menu control) | `AXIsProcessTrusted()` (or `AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt: true])` to prompt once) | `x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility` |
| **Full Disk Access** | **Recommended** (reads `SafariTabs.db` for colors, symbols, UUIDs, and profiles while Safari is quit) | Probe `open(dbPath, O_RDONLY)`: success → granted; `errno == EPERM` → denied; `ENOENT` → try secondary path | `x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles` |
| **Input Monitoring** | **Not required** when using `.cgSessionEventTap` with Accessibility | `CGPreflightListenEventAccess()` (only needed if ever switching to `.cghidEventTap`) | `x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent` |
| **Automation** | **Not required** (direct `AXUIElement` avoids AppleScript/System Events) | `AEDeterminePermissionToAutomateTarget` (only if AppleScript fallback is ever added) | `x-apple.systempreferences:com.apple.preference.security?Privacy_Automation` |

Open deep-links via `NSWorkspace.shared.open(url)`. Because macOS does not send a notification when TCC permissions change, poll `AXIsProcessTrusted()` and the `SafariTabs.db` `open()` probe every 1–2 s while the onboarding/permissions UI is visible, automatically transitioning to active mode as soon as access is granted.
