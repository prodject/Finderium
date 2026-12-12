# Finderium

<img src="icon/icon.png" width="96" alt="Finderium icon">

**Tabs, dual-pane browsing, and customizable appearance inside macOS Finder.**

Finderium extends the real Finder window. Folder views, navigation, selections, and file operations stay in Finder, with a menu bar app for settings and service controls.

**Status:** experimental, locally signed builds. Current development version: **1.29**. The target platform is **macOS 27.2.1 or later on Apple silicon**. Finder and AppKit integration relies on private behavior, so compatibility needs to be checked after macOS updates.

## Features

### Tabs

- A custom tab bar backed by Finder's native window tab groups.
- Folder icons, titles, close buttons, and a new-tab button using Finder's own command.
- Drag to reorder tabs within a window, with animated movement and scrolling when tabs overflow.
- Compact tabs, optional color markers, and keyboard navigation.
- Reopen a recently closed folder tab.

### Dual Mode

Combine two neighboring Finder tabs into one tab with two independent folder panes. Each pane retains its native folder view, selection, navigation, and view mode. Resize the divider, click a pane or use a shortcut to switch focus, and split the pair back into ordinary tabs when finished. The right pane places its sidebar at the outer edge.

### Cut and paste

Use **Command-X** to mark selected files for a move and **Command-V** to invoke Finder's native move command. Files stay in place until pasting. A menu bar indicator shows the pending cut count, and supported file views dim the marked items.

Finder handles conflicts, permissions, dialogs, and undo. Changing the clipboard, copying again, pressing Escape, or disabling the feature clears the pending cut state. Text editing and rename fields retain their normal keyboard behavior.

### Appearance

- **18 appearance presets**, including Chromium, Glacier, Pearl, Obsidian, Candy, Mist, Aurora, Twilight, and Spectrum.
- Independent tab **shape** and **color**: Chromium, Compact, Capsule, Slanted, and Rounded shapes can be combined with a palette.
- A Finder-wide palette sets window and tab colors; tab colors can then be overridden separately.
- Optional Liquid Glass blur and a separate **0–100% transparency** control.
- Optional file-area coloring and toolbar coloring, with adjustable toolbar color intensity.
- An alternative appearance with the earlier gradients, glass, and glow effects. Tab shapes, blur, and transparency remain adjustable in this mode. Newer palettes map to the closest earlier style.
- Subtle sidebar tinting in the alternative appearance, while preserving native layout and input handling.
- Thin file-list separators and hover/selection animations, with system accessibility preferences taken into account.

## Requirements

- Apple silicon Mac. The injected component is currently built for **arm64e**.
- Target system: **macOS 27.2.1+**. The build declares macOS 26.0 as its deployment minimum; that is not a compatibility guarantee for every earlier release.
- Recent Xcode or Command Line Tools with Swift and a macOS SDK containing the required AppKit/Liquid Glass APIs.
- Administrator access to install the Finder component.
- The current injection method requires **SIP disabled** and the **`-arm64e_preview_abi` boot argument**. The installer does not configure these prerequisites.

Disabling SIP reduces system protection. This experimental integration is intended for a development/test setup where those requirements are understood. Finderium is not an Apple-supported Finder Sync extension and is not distributed as a notarized app.

## Build and install

Clone or download the repository, then run from its root:

```sh
./scripts/build-app.sh
open build/Finderium.app
```

In the menu bar app, open settings and choose **Install/Update extension**, then start the service. Installation requests administrator privileges and restarts Finder. The settings interface is currently primarily in Russian.

The build script creates a self-contained, locally signed app at `build/Finderium.app`, including its installer and Finder components. It recreates the `build/` directory on each build.

For installation directly from a source checkout after building:

```sh
sudo ./scripts/install.sh
```

The installed components are:

- `/Library/Application Support/Finderium/Finderium.bundle`
- `/Library/ScriptingAdditions/Finderium.osax`

Finder.app on disk is left intact. The bundle is loaded into the running Finder process through the scripting addition.

## Keyboard shortcuts

| Shortcut | Action |
| --- | --- |
| Command-T | New Finder tab |
| Command-W | Close the current tab using Finder's native behavior |
| Control-Tab / Control-Shift-Tab | Next / previous tab |
| Command-Shift-T | Reopen a closed folder tab |
| Command-U | Combine neighboring tabs into Dual Mode, or split the current pair |
| Option-Tab | Switch the active pane in Dual Mode |
| Command-X / Command-V | Mark selected files for a move / move them through Finder |
| Escape | Clear the pending cut state |
| Command-1 through Command-9 | Optional tab-number navigation; Command-9 selects the last tab |

Tab-number shortcuts are opt-in because they replace Finder's standard view-mode shortcuts. Enhanced shortcuts are scoped to Finder folder windows and yield to text fields and dialogs.

## Disable or uninstall

**Stop service** disables Finderium's features and restores the native layout while leaving the components installed. **Uninstall extension** removes them and restarts Finder.

From a source checkout:

```sh
sudo ./scripts/uninstall.sh
```

## Development and verification

```sh
swift build
swift run FinderiumCoreTests
python3 scripts/generate-palettes.py --check
./scripts/test-chrome.sh
./scripts/test-dual.sh
FINDERIUM_TEST_ALTERNATIVE=1 ./scripts/test-dual.sh
./scripts/test-cut-paste.sh
```

The integration tests use real AppKit windows in a separate test process and preference domain. They cover tab geometry and reordering, new-tab dispatch, appearance changes, sidebar paint boundaries, transparency, rendered tint colors, dual-pane restoration, keyboard handling, and cut/paste behavior. They do not inject into Finder or require administrator access. Passing these tests does not replace checking the installed extension in Finder.

| Path | Purpose |
| --- | --- |
| `Sources/FinderiumApp/` | Menu bar app, settings, and installation controls |
| `Sources/FinderiumCore/` | Shared settings and core logic |
| `Tweak/` | Finder integration, native panes, tabs, and appearance renderers |
| `Resources/Finderium-palettes.json` | Shared palette source |
| `scripts/` | Build, installation, palette generation, and test commands |
| `Tests/` | Core and AppKit integration tests |
| `icon/` | App artwork |

To edit the palette catalog, update `Resources/Finderium-palettes.json` and run `python3 scripts/generate-palettes.py`. The build also runs the generator automatically.

When reporting a problem, include the macOS and Finder versions, Finderium version, selected appearance and tab shape, Liquid Glass/transparency settings, and whether Dual Mode was active. A screenshot and clear reproduction steps are especially useful for visual issues.
