# Performance

## Find in preview

Search shares the already-decoded document, runs literal lookups off the UI thread, and does not retain an array of all matches. On eligible indexed files, jumping to a match lays out the same small window as a scrollbar jump. A match in a giant wrapped line still needs TextKit geometry; the standalone startup benchmark results below are not search timings.

The XCTest suite covers Command-F routing, keyboard events in the search panel, prefix-to-full loading, distant jumps without materializing the indexed file, and centering in a wrapped line. The tests run in an AppKit process; Finder's key routing must be checked separately with Finder in the foreground. Verify both clicking the toolbar field and opening search with Command-F, then enter characters with the keyboard. Setting a field value through Accessibility checks the search engine, but not keyboard focus.

The shortcut regression simulates occupied zoom shortcuts and verifies that Command-F still opens a highlighted editor. It also checks that a window change during deferred delivery does not open the editor over a different preview. It does not replace a real system-level Command-F check, since key events injected directly into Finder can bypass Carbon.

Focus regressions cover release on switching apps, selecting a different Finder window, moving the host window, clicking the source, and clearing. They also check that the on-screen match buttons work after focus is released and that source keys are not intercepted. For host-level checks in Finder, clear with × and press Down to select another file, click a different Finder item without closing Quick Look, and drag the preview by its title bar after returning from another app. Automated AppKit tests inject the host-window transition; they do not prove Finder delivers an actual cross-process mouse/keyboard event.

The search-jump regression alternates forward and backward between distant matches in indexed and wrapped Terraform state fixtures. It checks that the match and surrounding rows are laid out on the landing viewport, and checks native storage edits so that moving a search mark cannot invalidate the entire span between matches.

A separate regression exercises two successive search jumps in a synthetic, non-wrapping state document and checks that the visible rows remain continuously laid out after the deferred syntax paint. For the Finder-hosted regression check, inspect the displayed frame after the second jump before any wheel or trackpad input; checking only the source string or scroll position misses the blank-window failure.

## Progressive startup and indexed scrolling (1.5.0)

Same Apple Silicon Mac, macOS 27.2.1, and test fixtures in both versions. These are medians of three processes per version in a standalone AppKit window, with line numbers off. They are not timings from pressing Space in Finder. Each scroll statistic is first computed per run, then summarized across runs.

| Fixture | Metric | 1.4.5 | 1.5.0 |
| --- | --- | ---: | ---: |
| Multiline JSON, 5,985,066 bytes | First display pass | 1,151 ms | 23 ms |
| | Full scrollbar range available | 1,151 ms | 99 ms |
| | Scroll interval p95 / maximum | 19.37 ms / 1,867 ms | 19.92 ms / 20 ms |
| | Peak process RSS | 538 MiB | 112 MiB |
| Minified JSON, 1,645,007 bytes | First display pass | 359 ms | 19 ms |
| | Full scrollbar range available | 359 ms | 431 ms |
| | Scroll interval p95 / maximum | 151.78 ms / 240 ms | 146.90 ms / 151 ms |
| | Peak process RSS | 338 MiB | 423 MiB |
| Small JSON, 41 bytes | First display pass | 15.4 ms | 14.6 ms |

For the multiline file, indexed layout mainly removed long stalls; p95 did not materially change. The minified file did not qualify for indexed layout. Native wrapping still caused a delay after the first display (about 257 ms at the median, 86–262 ms across the three runs) and raised peak memory in this benchmark. A faster first display does not guarantee smooth scrolling or a faster full layout on a single giant line.

The actual Finder smoke tests covered open-by-Space, long scrollbar jumps, colors, and line numbers with the 1.5.0 Dev build. Opening and scrolling the multiline fixture was also verified with the installed production build. Those were behavior checks, not timing measurements.

## Reproduce the AppKit benchmark

`bash Scripts/benchmark-preview.sh SOURCE_TREE BUILD_DIRECTORY FILE [FILE ...]` compiles the preview controller and view from the given source tree with Swift `-O` and runs them in a standalone AppKit window. Use the same Mac, OS, fixtures and window size for both versions. Use `BENCHMARK_RUN_ONLY=1` to reuse a benchmark build or `BENCHMARK_LINE_NUMBERS=1` to exercise the gutter on revisions that support it. The benchmark is not shipped in the app.

