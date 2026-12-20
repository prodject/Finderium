<div align="center">
  <p align="center"><img src="icon/icon.png" width="104" alt="Finderium app icon"></p>
  <h1 align="center">Finderium</h1>
  <p align="center"><strong>A familiar Finder. More room to work.</strong></p>
  <p align="center">Tabs, two folders side by side, and a look of your own — inside macOS Finder.</p>
  <p align="center"><strong>macOS 27.2.1+</strong> · <strong>Apple silicon</strong> · <strong>English / Русский</strong></p>
  <p align="center"><a href="#dual-mode">Dual Mode</a> · <a href="#themes">Themes</a> · <a href="#getting-started">Getting started</a> · <a href="#keyboard-shortcuts">Shortcuts</a></p>
  <p align="center"><a href="https://prodject.github.io/Finderium/">Website</a> · <a href="README-RU.MD">Описание на русском</a></p>
</div>

![Finderium themes, from dark blue to lavender and glass](Illustration/Themes.png)

Finderium extends the real Finder window. Your folders, selections, navigation, and file operations stay in Finder; a menu bar app brings the settings and service controls together.

> [!IMPORTANT]
> **Experimental · Version 1.38.1.** Finderium uses private Finder integration and requires changes to macOS security settings: SIP disabled, Library Validation disabled, and the `-arm64e_preview_abi` boot argument. Builds are locally signed and not notarized. Compatibility should be checked after macOS updates.

## At a glance

| Make space | Make it yours | Keep your workflow |
| --- | --- | --- |
| Reorderable tabs and **Dual Mode** | **18 appearance presets** | Native Finder folder views |
| Two folders in one tab with **⌘U** | Independent tab shapes and colors | **⌘X / ⌘V** to move files |
| Separate controls for each pane | Glass, tint, and transparency | Finder handles dialogs and undo |

## Dual Mode

**Two folders. One tab.** Press **⌘U** to combine neighboring tabs into a pair, then press it again to return to ordinary tabs.

![Finderium Dual Mode with Projects and Applications side by side](Illustration/Chromium-dual.png)

Each pane has its own navigation, view controls, search, and selection. Resize the divider to suit the task, click a pane to work in it, or use **⌥Tab** to switch focus. Sidebars sit at the outer edges, leaving the two file views together in the middle.

Dual Mode works in ordinary windows too: Finderium widens a narrow window when needed to make room for both panes.

## Themes

Choose a Finder-wide palette, then adjust the tabs independently. Go from dark Chromium and Obsidian to Pearl, Glacier, Candy, or Frosted Lavender; explore Aurora, Twilight, and Spectrum for more color.

### Chromium

A quiet dark palette, flowing sidebar corners, and familiar native controls. Opaque by default, with optional background transparency.

![Chromium theme with a curved sidebar and custom Finder tabs](Illustration/Chromium.png)

### Mix your own

Keep the window palette you like and give the tabs a different color. Tab shapes — **Chromium, Compact, Capsule, Slanted, and Rounded** — are independent of the palette too.

![A dark Finder window combined with lavender tabs](Illustration/Combine-themes.png)

| Setting | Options |
| --- | --- |
| Appearance | 18 presets for window and tab colors |
| Density | Compact, Default, Comfortable |
| Tab shape | Chromium, Compact, Capsule, Slanted, Rounded |
| Background | Optional Liquid Glass and a 0–100 transparency slider, mapped to 0–50% transparency |
| Color | Separate file-area and toolbar tint controls, where supported by the palette |
| Toolbar icons | 80–125%, with a reset to 100% |

Thin list separators and hover/selection animations complete the appearance. System accessibility preferences are respected; incompatible effects are disabled for the selected palette while their settings are preserved.

## More everyday details

- **Address bar.** Enable it above Compact tabs in Settings to view, edit, or copy the folder path. Press Enter to navigate. In Dual Mode each pane has its own address; disabling the option restores the original layout.
- **Tabs that stay organized.** Drag to reorder, scroll through overflowing tabs, choose compact tabs or color markers, and reopen a recently closed folder tab.
- **Cut and paste for files.** Use **⌘X** to mark a selection and **⌘V** to move it through Finder. Files stay in place until pasting; a menu bar indicator shows the pending cut count, and supported views dim the marked files.
- **Finder stays in charge.** Conflicts, permissions, dialogs, and undo use Finder’s native behavior. Copying again, changing the clipboard, or disabling cut/paste clears the pending move. Rename fields and text editing keep their normal shortcuts.
- **A matching Finder icon.** Optionally replace Finder’s Dock icon with the Finderium icon. Turning the option off or stopping the service restores the previous icon.
- **Controls within reach.** Manage the service, launch at login, language, and optional app updates from the menu bar app.

