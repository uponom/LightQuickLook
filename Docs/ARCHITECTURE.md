# Architecture

LightQuickLook consists of three production targets:

1. `LightQuickLook`, a tiny SwiftUI host that explains extension activation and exports narrow application-owned PowerShell, HCL, JSON Lines, and Terraform state UTIs. TOML and INI use system-declared UTIs.
2. `LightQuickLookPreview`, a view-based Quick Look Preview Extension implementing `QLPreviewingController`.
3. `LightQuickLookCore`, a statically linked pure-Foundation library containing decoding, language detection, chunking, lexical highlighting, and literal source search.

The extension UI is native AppKit: the `−`, `+`, Light, Dark, Auto, `#`, and `?` controls sit above an `NSScrollView` with one non-editable, selectable `NSTextView`. The text view is explicitly initialized with TextKit 2 (`NSTextLayoutManager`), not the TextKit 1 compatibility path. Buttons, scoped Carbon hotkeys, and Control-scroll share one 8–32 pt font-size state. Finder owns the Quick Look panel and can consume Command key equivalents preview extensions would otherwise handle. System hotkeys are scoped to the local key window or the active preview in Finder. Font changes update font attributes in the native layout; in indexed mode they also rebuild the small text window around the same source position. Long lines can soft-wrap, and TextKit's suspicious-content layout protection stays enabled in both modes. No HTML, WebKit, temporary rendered files, or subprocesses are involved.

`CodePreviewView` selects a built-in palette from the persisted Auto/Light/Dark preference. The toolbar uses one AppKit `NSSegmentedControl` in single-selection mode with system sun and moon images and an A template image. Every image has an accessibility description and each segment has a tooltip. Token identity is retained for the styled viewport; a theme change recolors it and the truncation notice without re-reading or re-lexing the file. Unstyled text follows the effective appearance. `#` controls a separate gutter, not the source text. The `?` card displays bundle version metadata and copies the fixed repository URL on request.

## Preview pipeline

```text
untrusted URL
  → a single bounded file open and BOM-aware decoding
  → first readable text on the main actor; Quick Look completion once
     ├─ read/decode the rest and build the eligible line index off the main actor
     └─ lex and color the available viewport without delaying initial display
  → expose the full scroll range and continue viewport highlighting
```

Files larger than 16 KiB can show a decodable prefix while the loader continues reading from the same verified descriptor. Full decoding can supersede provisional UTF-8 if later bytes require Windows-1252. For a small file or an unavailable prefix, completion follows installation of the full decoded preview, still without waiting for syntax colors. A scheduling gap lets the host present the prefix before expanding it. Opening a different file or dismissing the preview cancels obsolete work.

Eligible documents use a fixed-height indexed scroll surface and the single native text view lays out a small window around the visible source lines. Eligibility starts at 512 KiB of ASCII text and requires at least 512 logical lines, LF or CRLF line endings, and rows of at most 512 columns (tabs count as eight); printable ASCII, tabs and those line breaks are accepted. The window's source offset maps syntax colors, search marks and gutter labels back to the original document. Only Select All switches to the full native document. Wrapped and complex text retains native layout; the controller appends the remainder once when the prefix is still compatible, or replaces the provisional text when it is not.

The toolbar search operates on the same decoded source, starting at the current view and falling back to the beginning if needed. A short debounce and cancellable background Foundation lookups keep scanning off the main actor. Search publishes the first match before finding its neighbors and retains only the current match and one range in each direction. When the prefix becomes the complete preview, any active query is rechecked. Indexed jumps translate source offsets into logical rows; wrapped documents use native TextKit geometry. The match background is independent of syntax colors and plain-text selection.

A search jump in an indexed file installs the destination window before moving the clip view. For native TextKit layout, search lays out the match anchor, positions the clip and updates the viewport. For wrapped text it keeps the source anchor briefly while estimates settle; scrolling manually or changing the query cancels pending corrections. It never scrolls from inside a TextKit fragment enumeration. Removing the old search mark and adding a distant new one use separate paint edits so the intervening text isn't invalidated. Both paths show source without waiting for a lexer batch.

