# Performance

## Historical core benchmark

- machine: Apple Silicon (`arm64`)
- macOS: 26.6.1 (25G76)
- compiler: Apple Swift 6.3.3
- Xcode: 26.6 (17F113)
- SDK: macOS 26.5
- build: SwiftPM Release (`-O`)
- input: synthetic JSON containing ASCII, Cyrillic, umlauts, and emoji
- command: `swift run -c release LightQuickLookBenchmark`

These are lexer/attributed-string measurements, not complete Finder Space-bar latency. Real Quick Look YAML and JSON previews were also opened successfully from the final Release bundle.

| Input bytes | Decode | Highlight/chunk | Attributed construction |
|---:|---:|---:|---:|
| 100 KiB | 0.160 ms | 0.932 ms | 54.415 ms (cold AppKit start) |
| 256 KiB | 0.230 ms | 2.436 ms | 11.107 ms |
| 1 MiB | 0.627 ms | 15.829 ms | 27.338 ms |
| 8 MiB | 3.046 ms | 83.416 ms | 216.747 ms |

Peak RSS for the benchmark process at the 8 MiB case was 135.1 MiB. The benchmark intentionally retains all highlighted chunks to measure complete attribution; the extension processes and appends one chunk at a time, so its token-span lifetime is shorter.

The measured 256 KiB and 1 MiB lexer times are comfortably below the initial 100 ms goals, and the 8 MiB decode + lexical + attribution work totals about 303 ms. AppKit cold-start cost and Finder/Quick Look overhead are separate.

At the time of this benchmark, interactive font scaling used `NSScrollView` magnification. The current preview updates the font in TextKit 2 storage without re-running the lexer.

The preview text view is explicitly constructed with TextKit 2 (`NSTextLayoutManager`) on macOS 26 and later. Automated coverage verifies that loading attributed content does not fall back to TextKit 1.

## AppKit preview and scroll benchmark

`bash Scripts/benchmark-preview.sh SOURCE_TREE BUILD_DIRECTORY FILE [FILE ...]` compiles the actual preview controller and view from the given source tree with Swift `-O` and runs them in a standalone AppKit window. To use an existing build, set `BENCHMARK_RUN_ONLY=1`. Set `BENCHMARK_LINE_NUMBERS=1` to exercise the gutter on builds that support it. Nothing from the benchmark ships in the app.

Use the same Mac, OS, fixture and window size for both trees. The driver reports preparation callback, first display pass, first text length and time until the whole scroll range is available. Indexed preview intentionally never puts the whole document in text storage during normal scrolling. `readiness_tick_max_ms` is the longest observed main-actor check or forced layout while waiting for the expanded preview. After a jump to the middle, the driver feeds 120 scroll steps with a 60 Hz cadence; the frame interval includes main-actor delays. This is a stress test, not a measurement of physical display frames, Finder startup, or mouse-to-photon latency. Verify the actual Finder scrollbar separately on the built extension.

Useful fixtures are a roughly 6 MB JSON array with 95,000 short object lines and a roughly 1.65 MB minified JSON array on a single physical line. Each revision must load the same text and support vertical scrolling to make a comparison meaningful.

### November 2026 comparison

Apple Silicon, macOS 27.2.1, Swift 6.4.2. Multiline fixture: 5,985,066 bytes; line numbers off. Runtimes below are medians of three processes per version, and the frame tail is the median of each run's 95th percentile. “Before” means the local 1.4.3 source tree at the start of this change, not a public GitHub release.

| Revision | Preparation callback | Full text available | Scroll interval p95 | Peak process RSS |
| --- | ---: | ---: | ---: | ---: |
| TextKit 2 migration (`16193a8`) | 282 ms | 7.10 s | 19.26 ms | 1,518 MiB |
| Before this change | 1.40 s | 1.40 s | 694.53 ms | 533 MiB |
| 1.4.4 (final installed code) | 1.30 s | 1.30 s | 19.21 ms | 535 MiB |

The short-line test had occasional much longer stalls despite the p95 improvement: maximum intervals in the final 1.4.4 runs were approximately 2.02–2.06 s. The old migration revision stalled for roughly 4.9–5.2 s in the same test. Peak RSS reflects the standalone benchmark process and not the installed Quick Look extension's process.

The 1,645,007-byte single-line fixture had a 223 ms median p95 in three runs before the final theme adjustment versus 474 ms in one pre-change run. One validation run with the final 1.4.4 code measured 174 ms. The historical revision returned its first 262,144 UTF-16 units at about 19 s, already beyond the harness's full-text cut-off; there is no comparable vertical-scroll result. With line numbers on, separate pre-theme 1.4.4 runs measured 79.54 ms for the multi-line fixture and 390.53 ms for the single-line fixture. In 1.4.4 the single-line file had no visible gutter labels away from its start, so the delta is consistent with extra live viewport/layout work, not label drawing alone. Version 1.4.5 shows a label for the visible continuation; the figures above predate that fix.

The final installed app uses 648 KiB of allocated storage (`du -sk`), versus 620 KiB for the previously installed 1.4.2 bundle. No runtime dependencies were added. The installed extension was also exercised in Finder with repeated long thumb jumps, line numbers, live theme changes, and font scaling.

### Progressive startup and indexed scrolling (1.5.0)

On Apple Silicon with macOS 27.2.1 and the same 5,985,066-byte multiline JSON, the median first AppKit display fell from 1.15 s in 1.4.5 to 23 ms in 1.5.0; the full scrollbar range was ready at 99 ms. The median per-run maximum interval in the 120-step scroll stress test fell from 1.87 s to 20 ms. Peak process RSS fell from about 538 MiB to 112 MiB. Line numbers were off.

On the 1,645,007-byte minified JSON, the native wrapping fallback showed the initial text in about 19 ms instead of 360 ms. Full layout still introduced an approximately 260 ms main-actor delay after early presentation. This fixture did not qualify for indexed layout; its post-load scrolling did not improve appreciably and peak RSS was higher than in the baseline. The startup improvement is not a solution to long-paragraph layout.

### Next optimization targets

- Measure Finder cold-start and first interactive scroll separately from the in-process AppKit benchmark.
- Profile the remaining native layout stalls after a prefix expands into a single very large wrapped paragraph. Measure label layout and text layout separately with line numbers enabled. Do not disable suspicious-content protection or change the copied text just to improve the benchmark.
- Profile idle CPU independently from scrolling. The Finder hotkey scope currently checks host-window state periodically; reduce that work only with a regression test for the actual Finder key paths.

## Bundle size

The final ad-hoc-signed `arm64` Release product is approximately 484 KiB; its embedded preview extension is approximately 376 KiB, and the compressed DMG is approximately 140 KiB. The project embeds no fonts, grammar databases, JavaScript, third-party frameworks, or image collections, and statically links its own small core.