The driver reports the preparation callback, first display pass, first text length and time until the whole scroll range is available. The indexed mode never puts the whole document in text storage during normal scrolling. `readiness_tick_max_ms` is the longest observed main-actor check or layout pass while waiting for expansion. After a jump to the middle, the driver feeds 120 steps at a nominal 60 Hz; frame intervals include main-actor delays. It does not measure physical display frames or Finder startup.

## Historical core benchmark

- machine: Apple Silicon (`arm64`)
- macOS: 26.6.1 (25G76)
- compiler: Apple Swift 6.3.3
- Xcode: 26.6 (17F113)
- SDK: macOS 26.5
- build: SwiftPM Release (`-O`)
- input: synthetic JSON containing ASCII, Cyrillic, umlauts, and emoji
- command: `swift run -c release LightQuickLookBenchmark`

These measurements describe the original lexer and attributed-string benchmark, not the 1.5.0 preview or Finder startup. The Release build of that period was also smoke-tested on real YAML and JSON Quick Look previews.

| Input bytes | Decode | Highlight/chunk | Attributed construction |
|---:|---:|---:|---:|
| 100 KiB | 0.160 ms | 0.932 ms | 54.415 ms (cold AppKit start) |
| 256 KiB | 0.230 ms | 2.436 ms | 11.107 ms |
| 1 MiB | 0.627 ms | 15.829 ms | 27.338 ms |
| 8 MiB | 3.046 ms | 83.416 ms | 216.747 ms |

Peak RSS for the benchmark process at 8 MiB was 135.1 MiB. The benchmark retains all highlighted chunks to measure full attribution; the live extension now retains a bounded viewport window of token spans instead.

The measured 256 KiB and 1 MiB lexer times are comfortably below the initial 100 ms goals, and the 8 MiB decode + lexical + attribution work totals about 303 ms. AppKit cold-start cost and Finder/Quick Look overhead are separate.

At the time of this benchmark, interactive font scaling used `NSScrollView` magnification. The current preview uses real font sizes in TextKit 2; see [Architecture](ARCHITECTURE.md) for the indexed and native paths.

The preview text view is explicitly constructed with TextKit 2 (`NSTextLayoutManager`) on macOS 26 and later. Automated coverage verifies that loading attributed content does not fall back to TextKit 1.

## Historical AppKit measurements through 1.4.4

Apple Silicon, macOS 27.2.1, Swift 6.4.2. Multiline fixture: 5,985,066 bytes; line numbers off. Runtimes below are medians of three processes per version, and the frame tail is the median of each run's 95th percentile. “Before” means the local 1.4.3 source tree at the start of this change, not a public GitHub release.

| Revision | Preparation callback | Full text available | Scroll interval p95 | Peak process RSS |
| --- | ---: | ---: | ---: | ---: |
| TextKit 2 migration (`16193a8`) | 282 ms | 7.10 s | 19.26 ms | 1,518 MiB |
| Before this change | 1.40 s | 1.40 s | 694.53 ms | 533 MiB |
| 1.4.4 (final installed code) | 1.30 s | 1.30 s | 19.21 ms | 535 MiB |

The short-line test had occasional much longer stalls despite the p95 improvement: maximum intervals in the final 1.4.4 runs were approximately 2.02–2.06 s. The old migration revision stalled for roughly 4.9–5.2 s in the same test. Peak RSS reflects the standalone benchmark process and not the installed Quick Look extension's process.

The 1,645,007-byte single-line fixture had a 223 ms median p95 in three runs before the final theme adjustment versus 474 ms in one pre-change run. One validation run with the final 1.4.4 code measured 174 ms. The historical revision returned its first 262,144 UTF-16 units at about 19 s, already beyond the harness's full-text cut-off; there is no comparable vertical-scroll result. With line numbers on, separate pre-theme 1.4.4 runs measured 79.54 ms for the multi-line fixture and 390.53 ms for the single-line fixture. In 1.4.4 the single-line file had no visible gutter labels away from its start, so the delta is consistent with extra live viewport/layout work, not label drawing alone. Version 1.4.5 shows a label for the visible continuation; the figures above predate that fix.

See [open performance work](../TODO.md) for the next optimization targets.

## Bundle size

The locally installed 1.5.0 Release app occupies 732 KiB of allocated disk space (`du -sk`), including 648 KiB for its embedded preview extension. The separately built [GitHub release DMG](https://github.com/uponom/LightQuickLook/releases/tag/v1.5.0) is 463,204 bytes (about 452 KiB). Allocated space and compressed download size are different measurements. The project embeds no fonts, grammar databases, JavaScript, third-party frameworks, or image collections, and statically links its own small core.
