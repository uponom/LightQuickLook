# Security and privacy

LightQuickLook treats every previewed file as untrusted bytes.

## Data flow

Previewed data flows only from local file bytes → bounded decoding → lexical token classification → native attributed text. The app never executes source, evaluates interpolation, follows file references, resolves Terraform modules, loads Markdown resources, or invokes a shell/interpreter. Clicking the About card's GitHub URL copies only the fixed repository address, never previewed content. The preview extension does not open the browser.

## Sandbox and entitlements

Both the host and extension entitlements contain only:

```xml
<key>com.apple.security.app-sandbox</key><true/>
```

There is no network client/server, automation, camera, microphone, location, contacts, calendar, accessibility, screen recording, hardware, App Group, or background entitlement. Quick Look grants the extension access to the file being previewed.

## Privacy properties

- network requests: none;
- telemetry, analytics, advertisements, crash-reporting SDKs: none;
- accounts and identifiers: none;
- update checks and background services: none;
- third-party runtime dependencies: zero;
- third-party build dependencies: zero;
- copied external source files: zero.

## Defensive behavior

Reads are capped at 8 MiB. The loader opens the final path without following symbolic links, validates the same descriptor as a regular file, and closes it immediately after loading. BOM checks precede binary heuristics, malformed/unsupported encodings produce a neutral message, and token ranges use overflow-safe bounds checks before attribution. Cancellation is checked during reads and between expensive stages and chunks.

Syntax highlighting retains at most 250,000 token spans for the current viewport and nearby text. Scrolling replaces those spans with a new bounded window; earlier text does not consume the new window's budget. The lexer retains compact checkpoints rather than token spans for skipped text, and the full decoded preview stays readable while highlighting catches up.

The Carbon registrations for Command-minus and Command-plus are limited to the active preview. Finder owns its Quick Look panel, so the extension also checks that the preview is visible, Finder is frontmost, and its foremost document or floating window matches the preview panel. The check uses window metadata, not screen contents or a global keyboard event monitor. The action rechecks that scope before changing the font size, and registrations stop when the preview is dismissed or leaves the foreground.

## Release validation and CI

[`Scripts/build-release-dmg.sh`](../Scripts/build-release-dmg.sh) is the canonical release gate. It treats compiler warnings as errors, runs all tests and the Xcode Release static analyzer, builds an arm64 release, and rejects the result unless both the host app and preview extension:

- pass strict code-signature verification;
- contain exactly one entitlement: App Sandbox;
- have Hardened Runtime in their CodeDirectory flags;
- have matching bundle versions and arm64-only executables.

The script also creates the unnotarized DMG, verifies the disk image, and writes its SHA-256 checksum. [The validation workflow](../.github/workflows/security.yml) runs this same complete gate on every pull request and every push to `main` using an Apple-silicon macOS 26 runner. The separate [release workflow](../.github/workflows/release.yml) runs only for version tags, requires the tag to match both bundle versions, reruns the gate, verifies the checksum, and publishes the DMG plus checksum to GitHub Releases. Remote CI and release status are authoritative only after the workflows have run on GitHub.

## Audit commands

After a full Xcode Release build:

```sh
codesign -d --entitlements :- <app>
codesign -d --entitlements :- <app>/Contents/PlugIns/LightQuickLookPreview.appex
codesign -dv --verbose=4 <app>
codesign -dv --verbose=4 <app>/Contents/PlugIns/LightQuickLookPreview.appex
otool -L <app>/Contents/MacOS/LightQuickLook
otool -L <app>/Contents/PlugIns/LightQuickLookPreview.appex/Contents/MacOS/LightQuickLookPreview
rg -n 'URLSession|NWConnection|Process\(|NSTask|system\(|popen\(|WKWebView|JavaScript' LightQuickLook LightQuickLookPreview LightQuickLookCore
```

The source scan finds no production networking, process execution, WebKit, or JavaScript API use. The final binary/signing inspection passed for an ad-hoc Hardened Runtime build. See [the security audit history](SECURITY-AUDIT.md) for the full checklist, findings, sanitizer results, and the Developer ID/notarization limitation.
