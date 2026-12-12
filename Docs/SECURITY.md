# Security and privacy

LightQuickLook treats every previewed file as untrusted bytes.

## Data flow

Previewed data flows from local file bytes through bounded decoding to native text; the lexer only classifies token ranges and is not required to show the first text. The app never executes source, evaluates interpolation, follows file references, resolves Terraform modules, loads Markdown resources, or invokes a shell/interpreter. Copying selected source is a user action. Clicking the About card's GitHub URL copies only the fixed repository address; the extension does not open the browser. The separate host app has a user-initiated link to the repository in the default browser.

## Sandbox and entitlements

Both the host and extension entitlements contain only:

```xml
<key>com.apple.security.app-sandbox</key><true/>
```

There is no network client/server, automation, camera, microphone, location, contacts, calendar, accessibility, screen recording, hardware, App Group, or background entitlement. Quick Look grants the extension access to the file being previewed.

## Privacy properties

- network requests by the app or extension: none;
- telemetry, analytics, advertisements, crash-reporting SDKs: none;
- accounts and identifiers: none;
- update checks and background services: none;
- UI preferences: the theme is stored locally in `UserDefaults`; previewed file contents are not stored there;
- Find in preview: query and match ranges stay in memory for the current preview; there is no search history, system-wide text monitoring, or new entitlement;
- third-party runtime dependencies: zero;
- third-party build dependencies: zero;
- copied external source files: zero.

## Defensive behavior

Reads are capped at 8 MiB. The loader opens the final path without following symbolic links, validates that same descriptor as a regular file, and closes it at the end of loading. The optional early prefix uses the same descriptor and decoder checks, avoids displaying an incomplete Unicode scalar, and does not make a provisional decision to fall back to Windows-1252. Full decoding is authoritative. Unsupported or binary input produces a neutral message. Token ranges are bounds-checked before attribution, and changing files or dismissing the preview cancels obsolete reads and highlighting.

Syntax highlighting retains at most 250,000 token spans for the current viewport and nearby text. Scrolling replaces that window; earlier text does not consume the new window's budget. The lexer retains checkpoints rather than token spans for skipped text. Eligible large documents use indexed layout, while non-indexed text uses native layout with suspicious-content protection enabled. The read and token caps are not a hard memory or latency limit for layout; see the [large wrapped line measurements](PERFORMANCE.md#progressive-startup-and-indexed-scrolling-150).

The Carbon registrations for Command-minus and Command-plus are limited to the active preview. Command-F is registered only for the active floating Finder Quick Look window, not for Finder's inline preview or ordinary windows. The extension checks visibility, the foreground app and window metadata rather than screen contents or a global keyboard event monitor. The action rechecks that scope; registrations stop when the preview is dismissed or leaves the foreground. Ordinary search characters are handled by a native field editor only after explicit activation.

The search editor only takes focus in response to an explicit search action. Losing focus does not arm a keyboard recovery or register unmodified arrow keys as system hotkeys.

## Release validation and CI

[`Scripts/build-release-dmg.sh`](../Scripts/build-release-dmg.sh) is the canonical release gate. It treats compiler warnings as errors, runs all tests and the Xcode Release static analyzer, builds an arm64 release, and rejects the result unless both the host app and preview extension:

- pass strict code-signature verification;
- contain exactly one entitlement: App Sandbox;
- have Hardened Runtime in their CodeDirectory flags;
- have matching bundle versions and arm64-only executables.

The script also creates the unnotarized DMG, verifies the disk image, and writes its SHA-256 checksum. [The validation workflow](../.github/workflows/security.yml) runs this gate on pull requests and pushes to `main` using the [GitHub-hosted `macos-26` arm64 runner](https://docs.github.com/en/actions/reference/runners/github-hosted-runners). The separate [release workflow](../.github/workflows/release.yml) requires a version tag reachable from `main`, matching versions and build numbers, and version-specific release notes. It reruns the gate, verifies the checksum, and publishes the description, DMG and checksum. The checksum checks the downloaded bytes; it is not a Developer ID signature or notarization. See the [recorded 1.5.0 validation](SECURITY-AUDIT.md#release-validation--150) for what actually ran.

## Audit commands

From the repository root, use the installed Release app or change `app` to the path of a specific build:

```sh
app=/Applications/LightQuickLook.app
preview="$app/Contents/PlugIns/LightQuickLookPreview.appex"
codesign --verify --deep --strict "$app"
codesign -d --entitlements :- "$app"
codesign -d --entitlements :- "$preview"
codesign -dv --verbose=4 "$app"
codesign -dv --verbose=4 "$preview"
otool -L "$app/Contents/MacOS/LightQuickLook"
otool -L "$preview/Contents/MacOS/LightQuickLookPreview"
rg -n 'URLSession|NWConnection|Process\(|NSTask|system\(|popen\(|WKWebView|JavaScript' LightQuickLook LightQuickLookPreview LightQuickLookCore
```

Use these commands to inspect a specific build. See [the security audit history](SECURITY-AUDIT.md) for the dated checklist, findings, sanitizer results, and release-validation evidence; earlier sanitizer results do not cover later changes.
