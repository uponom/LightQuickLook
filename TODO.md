# Future improvements

- Measure time from a cold Finder Space press to the first readable frame and to responsive scrolling. The [existing numbers](Docs/PERFORMANCE.md#progressive-startup-and-indexed-scrolling-150) measure the in-process AppKit window, not Finder startup.
- Reduce the delay and peak memory when a first-screen prefix expands into one very long wrapped paragraph. Preserve source text, wrapping, selection/copy, line numbers and suspicious-content protection.
- Evaluate indexed scrolling for more non-wrapping files beyond the current short-ASCII eligibility rules, with tests for Unicode layout and correct source positions.
- Profile idle CPU used to track Finder shortcut focus; retain real Finder coverage if that path changes.
- Add search-specific latency measurements for cold jumps into very long wrapped lines. Search already uses the indexed scrolling path where eligible.

Progressive first paint and indexed scrolling for eligible short ASCII lines shipped in [1.5.0](Docs/releases/v1.5.0.md).