Finder owns its Quick Look window and can keep keyboard focus even when the extension's embedded field reports a local first responder. Pressing Command-F or clicking the toolbar field explicitly opens a small non-activating AppKit panel. Only its active field editor handles unmodified Up and Down for a nonempty query. The embedded match buttons can still navigate results without giving the editor focus. Source text selection and copy use AppKit's native responder chain.

The editor releases focus on source mouse-down, key resignation, a different foreground Finder window, or a move/resize of the host window. Only an explicit search action can key the panel. Clearing with either cancel button or Escape closes the editor and clears the query. Losing focus without clearing preserves the query in the embedded toolbar. The foreground check can close the panel but cannot open it; no arrow is registered globally.

The regular search field action and the field-editor change notification both synchronize the query. Neither dismisses the editor when the query becomes empty. Backspace therefore clears the match and pending search but leaves the field focused; the cancel button and Escape are separate dismissal actions.

The accent fill and outline live in a separate, click-through layer above the field. AppKit can repaint the editor without repainting away the focus cue. A visible key window, the actual field editor as first responder, and explicit keyboard ownership determine the cue and arrow routing. Finder's embedded toolbar mirrors the editor's visual state and shows a short status, but it does not become a second keyboard editor. The detached hint has fixed space and appears only with a nonempty query. The nonactivating editor is ordered forward only as part of explicit opening. Clicking either on-screen arrow moves to a match and releases keyboard ownership; a later foreground-window check can only turn the cue off or refresh it, not open or rearm the panel.

The scoped Carbon registration for Command-F is independent of the zoom shortcuts. A zoom conflict keeps working registrations intact and does not prevent opening search. Failed registrations are retried at most once per second while in scope. Opening from Carbon is deferred until the shortcut callback returns, and the foreground Finder window ID is rechecked before the search editor takes focus.

A per-document lexer session records state at chunk boundaries; a first jump into unmapped text scans preceding chunks once without retaining their tokens. The renderer keeps a small guard band around the viewport and limits paint edits to nearby text. Storage edits notify the hosted text view of color changes; relying only on transient rendering attributes could leave stale plain glyphs on Finder's surface after a scrollbar jump. After a search, a deferred color edit can invalidate those fragments without changing the viewport's reported bounds. The preview checks continuous coverage by laid-out fragments (or the real end of the document), not just viewport bounds. If coverage is missing, it lays out by the visible rectangle and invalidates only that display area. The optional gutter labels each visible logical line once, including a wrapped continuation whose start has scrolled off-screen. File handles are scoped to the bounded load only.

## Syntax model and extension points

`SyntaxHighlighter` accepts source plus a small `LexerState` and returns UTF-16 `NSRange` token spans. JSON Lines and Terraform state reuse the JSON scanner. Other registered formats use YAML, TOML, INI, PowerShell, Bash, or Terraform/HCL scanners. The core still contains a source-oriented Markdown scanner, but Finder's Markdown content types are intentionally not registered by the extension. Scanners do not validate or evaluate input.

Adding a format requires extension mapping, automated tests, a sample, and a justified Quick Look UTI declaration; reuse an existing lexer when the syntax matches. Otherwise add a `SourceLanguage` case and lexer/factory branch. See [UTI research](UTI-Research.md) for the difference between Finder dispatch and language detection.

## Limits

- initial highlight batch: 32 Ki UTF-16 code units;
- viewport lexer windows: at most eight chunks of about 32 Ki UTF-16 code units each; an initial jump may scan earlier chunks to recover lexer state;
- retained highlighting: at most 250,000 token spans per viewport window;
- first read: 16 KiB, subsequent read unit: 256 KiB;
- maximum bytes previewed: 8 MiB;
- files larger than the limit receive a neutral truncation notice.

Source is decoded without reformatting or execution. The byte cap applies before decoding, and the truncation notice is display text, not part of the original source file.
