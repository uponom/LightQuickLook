# Architecture

LightQuickLook consists of three production targets:

1. `LightQuickLook`, a tiny SwiftUI host that explains extension activation and exports narrow application-owned PowerShell, HCL, JSON Lines, and Terraform state UTIs. TOML and INI use system-declared UTIs.
2. `LightQuickLookPreview`, a view-based Quick Look Preview Extension implementing `QLPreviewingController`.
3. `LightQuickLookCore`, a statically linked pure-Foundation library containing decoding, language detection, chunking, and lexical highlighting.

The extension UI is native AppKit: a compact theme and font-size control bar sits above an `NSScrollView` containing a non-editable, selectable `NSTextView`. The text view is explicitly initialized with TextKit 2 (`NSTextLayoutManager`); the legacy frame initializer and TextKit 1 compatibility layout manager are not used. Buttons, scoped Carbon hotkeys, and Control-scroll events share one bounded 8–32 pt font-size state. Finder owns the Quick Look panel and may consume Command key equivalents before ordinary AppKit events reach the extension. The extension registers its shortcuts only for a local key window or a visible preview in Finder's foreground Quick Look panel. Font changes update the layout-affecting font attributes in `NSTextStorage` while retaining the compact syntax-token index, so syntax scanning is not repeated. The buttons use AppKit's native mouse-tracking loop and treat repeated clicks as separate font-size actions. Long pathological lines switch to soft wrapping and TextKit 2 suspicious-content layout protection. No HTML, WebKit, temporary rendered files, or subprocesses are involved.

`CodePreviewView` selects the VS Code 2026 light or dark palette from the persisted automatic/light/dark preference. Token identity is retained in a compact range index, allowing an already open preview to be recolored when the system appearance or explicit theme changes without re-reading or re-highlighting the file. Unstyled text follows the AppKit appearance; changing themes only updates the already styled range and the truncation notice.

## Preview pipeline

```text
untrusted URL
  → bounded read (maximum 8 MiB)
  → BOM-aware decoding and binary guard
  → extension-first language detection
  → stateful lexer for the first UTF-16-safe 32 KiB batch off the main actor
  → full plain text plus the first token batch installed on the main actor
  → Quick Look completion handler
  → cancellable lexer work for the visible range and nearby chunks
  → retain lexer checkpoints, replace the previous window of token spans
  → bounded TextKit 2 content-storage attribute transactions on the main actor
```

The first highlight batch completes preparation before Quick Look presents the preview. A per-document lexer session records state at chunk boundaries; a first jump into unmapped text scans preceding chunks once without retaining their tokens. The token window is wider than the region actually styled in text storage. The renderer keeps a small guard band around the viewport, changes only the entering and leaving ranges when that band moves, and never replaces the original characters. Disjoint ranges use separate TextKit 2 editing transactions to avoid invalidating the intervening text. Storage edits notify the hosted text view of color changes; relying only on transient rendering attributes could leave stale plain glyphs on Finder's surface after a scrollbar jump. The optional gutter labels each visible logical line once, including a wrapped continuation whose start has scrolled off-screen. It shares the binary search for visible wraps with highlighting and uses a line index built on demand. File handles are scoped to the bounded load only.

## Syntax model and extension points

`SyntaxHighlighter` accepts source plus a small `LexerState` and returns UTF-16 `NSRange` token spans. Implementations exist for JSON/JSON Lines/Terraform state, YAML, TOML, INI, PowerShell, Bash, Terraform/HCL, and source-oriented Markdown. JSON Lines and Terraform state reuse the JSON scanner without introducing separate language modes. The TOML scanner preserves multiline-string state across processing batches; the INI scanner recognizes sections, assignments, typed scalar values, and comments. They are scanners, not parsers, and do not validate or evaluate input.

Adding a future language requires a new `SourceLanguage` case, extension mapping, lexer, factory branch, tests, and justified UTI declaration. UI and loading code remain unchanged. This is the intended path for adding formats such as additional shell dialects without introducing a grammar runtime.

## Limits

- initial highlight batch: 32 Ki UTF-16 code units;
- viewport lexer chunks: up to 32 Ki UTF-16 code units each, at most eight per request;
- bounded file-reading unit: 256 KiB;
- maximum bytes previewed: 8 MiB;
- files larger than the limit receive a neutral truncation notice.

Text is preserved exactly within the byte limit. Registered formats are not reformatted or executed.
