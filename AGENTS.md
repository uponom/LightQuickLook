# LightQuickLook versioning

After each completed change to the application (including its Quick Look
extension), bump the patch version for bug fixes (e.g. `1.3.0` → `1.3.1`), or
bump the minor version and reset the patch to zero for new features. Update
`CFBundleShortVersionString` in both `LightQuickLook/Info.plist` and
`LightQuickLookPreview/Info.plist` and increment their shared `CFBundleVersion`.
Keep the two bundles in sync. A version bump does not itself publish a release.

## Keep documentation current

Every project change must be reflected in the relevant Markdown documentation in
the same change. Update `README.md` for user-visible behavior, supported formats,
requirements and usage; update `Docs/` for architecture, security, performance,
build or release details; and update `TODO.md` when work is completed or deferred.
Add automated tests for new behavior and bug fixes, and document meaningful
validation limits. Keep dated audits, benchmark baselines and published release
notes as historical records. Documentation-only changes do not require an app
version bump.
