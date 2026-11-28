# LightQuickLook versioning

After each completed change to the application (including its Quick Look
extension), bump the patch version for bug fixes (e.g. `1.3.0` → `1.3.1`), or
bump the minor version and reset the patch to zero for new features. Update
`CFBundleShortVersionString` in both `LightQuickLook/Info.plist` and
`LightQuickLookPreview/Info.plist` and increment their shared `CFBundleVersion`.
Keep the two bundles in sync. A version bump does not itself publish a release.