## Getting started

### Use the built app

**Finderium.app is self-contained:** its installer and both Finder components are bundled inside. A second Mac does not need the source checkout or Xcode to run it.

1. Copy `Finderium.app` to **Applications** on an Apple silicon Mac running **macOS 27.2.1 or later**.
2. Open it and follow the startup checks. **SIP must be disabled manually in macOS Recovery.** Once SIP is disabled, Finderium offers administrator-authorized actions to disable Library Validation and add `-arm64e_preview_abi`, preserving existing boot arguments.
3. Restart the Mac after changing Library Validation or boot arguments. Finderium checks that the boot argument is active in the current session.
4. Open Finderium settings, choose **Install/Update extension**, then **Start service**. Installation requests administrator authorization and restarts Finder.

Unknown prerequisite states block startup. Because the app is not notarized, Gatekeeper may also block its first launch.

### Build from source

Building requires recent Xcode or Command Line Tools with Swift and a macOS SDK containing the required AppKit/Liquid Glass APIs.

```sh
./scripts/build-app.sh
open build/Finderium.app
```

The app is created at `build/Finderium.app`. To also create a disk image:

```sh
./scripts/build-app.sh --dmg
```

The release image is written to `build/Finderium-v.1.38.1.dmg`.

<details>
<summary><strong>Installation paths and command-line installation</strong></summary>

From a source checkout after building:

```sh
sudo ./scripts/install.sh
```

The Finder components are installed at:

- `/Library/Application Support/Finderium/Finderium.bundle`
- `/Library/ScriptingAdditions/Finderium.osax`

Finder.app on disk is left intact. The bundle is loaded into the running Finder process through the scripting addition. The command-line installer does not configure the startup prerequisites.

</details>

## Manual installation

These steps are an alternative to Finderium’s startup setup actions. They change system-wide security settings; use them only if you accept the reduced protection. Administrator access is required.

### 1. Disable SIP in Recovery

On Apple silicon, shut down the Mac, hold the power button until startup options appear, then choose **Options → Continue**. Open **Utilities → Terminal** and run:

```sh
csrutil disable
```

Follow the prompts and restart into macOS. Check the result in Terminal:

```sh
csrutil status
```

