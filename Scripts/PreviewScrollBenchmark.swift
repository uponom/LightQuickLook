import AppKit
import Darwin

@main
@MainActor
struct PreviewScrollBenchmark {
    private static func ms(since start: ContinuousClock.Instant) -> Double {
        let (seconds, attoseconds) = start.duration(to: .now).components
        return Double(seconds) * 1_000 + Double(attoseconds) / 1e15
    }

    private static func percentile(_ samples: [Double], _ fraction: Double) -> Double {
        let sorted = samples.sorted()
        return sorted[max(0, Int(ceil(Double(sorted.count) * fraction)) - 1)]
    }

    private static func scrollView(in view: NSView) -> NSScrollView? {
        (view as? NSScrollView) ?? view.subviews.lazy.compactMap { scrollView(in: $0) }.first
    }

    private static func lineNumbersButton(in view: NSView) -> NSButton? {
        if let button = view as? NSButton, button.identifier?.rawValue == "lineNumbers" { return button }
        return view.subviews.lazy.compactMap { lineNumbersButton(in: $0) }.first
    }

    private static func textView(in view: NSView) -> NSTextView? {
        (view as? NSTextView) ?? view.subviews.lazy.compactMap { textView(in: $0) }.first
    }

    static func main() async throws {
        let input = URL(fileURLWithPath: CommandLine.arguments[1])
        let expectedLength = try String(contentsOf: input, encoding: .utf8).utf16.count
        _ = NSApplication.shared
        let preview = PreviewViewController()
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 600),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        let view = preview.view
        view.appearance = NSAppearance(named: .aqua)
        window.contentView = view
        window.orderFront(nil)
        defer { window.orderOut(nil); window.contentView = nil }
        guard let scroll = scrollView(in: view), let text = textView(in: scroll) else {
            fatalError("Expected a native text view")
        }
        let start = ContinuousClock.now
        try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, any Error>) in
            preview.preparePreviewOfFile(at: input) { error in
                if let error { done.resume(throwing: error) } else { done.resume() }
            }
        }
        let ready = ms(since: start)
        window.layoutIfNeeded()
        window.displayIfNeeded()
        let firstDisplay = ms(since: start)
        let firstLength = text.textStorage?.length ?? 0
        func isAvailable() -> Bool { scroll.documentView !== text || text.textStorage?.length == expectedLength }
        var maxReadinessTick = 0.0
        while !isAvailable(), ms(since: start) < 15_000 {
            let tick = ContinuousClock.now
            try await Task.sleep(for: .milliseconds(5))
            maxReadinessTick = max(maxReadinessTick, ms(since: tick))
        }
        guard isAvailable() else {
            print("file=\(input.lastPathComponent) ready_ms=\(ready) no_comparison=full_text_unavailable actual_utf16=\(text.textStorage?.length ?? 0) expected_utf16=\(expectedLength)")
            return
        }
        let expandedLayout = ContinuousClock.now
        window.layoutIfNeeded()
        window.displayIfNeeded()
        maxReadinessTick = max(maxReadinessTick, ms(since: expandedLayout))
        let fullText = ms(since: start)
        let lineNumbers = ProcessInfo.processInfo.environment["BENCHMARK_LINE_NUMBERS"] == "1"
        if lineNumbers {
            guard let button = lineNumbersButton(in: view) else {
                print("file=\(input.lastPathComponent) no_comparison=line_numbers_unsupported")
                return
            }
            button.performClick(nil)
            window.layoutIfNeeded()
        }
        try await Task.sleep(for: .milliseconds(250))

        let clip = scroll.contentView
        let documentHeight = scroll.documentView?.frame.height ?? 0
        guard documentHeight > clip.bounds.height * 2 else {
            print("file=\(input.lastPathComponent) ready_ms=\(ready) display_pass_ms=\(firstDisplay) first_utf16=\(firstLength) no_comparison=vertical_scroll_unavailable")
            return
        }
        func jump(_ target: CGFloat) {
            clip.scroll(to: NSPoint(x: clip.bounds.minX, y: target))
            scroll.reflectScrolledClipView(clip)
        }
        // Measure a long jump at rest, then feed a 60 Hz sequence of page-sized
        // steps. Overshoot is wall time on the main actor, including queued UI work.
        jump(max(0, documentHeight - clip.bounds.height) / 2)
        try await Task.sleep(for: .milliseconds(300))
        var frames: [Double] = []
        var sync: [Double] = []
        var displacements: [Double] = []
        for index in 0..<120 {
            let frame = ContinuousClock.now
            let beforeY = clip.bounds.minY
            jump(beforeY + (index < 60 ? 1 : -1) * clip.bounds.height * 0.75)
            window.layoutIfNeeded()
            window.displayIfNeeded()
            displacements.append(abs(clip.bounds.minY - beforeY))
            let synchronous = ms(since: frame)
            sync.append(synchronous)
            if synchronous < 16.667 {
                try await Task.sleep(until: frame.advanced(by: .microseconds(16_667)), tolerance: .zero)
            } else {
                await Task.yield()
            }
            frames.append(ms(since: frame))
        }
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        func f(_ value: Double) -> String { String(format: "%.2f", value) }
        print("file=\(input.lastPathComponent) lines=\(lineNumbers) indexed=\(scroll.documentView !== text) first_utf16=\(firstLength) ready_ms=\(f(ready)) display_pass_ms=\(f(firstDisplay)) full_text_ms=\(f(fullText)) readiness_tick_max_ms=\(f(maxReadinessTick)) " +
              "scroll_sync_p95_ms=\(f(percentile(sync, 0.95))) frame_p95_ms=\(f(percentile(frames, 0.95))) " +
              "frames_over_25ms=\(frames.filter { $0 > 25 }.count)/\(frames.count) max_frame_ms=\(f(frames.max()!)) " +
              "median_dy_pt=\(f(percentile(displacements, 0.5))) peak_rss_mib=\(f(Double(usage.ru_maxrss) / 1_048_576))")
    }
}
