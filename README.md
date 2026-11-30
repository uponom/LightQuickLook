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

Prebuilt versions are published on the [GitHub Releases](https://github.com/uponom/LightQuickLook/releases) page as:

```text
LightQuickLook-1.5.0-unnotarized.dmg
LightQuickLook-1.5.0-unnotarized-SHA256.txt
```

LightQuickLook is free, open-source software and the project does not purchase an Apple Developer Program membership. The prebuilt application therefore has a consistent ad hoc code signature, but it is **not signed with an Apple Developer ID certificate and is not notarized by Apple**. macOS cannot verify the developer or confirm that Apple scanned the downloaded application, so Gatekeeper will warn or block the first launch.

The source for every release is available under its version tag. The accompanying SHA-256 file lets you verify that the downloaded DMG matches the release asset, but it does not replace Developer ID verification or Apple notarization.

### Install the prebuilt application

1. Download `LightQuickLook-1.5.0-unnotarized.dmg` and its SHA-256 file from GitHub Releases.
2. Optionally verify the download from Terminal:

   ```sh
   cd ~/Downloads
   shasum -a 256 LightQuickLook-1.5.0-unnotarized.dmg
   cat LightQuickLook-1.5.0-unnotarized-SHA256.txt
   ```

   The two hashes must match.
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
7. If it is blocked, open System Settings → Privacy & Security, scroll to Security, click **Open Anyway**, then confirm **Open**. Only bypass this warning if you downloaded the app from this repository and accept the unnotarized-build limitation.
8. Launch LightQuickLook once so Launch Services discovers its embedded extension.
9. Open System Settings → General → Login Items & Extensions → Quick Look and enable LightQuickLook.
10. Select a supported file in Finder and press Space.

The **Open Anyway** option appears only after a blocked launch attempt. A managed Mac may prevent users from overriding Gatekeeper policy.

## Design

The app embeds a modern view-based Quick Look Preview Extension. Preview rendering uses only native `NSScrollView`, a TextKit 2-backed `NSTextView`, and attributed source text. The Foundation core performs bounded decoding and deterministic lexical highlighting in cancellable background tasks. The original source is not parsed into objects, reformatted, rendered as HTML, or executed.

Shipping dependencies are Apple system frameworks only. There are no Swift packages, CocoaPods, grammar databases, JavaScript runtimes, network calls, telemetry, helper processes, or copied third-party source.

The preview follows the system appearance using palettes based on VS Code Dark 2026 and Light 2026, including relevant inherited Dark+/Light+ scope precedence. Operators and brackets deliberately use the full editor foreground color for reliable contrast.

Font size can be changed for the current preview with the `−` and `+` controls above the source, with `⌘−` and `⌘+`, or by scrolling while holding Control. The supported range is 8–32 pt. Scaling updates TextKit 2 font attributes while preserving the existing syntax-token data.

Click **#** to show or hide line numbers. They are off by default, count logical source lines rather than visual wraps, and are not included in copied text. If a long line starts above the viewport, its number appears once next to its visible continuation. The gray numbers and vertical divider appear only when enabled; otherwise the text uses the full preview width. Syntax highlighting follows the visible area as you scroll, within the part of the file loaded for preview.

Large files can show a readable first screen before syntax highlighting and the rest of the file are ready. Once the full source has been read, the scrollbar can jump directly across eligible large files with short ASCII lines without laying out every intervening line. Wrapped or more complex text uses native text layout. Whole-document actions such as Find and Select All still operate on the full loaded preview.

Hover over `?` in the preview toolbar to see the running extension's version, author, and GitHub URL. Click the URL to copy it to the clipboard, or move away to dismiss the card. The main LightQuickLook app can also open the repository in your browser.

See [Architecture](Docs/ARCHITECTURE.md), [Theming](Docs/THEMING.md), [UTI research](Docs/UTI-Research.md), [Security](Docs/SECURITY.md), the [2026-08-11 security audit](Docs/SECURITY-AUDIT.md), and [Performance](Docs/PERFORMANCE.md).

## Build from source

Building from source avoids relying on the downloadable binary, but requires Xcode 26 or newer. Clone the repository and run the tests:

```sh
git clone https://github.com/uponom/LightQuickLook.git
cd LightQuickLook
xcodebuild -list -project LightQuickLook.xcodeproj
xcodebuild test -project LightQuickLook.xcodeproj -scheme LightQuickLook -destination 'platform=macOS,arch=arm64' CODE_SIGNING_ALLOWED=NO
```

Then open `LightQuickLook.xcodeproj` in Xcode, select the `LightQuickLook` scheme, and build it. Xcode can use **Sign to Run Locally** without a paid Developer ID certificate. Copy the resulting `LightQuickLook.app` to `/Applications`, launch it once, and enable the extension as described above.

To reproduce the ad hoc-signed DMG used by GitHub Releases:

```sh
Scripts/build-release-dmg.sh
```

The script runs the complete test suite, builds an optimized `arm64` Release, verifies the host and extension signatures and architectures, and writes the DMG plus SHA-256 file to `dist/`.

Before tagging a release, add `Docs/releases/<tag>.md` (for example, `Docs/releases/v1.5.0.md`) with a short overview and a `## What's new` section with at least one user-facing bullet. Preview the description with `bash Scripts/render-release-notes.sh <tag>`.

Pushing an annotated version tag runs the dedicated release workflow. The workflow checks both bundle versions and requires the version-specific notes before building. It publishes the notes, GitHub's generated changelog, the verified DMG, and its SHA-256 file.

The pure Swift core can also be compiled and smoke-tested without third-party tools:

```sh
swift run LightQuickLookSelfTest
swift run -c release LightQuickLookBenchmark
```

`Package.swift` is a local testing/benchmark harness only; the Xcode production targets have no package dependency.

## Install a local Xcode build

1. Open `LightQuickLook.xcodeproj` in Xcode and select “Sign to Run Locally” or your development team for both the app and extension.
2. Build the `LightQuickLook` scheme.
3. Copy `LightQuickLook.app` to `/Applications` (or run it once from Xcode) and launch it once so Launch Services discovers the embedded extension.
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
Use `--dry-run` to validate and print the operations without changing system
state. Add `--restart-finder` only if Finder continues to use a preview that was
already open. Application paths can be overridden for testing with
`LIGHTQUICKLOOK_PRODUCTION_APP` and `LIGHTQUICKLOOK_DEVELOPMENT_APP`.

## Troubleshooting

- If previews do not appear, confirm the extension is enabled, move/relaunch the app, and inspect `pluginkit -mAvvv -p com.apple.quicklook.preview`.
- macOS tracks extension-bearing app bundles by both identity and path. Building the same app into many `DerivedData` or temporary product directories can therefore create duplicate entries in System Settings. Keep one installed/registered copy, remove obsolete build products, and reopen System Settings after cleanup.
- Finder handler precedence can change when other preview applications are installed. Restart Finder or log out/in after changing competing extensions.
- PowerShell, HCL, JSON Lines, and Terraform state use application-owned exported UTIs declared by the host because macOS otherwise assigns machine-specific `dyn.*` types. TOML and INI use the system-declared `public.toml` and `com.microsoft.ini` types.
- Supporting `.sh` requires `public.shell-script`. This may also make LightQuickLook a candidate for Ruby, Perl, PHP, and zsh files; those unsupported extensions safely fall back to plain text. Details and evidence are in `Docs/UTI-Research.md`.

## Current limitations

- Lexical highlighting is intentionally incomplete and does not validate syntax.
- Files larger than 8 MiB are truncated in the preview.
- UTF-8, UTF-8 BOM, UTF-16 LE BOM, UTF-16 BE BOM, and a Windows-1252 fallback are supported; there is no general encoding detector.
- No folding, editing, nested fenced-language highlighting, or extensionless-file registration.

## Uninstall

Delete `LightQuickLook.app`. There is no background service, login item, preferences database, or helper to remove.

## License

MIT — see [LICENSE](LICENSE).