Finderium requires the status to be **disabled**. See [Apple’s SIP instructions](https://developer.apple.com/documentation/security/disabling-and-enabling-system-integrity-protection).

### 2. Disable Library Validation

In the normal macOS Terminal:

```sh
sudo defaults write /Library/Preferences/com.apple.security.libraryvalidation.plist DisableLibraryValidation -bool true
```

This setting applies system-wide. Check it with:

```sh
defaults read /Library/Preferences/com.apple.security.libraryvalidation.plist DisableLibraryValidation
```

The expected value is `1`.

### 3. Enable the arm64e boot argument

First check the saved boot arguments:

```sh
nvram boot-args
```

If there are no existing arguments (the variable is absent or empty), run:

```sh
sudo nvram boot-args="-arm64e_preview_abi"
```

**If other arguments are already present, preserve them:** include their complete existing value before `-arm64e_preview_abi` in the command above. Writing `boot-args` replaces the whole value. If the read fails for any reason other than a missing variable, resolve that error before writing. If the required argument is already present, do not add it again.

Restart the Mac after steps 2 and 3. Then verify the **active** arguments:

```sh
sysctl -n kern.bootargs
```

The output must include `-arm64e_preview_abi`. A value saved in NVRAM takes effect only after a restart. Background: [arm64e ABI setup](https://totalfinder.binaryage.com/apple-silicon#manually-enabling-arm64e-abi-support-in-macos-13-ventura-and-above) and [Library Validation](https://totalfinder.binaryage.com/sip).

### 4. Install the Finder component

Open `Finderium.app`, choose **Install/Update extension** in settings, authorize the installation, then choose **Start service**. The ready-built app contains everything needed; Xcode is required only for building from source.

From a built source checkout, the equivalent installation command is:

```sh
sudo ./scripts/install.sh
```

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
| Command-1 through Command-9 | Optional tab-number navigation; Command-9 selects the last tab |

Enable tab-number navigation in settings to use ⌘1–9; it replaces Finder’s standard view-mode shortcuts.

Enhanced shortcuts are scoped to Finder folder windows and yield to text fields and dialogs.

## Settings and updates

<details>
<summary><strong>Service controls, login, language, and updates</strong></summary>

**General** contains service controls, launch at login, keyboard shortcuts, extension installation/removal, app language, updates, and developer/version information. **Tabs** contains tab and appearance settings. Launch at login uses macOS Login Items; when approval is required, Settings offers a button to open the corresponding System Settings pane.

Finderium remembers your last **Start service / Stop service** choice. Quitting the app, logging out, restarting macOS, and app updates stop the extension temporarily without changing that choice. With launch at login enabled, a previously running service starts again automatically; a manually stopped service stays stopped.

The app checks both installed Finder components against the copies bundled with the app, and checks the loaded component build when Finderium is already running. A different or incomplete installation triggers an update offer at launch. Extension updates still require administrator authorization and restart Finder.

Automatic app updates are opt-in. When enabled, Finderium checks on launch and every six hours; **Check now** performs the same check manually. When a newer version is available, Finderium asks whether to install it. **Install update** starts the download and installation; **Later** leaves the app unchanged and downloads nothing. The next scheduled or manual check can offer the update again. The updater uses the latest public stable release from [prodject/Finderium](https://github.com/prodject/Finderium/releases). A missing repository or release is shown as “No published releases yet.” Network, rate-limit and download failures are reported in Settings.

</details>

## Stop or uninstall

**Stop service** restores the native layout while leaving the components installed. **Uninstall extension** removes the components and restarts Finder.

From a source checkout:

```sh
sudo ./scripts/uninstall.sh
```

## Development

<details>
<summary><strong>Build checks, integration tests, and project layout</strong></summary>

```sh
swift build
swift run FinderiumCoreTests
python3 scripts/generate-palettes.py --check
./scripts/test-chrome.sh
FINDERIUM_TEST_ADDRESS_ONLY=1 ./scripts/test-chrome.sh
FINDERIUM_TEST_TOOLBAR_ICONS_ONLY=1 ./scripts/test-chrome.sh
FINDERIUM_TEST_FROSTED_LAVENDER_ONLY=1 ./scripts/test-chrome.sh
FINDERIUM_TEST_CHROMIUM_ONLY=1 ./scripts/test-chrome.sh
FINDERIUM_TEST_STOCK_LAYOUT_ONLY=1 ./scripts/test-chrome.sh
./scripts/test-dual.sh
./scripts/test-reopen.sh
./scripts/test-service.sh
./scripts/test-updater.sh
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

</details>

<details>
<summary><strong>Publishing a release</strong></summary>

Release publishing requirements:

- Set `FINDERIUM_VERSION` and increment `FINDERIUM_BUILD` in `version.env` before building. The build stamps the same identity into the app and both Finder components. `Package.swift` must match `FINDERIUM_MIN_MACOS` when changing the supported OS.
- Publish a stable GitHub Release tagged `v1.38.1` or `1.38.1` (or, for example, `v1.39` for a later version). Drafts and prereleases are excluded.
- Attach the generated `Finderium-v.1.38.1.dmg`, with `Finderium.app` at its root. The updater also accepts `Finderium-v1.38.1.dmg` and `Finderium-1.38.1.dmg`. The asset version must match the release tag and the app version.
- GitHub's release asset metadata must include its `sha256:` digest. Finderium verifies the complete download against it, mounts the DMG read-only, checks the app identity, version, minimum OS and code-signature integrity, and copies out the app before detaching the image. Current builds use ad hoc signing; this is integrity verification, not Developer ID publisher authentication.

The updater waits for Finderium to stop its service and exit, replaces `/Applications/Finderium.app`, and relaunches it with the previous service state. macOS requests administrator authorization when the destination is not writable. A previous app copy is retained during replacement and restored if a replacement command fails. Update-helper output is saved to `~/Library/Logs/Finderium-update.log`. The new app offers to update the separately installed Finder extension.

</details>
