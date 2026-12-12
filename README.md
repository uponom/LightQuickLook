# LightQuickLook

LightQuickLook was created to provide a fast, lightweight, and dependable way to preview source and configuration files directly in macOS Finder. The project deliberately uses native macOS technologies and avoids third-party runtime dependencies, keeping the application small, responsive, and easy to maintain.

Select a supported file in Finder and press Space to see selectable, copyable, scrollable source with lightweight syntax highlighting.

## Supported formats

- YAML: `.yaml`, `.yml`
- JSON, JSON Lines, and Terraform state: `.json`, `.jsonl`, `.tfstate`
- TOML: `.toml`
- INI: `.ini`
- PowerShell: `.ps1`, `.psm1`, `.psd1`
- Bash/shell: `.sh`, `.bash`
- Terraform/HCL: `.tf`, `.tfvars`, `.hcl`

Markdown (`.md`, `.markdown`) is intentionally not registered. It remains available to dedicated preview extensions such as Markdown Preview.

## Platform

- macOS 26.0 or newer
- Apple Silicon (`arm64`) only

Intel Macs (`x86_64`) and older macOS releases are not supported.

## Prebuilt release

Download the DMG and matching `-SHA256.txt` file from the [latest GitHub Release](https://github.com/uponom/LightQuickLook/releases/latest). Each release lists what changed. For example, the [1.5.0 release](https://github.com/uponom/LightQuickLook/releases/tag/v1.5.0) includes:

```text
LightQuickLook-1.5.0-unnotarized.dmg
LightQuickLook-1.5.0-unnotarized-SHA256.txt
```

LightQuickLook is free, open-source software and the project does not purchase an Apple Developer Program membership. The prebuilt application is ad hoc signed for bundle integrity, but it is **not signed with an Apple Developer ID certificate or notarized by Apple**. [Gatekeeper](https://support.apple.com/en-us/102445) may block the first launch.

The source for every release is available under its version tag. The accompanying SHA-256 file lets you verify that the downloaded DMG matches the release asset, but it does not replace Developer ID verification or Apple notarization.

### Install the prebuilt application

1. Download the DMG and its matching SHA-256 file from the same GitHub release.
2. Verify the download from Terminal (substitute the version you downloaded):

   ```sh
   cd ~/Downloads
   version=1.5.0
   shasum -a 256 -c "LightQuickLook-${version}-unnotarized-SHA256.txt"
   ```

   The command should report `OK` for the DMG.
3. Open the DMG, but **do not launch `LightQuickLook.app` from the DMG**.
   Running it there can make macOS register the mounted copy as another
   extension container.
4. Drag `LightQuickLook.app` onto the `Applications` shortcut. When upgrading
   an existing installation, confirm **Replace** so that only one production
   copy remains in `/Applications`.
5. Eject the `LightQuickLook` disk image in Finder before launching the app.
6. Open only the installed copy at `/Applications/LightQuickLook.app`.
   Gatekeeper may block the first attempt because the app is not Developer
   ID-signed or notarized.
7. If it is blocked, dismiss the warning with **Done**. In **System Settings → Privacy & Security**, scroll to Security, click **Open Anyway**, and confirm **Open**. Do this only for a verified download from this repository if you accept the unnotarized-build limitation.
8. After the app opens, check **System Settings → General → Login Items & Extensions → Quick Look** and enable LightQuickLook if it is disabled.
9. Select a supported file in Finder and press Space.

The **Open Anyway** option appears only after a blocked launch attempt. A managed Mac may prevent users from overriding Gatekeeper policy.

## Design

The app embeds a modern view-based Quick Look Preview Extension. Preview rendering uses only native `NSScrollView`, a TextKit 2-backed `NSTextView`, and attributed source text. The Foundation core performs bounded decoding and deterministic lexical highlighting in cancellable background tasks. The original source is not parsed into objects, reformatted, rendered as HTML, or executed.

Shipping dependencies are Apple system frameworks only. The app bundles no third-party packages, grammar databases, JavaScript runtimes or helper processes, and does not perform network requests or collect telemetry.

The three-position theme control uses a sun for **Light**, a moon for **Dark**, and **A** for **Auto**. **Auto** follows macOS appearance. The selected segment is highlighted and remembered across previews. The palettes are based on VS Code Dark 2026 and Light 2026. Operators and brackets use the full editor foreground for contrast.

Change the font size with `−` and `+`, `⌘−` and `⌘+`, or Control-scroll. The default is 13 pt and the supported range is 8–32 pt.

To find text, press **⌘F** in the floating Quick Look window or click **Find in preview**. Search is literal and case-insensitive. The preview marks the current match and scrolls it into view, aiming for the middle of the window. The focused field has a tinted background and a thick outline in the system accent color. The Quick Look toolbar mirrors this cue and shows **Search active** before you type. With a query entered, **↑ ↓ Matches** indicates that the keyboard arrows navigate results. The focus cues disappear when focus leaves the search field, even if the query stays visible. Clicking an on-screen arrow moves to the match and releases keyboard focus; the on-screen arrows remain available in the toolbar. To use the keyboard again, click the search field or press **⌘F**. The preview does not take keyboard focus back automatically. Deleting the query with **Backspace** keeps the editor open for another search. Click **×** or press **Esc** to clear and close it. The query is not saved between previews.

The destination text is laid out when you jump to a match; syntax colors can finish separately without holding up the jump. If that color update invalidates visible text fragments, the preview rebuilds the visible area without requiring another scroll.

Click **#** to show or hide line numbers. They are off by default, count logical source lines rather than visual wraps, and are not included in copied text. If a long line starts above the viewport, its number appears once next to its visible continuation. The gray numbers and vertical divider appear only when enabled; otherwise the text uses the full preview width. Syntax highlighting follows the visible area as you scroll, within the part of the file loaded for preview.

Large files can show the beginning before the rest has loaded or been highlighted. Once loading finishes, eligible large files with short ASCII lines support direct scrollbar and search jumps without laying out every intervening line. A giant wrapped line (for example, minified JSON) can still briefly pause after the first screen appears. Search covers only the original source loaded for preview (up to 8 MiB), not the truncation notice, and accepts queries of at most 1,024 UTF-16 code units. Select All switches indexed files to the full native text view and can take longer.

Hover over `?` in the preview toolbar to see the running extension's version, author, and GitHub URL. Click the URL to copy it to the clipboard, or move away to dismiss the card. The main LightQuickLook app can also open the repository in your browser.

See [sample files](Samples/README.md), [Architecture](Docs/ARCHITECTURE.md), [Theming](Docs/THEMING.md), [UTI research](Docs/UTI-Research.md), [Security](Docs/SECURITY.md), [security audit history](Docs/SECURITY-AUDIT.md), and [Performance](Docs/PERFORMANCE.md).
See [TODO](TODO.md) for open work and the [original plan](PLAN.md) for project history.

## Build from source

Building from source requires Xcode 26 or newer and an Apple Silicon Mac. Clone the repository, check out a version tag if you want the source of a particular release, then build and test the shared scheme:

```sh
git clone https://github.com/uponom/LightQuickLook.git
cd LightQuickLook
xcodebuild -list -project LightQuickLook.xcodeproj
xcodebuild test -project LightQuickLook.xcodeproj -scheme LightQuickLook \
  -destination 'platform=macOS,arch=arm64' \
  SWIFT_TREAT_WARNINGS_AS_ERRORS=YES CODE_SIGNING_ALLOWED=NO
```

For an app you can install, open `LightQuickLook.xcodeproj`, select the `LightQuickLook` scheme, and use **Sign to Run Locally** without a paid Developer ID certificate. See [Install a local Xcode build](#install-a-local-xcode-build) for the installation steps. The unsigned test command above is not an installation build.

### Package or publish a release

To build a local ad hoc-signed DMG with the same validation as GitHub Releases:

```sh
Scripts/build-release-dmg.sh
```

The script runs XCTest and static analysis, builds an optimized `arm64` Release, verifies the signed host and extension, and writes the DMG plus SHA-256 file to `dist/`. It does not publish a release or install the app. See [Release validation and CI](Docs/SECURITY.md#release-validation-and-ci) for the full gate.

Before tagging a release, add `Docs/releases/<tag>.md` (for example, `Docs/releases/v1.5.0.md`) with a short overview and a `## What's new` section with at least one user-facing bullet. Preview the description with `bash Scripts/render-release-notes.sh <tag>`.

Push the release commit to `main` before pushing its annotated `vMAJOR.MINOR.PATCH` tag. The workflow checks that the tagged commit is on `main`, that the tag matches both marketing versions, and that the build numbers match. It requires notes before building, then publishes the summary, installation guidance, GitHub's changelog, the verified DMG, and its SHA-256 file. After publication, check the description and verify the downloaded DMG against the published checksum.

### Core smoke test and benchmark

The pure Swift core has a standalone smoke test and benchmark:

```sh
swift run LightQuickLookSelfTest
swift run -c release LightQuickLookBenchmark
```

`Package.swift` is a local harness only; use the Xcode scheme above for the complete XCTest suite, including AppKit preview tests. See [Performance](Docs/PERFORMANCE.md) for the separate startup and scrolling benchmark. The Xcode production targets have no package dependency.

## Install a local Xcode build

1. Open `LightQuickLook.xcodeproj` in Xcode and select “Sign to Run Locally” or your development team for both the app and extension.
2. Build the `LightQuickLook` scheme.
3. For a production replacement, copy `LightQuickLook.app` to `/Applications`, confirm replacement, and launch only that copy so Launch Services discovers the extension. Avoid running multiple copies from Xcode product directories; they can create duplicate registrations.
4. Open System Settings → General → Login Items & Extensions → Quick Look and enable LightQuickLook if it is listed but disabled.
5. Select a sample file in Finder and press Space.

Verify registration with:

```sh
Scripts/diagnose-quicklook.sh /Applications/LightQuickLook.app
```

### Switch between production and development previews

Production and development builds can remain installed together, but only one
Quick Look extension should be elected at a time. The switch scripts expect:

- `/Applications/LightQuickLook.app` with app identifier
  `io.github.uponom.LightQuickLook` and extension identifier
  `io.github.uponom.LightQuickLook.Preview`;
- `/Applications/LightQuickLook Dev.app` with app identifier
  `io.github.uponom.LightQuickLook.Dev` and extension identifier
  `io.github.uponom.LightQuickLook.Dev.Preview`.

Activate the build that should handle Finder previews:

```sh
Scripts/activate-development.sh
Scripts/activate-production.sh
```

Both scripts validate the application and extension identifiers and code
signatures, elect one provider, ignore the other, reset Quick Look caches, and
verify the resulting PlugInKit state. They do not build, copy, or delete either
app; the selected build must already be installed at the expected path.
The shared Xcode scheme builds the production identifiers by default; renaming
the app alone does not create a separate Dev provider. A Dev build needs the
distinct identifiers above and must be signed after those identifiers are set.
Use `--dry-run` to validate and print the operations without changing system
state. Close and reopen Quick Look after switching; add `--restart-finder`
only if Finder still uses a stale provider. Override application paths with
`LIGHTQUICKLOOK_PRODUCTION_APP` and `LIGHTQUICKLOOK_DEVELOPMENT_APP`.

## Troubleshooting

- If previews do not appear, confirm the extension is enabled, close any open Quick Look window and reopen the file. Run `pluginkit -m -A -D -v -i io.github.uponom.LightQuickLook.Preview` to check the elected version and embedded path. Use `Scripts/activate-production.sh` if you need to reselect the installed production copy.
- macOS tracks extension-bearing app bundles by both identity and path. Building the same app into many `DerivedData` or temporary product directories can therefore create duplicate entries in System Settings. Keep one installed/registered copy, remove obsolete build products, and reopen System Settings after cleanup.
- Finder handler precedence can change when other preview applications are installed. Restart Finder or log out/in after changing competing extensions.
- PowerShell, HCL, JSON Lines, and Terraform state use application-owned exported UTIs declared by the host because macOS otherwise assigns machine-specific `dyn.*` types. TOML and INI use the system-declared `public.toml` and `com.microsoft.ini` types.
- Supporting `.sh` requires `public.shell-script`. This may also make LightQuickLook a candidate for other script types. These are not advertised as supported syntax; see [UTI research](Docs/UTI-Research.md#the-sh-compromise) for dispatch details.

## Current limitations

- Lexical highlighting is intentionally incomplete and does not validate syntax.
- The preview reads at most 8 MiB. When a larger file can be decoded, the preview includes a truncation notice rather than the remainder of the file.
- UTF-8, UTF-8 BOM, UTF-16 LE BOM, UTF-16 BE BOM, and a Windows-1252 fallback are supported; there is no general encoding detector.
- No folding, editing, or extensionless-file registration.

## Uninstall

Quit the host app, close any open Quick Look preview, and move `LightQuickLook.app` out of `/Applications` to the Trash. If you also installed a separate Dev build, remove it separately. There is no login item, background service, or helper to uninstall. The theme preference is stored locally by macOS.

## License

MIT — see [LICENSE](LICENSE).
