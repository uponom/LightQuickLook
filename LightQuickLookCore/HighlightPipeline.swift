import Foundation

public struct HighlightedChunk: Sendable {
    public let text: String
    public let spans: [TokenSpan]

    public init(text: String, spans: [TokenSpan]) {
        self.text = text
        self.spans = spans
    }
}

public struct HighlightedRangeBatch: Sendable {
    public let range: NSRange
    public let spans: [TokenSpan]

    public init(range: NSRange, spans: [TokenSpan]) {
        self.range = range
        self.spans = spans
    }
}

public struct HighlightedBatchProgress: Sendable {
    public let batch: HighlightedRangeBatch
    public let stateAfter: LexerState

    public init(batch: HighlightedRangeBatch, stateAfter: LexerState) {
        self.batch = batch
        self.stateAfter = stateAfter
    }
}

public enum HighlightPipeline {
    public static func process(text: String, language: SourceLanguage, targetUTF16Length: Int = 256 * 1_024) -> [HighlightedChunk] {
        let highlighter = HighlighterFactory.make(for: language)
        var chunks: [HighlightedChunk] = []
        var state = LexerState.normal
        TextChunker.forEachRange(
            in: text,
            initialTargetUTF16Length: targetUTF16Length,
            subsequentTargetUTF16Length: targetUTF16Length
        ) { source, range in
            let chunk = source.substring(with: range)
            let result = highlighter.highlight(chunk, state: state)
            chunks.append(HighlightedChunk(text: chunk, spans: result.spans))
            state = result.state
        }
        return chunks
    }

    public static func initialBatch(
        text: String,
        language: SourceLanguage,
        targetUTF16Length: Int = PreviewPolicy.initialHighlightUTF16Length,
        cancellation: HighlightCancellation = .never
    ) throws -> HighlightedBatchProgress? {
        guard let range = TextChunker.firstRange(in: text, targetUTF16Length: targetUTF16Length) else {
            return nil
        }
        if cancellation.isCancelled { throw CancellationError() }

        let highlighter = HighlighterFactory.make(for: language)
        let result = highlighter.highlight(
            (text as NSString).substring(with: range),
            state: .normal,
            cancellation: cancellation
        )
        if cancellation.isCancelled { throw CancellationError() }
        let globalSpans = result.spans.map {
            TokenSpan(range.location + $0.range.location, $0.range.length, $0.kind)
        }
        return HighlightedBatchProgress(
            batch: HighlightedRangeBatch(range: range, spans: globalSpans),
            stateAfter: result.state
        )
    }

    public static func enumerateBatches(
        text: String,
        language: SourceLanguage,
        initialTargetUTF16Length: Int = PreviewPolicy.initialHighlightUTF16Length,
        subsequentTargetUTF16Length: Int = PreviewPolicy.highlightChunkUTF16Length,
        cancellation: HighlightCancellation = .never,
        body: (HighlightedRangeBatch) throws -> Void
    ) throws {
        let highlighter = HighlighterFactory.make(for: language)
        var state = LexerState.normal
        try TextChunker.forEachRange(
            in: text,
            initialTargetUTF16Length: initialTargetUTF16Length,
            subsequentTargetUTF16Length: subsequentTargetUTF16Length
        ) { source, range in
            if cancellation.isCancelled { throw CancellationError() }
            let chunk = source.substring(with: range)
            let result = highlighter.highlight(chunk, state: state, cancellation: cancellation)
            if cancellation.isCancelled { throw CancellationError() }
            state = result.state
            let globalSpans = result.spans.map {
                TokenSpan(range.location + $0.range.location, $0.range.length, $0.kind)
            }
            try body(HighlightedRangeBatch(range: range, spans: globalSpans))
        }
    }

    public static func enumerateBatchesAsync(
        text: String,
        language: SourceLanguage,
        startingAtUTF16Location: Int = 0,
        initialState: LexerState = .normal,
        initialTargetUTF16Length: Int = PreviewPolicy.initialHighlightUTF16Length,
        subsequentTargetUTF16Length: Int = PreviewPolicy.highlightChunkUTF16Length,
        cancellation: HighlightCancellation = .never,
        body: @escaping @Sendable (HighlightedRangeBatch) async throws -> Void
    ) async throws {
        let highlighter = HighlighterFactory.make(for: language)
        let source = text as NSString
        let ranges = TextChunker.ranges(
            in: text,
            startingAtUTF16Location: startingAtUTF16Location,
            initialTargetUTF16Length: initialTargetUTF16Length,
            subsequentTargetUTF16Length: subsequentTargetUTF16Length
        )
        var state = initialState
        for range in ranges {
            if cancellation.isCancelled { throw CancellationError() }
            let chunk = source.substring(with: range)
            let result = highlighter.highlight(chunk, state: state, cancellation: cancellation)
            if cancellation.isCancelled { throw CancellationError() }
            state = result.state
            let globalSpans = result.spans.map {
                TokenSpan(range.location + $0.range.location, $0.range.length, $0.kind)
            }
            try await body(HighlightedRangeBatch(range: range, spans: globalSpans))
        }
    }
}

/// Per-document lexer checkpoints. Token spans are returned only for the
/// requested window; scanning to a new location retains lexer state, not tokens.
public actor ViewportHighlightSession {
    private let source: NSString
    private let language: SourceLanguage
    public nonisolated var canStyleHeadings: Bool {
        language == .markdown || language == .toml || language == .ini
    }
    private nonisolated let ranges: [NSRange]
    private var checkpoints: [LexerState] = [.normal]

    public init(text: String, language: SourceLanguage, initial: HighlightedBatchProgress? = nil,
                chunkLength: Int = PreviewPolicy.initialHighlightUTF16Length) {
        source = text as NSString
        self.language = language
        ranges = text.isEmpty ? [] : TextChunker.ranges(
            in: text, initialTargetUTF16Length: chunkLength, subsequentTargetUTF16Length: chunkLength
        )
        if let initial, initial.batch.range == ranges.first {
            checkpoints.append(initial.stateAfter)
        }
    }

    public nonisolated func window(around visible: NSRange) -> Range<Int>? {
        guard !ranges.isEmpty, visible.length > 0, visible.location >= 0,
              visible.location < NSMaxRange(ranges[ranges.count - 1]) else { return nil }
        func firstEnding(after offset: Int) -> Int {
            var low = 0
            var high = ranges.count
            while low < high {
                let middle = low + (high - low) / 2
                if NSMaxRange(ranges[middle]) <= offset { low = middle + 1 } else { high = middle }
            }
            return low
        }
        let first = firstEnding(after: visible.location)
        let length = min(visible.length, NSMaxRange(ranges[ranges.count - 1]) - visible.location)
        let last = firstEnding(after: visible.location + length - 1)
        let start = max(0, first - 1)
        return start..<min(ranges.count, last + 2, start + 8)
    }

    public func highlight(_ window: Range<Int>, maximumSpans: Int = PreviewPolicy.maximumHighlightSpans) throws -> HighlightedRangeBatch {
        guard !window.isEmpty, window.lowerBound >= 0, window.upperBound <= ranges.count else {
            return HighlightedRangeBatch(range: NSRange(location: 0, length: 0), spans: [])
        }
        let first = min(checkpoints.count - 1, window.lowerBound)
        var state = checkpoints[first]
        let lexer = HighlighterFactory.make(for: language)
        var spans: [TokenSpan] = []
        for index in first..<window.upperBound {
            try Task.checkCancellation()
            let range = ranges[index]
            let result = lexer.highlight(source.substring(with: range), state: state, cancellation: .currentTask)
            try Task.checkCancellation()
            state = result.state
            if index + 1 == checkpoints.count { checkpoints.append(state) }
            if index >= window.lowerBound {
                let budget = max(0, maximumSpans - spans.count)
                spans.append(contentsOf: result.spans.prefix(budget).map {
                    TokenSpan(range.location + $0.range.location, $0.range.length, $0.kind)
                })
            }
        }
        let start = ranges[window.lowerBound].location
        return HighlightedRangeBatch(
            range: NSRange(location: start, length: NSMaxRange(ranges[window.upperBound - 1]) - start), spans: spans
        )
    }
}

/// One bit per UTF-16 offset, with rank checkpoints every 512 code units.
/// Looking up a visible line never scans its text, even for minified documents.
public enum PreviewTextSearch {
    public static let maximumQueryLength = 1_024

    public struct Neighbors: Equatable, Sendable {
        public let previous: NSRange?
        public let next: NSRange?
    }

    /// Search source text, not the current TextKit window or the truncation notice.
    /// Foundation returns UTF-16 offsets, including when case matching changes length.
    public static func first(in source: String, query: String, startingAt offset: Int) throws -> NSRange? {
        let text = source as NSString
        let start = min(max(0, offset), text.length)
        if let match = try find(in: text, query: query, lower: start, upper: text.length) {
            return match
        }
        return start > 0 ? try find(in: text, query: query, lower: 0, upper: text.length) : nil
    }

    public static func neighbors(in source: String, query: String, around match: NSRange) throws -> Neighbors {
        let text = source as NSString
        return Neighbors(
            previous: try find(in: text, query: query, lower: 0, upper: match.location, backwards: true),
            next: try find(in: text, query: query, lower: NSMaxRange(match), upper: text.length)
        )
    }

    private static func find(in text: NSString, query: String, lower: Int, upper: Int,
                             backwards: Bool = false) throws -> NSRange? {
        try Task.checkCancellation()
        guard !query.isEmpty, query.utf16.count <= maximumQueryLength,
              lower >= 0, upper <= text.length, lower < upper else { return nil }
        var options: NSString.CompareOptions = [.caseInsensitive, .literal]
        if backwards { options.insert(.backwards) }
        let range = text.range(of: query, options: options, range: NSRange(location: lower, length: upper - lower))
        try Task.checkCancellation()
        return range.location == NSNotFound ? nil : range
    }
}

public struct LogicalLineIndex: Sendable {
    private static let wordStride = 8
    private let length: Int
    private let lineStarts: [UInt64]
    private let checkpointCounts: [Int]
    public let count: Int

    public init(text: String) throws {
        length = text.utf16.count
        var starts = [UInt64](repeating: 0, count: length / 64 + 1)
        var count = 1
        func markStart(_ offset: Int) {
            starts[offset / 64] |= UInt64(1) << (offset % 64)
            count += 1
        }
        var offset = 0
        var previous: UInt16 = 0
        for unit in text.utf16 {
            if offset.isMultiple(of: 8_192) { try Task.checkCancellation() }
            // A CR followed by LF counts once, at the end of the pair.
            if previous == 13 && unit != 10 {
                markStart(offset)
            }
            if unit == 10 || unit == 0x2029 {
                markStart(offset + 1)
            }
            previous = unit
            offset += 1
        }
        if previous == 13 { markStart(offset) }
        var checkpoints: [Int] = []
        var previousStarts = 0
        for (index, word) in starts.enumerated() {
            if index.isMultiple(of: Self.wordStride) { checkpoints.append(previousStarts) }
            previousStarts += word.nonzeroBitCount
        }
        lineStarts = starts
        checkpointCounts = checkpoints
        self.count = count
    }

    public func lineNumber(at offset: Int) -> Int {
        let end = min(max(offset, 0), length)
        let wordIndex = end / 64
        let checkpoint = wordIndex / Self.wordStride
        var preceding = checkpointCounts[checkpoint]
        for index in (checkpoint * Self.wordStride)..<wordIndex {
            preceding += lineStarts[index].nonzeroBitCount
        }
        let mask = UInt64.max >> (63 - end % 64)
        return 1 + preceding + (lineStarts[wordIndex] & mask).nonzeroBitCount
    }

    public func offset(ofLine number: Int) -> Int {
        guard number > 1 else { return 0 }
        guard number <= count else { return length }
        var low = 0
        var high = length
        while low < high {
            let middle = (low + high) / 2
            if lineNumber(at: middle) < number { low = middle + 1 } else { high = middle }
        }
        return low
    }

    // Use fixed-height indexed layout only for source that fits its geometry:
    // printable ASCII with ordinary line breaks and bounded individual rows.
    public static func forIndexedPreview(text: String) throws -> LogicalLineIndex? {
        guard text.utf8.count >= PreviewPolicy.indexedPreviewMinimumUTF16Length else { return nil }
        var length = 0
        var lines = 1
        var previousCR = false
        for (offset, byte) in text.utf8.enumerated() {
            if offset.isMultiple(of: 8_192) { try Task.checkCancellation() }
            if previousCR, byte != 10 { return nil }
            previousCR = byte == 13
            switch byte {
            case 10: length = 0; lines += 1
            case 13: break
            case 9, 32...126:
                length += byte == 9 ? 8 : 1
                if length > 512 { return nil }
            default: return nil
            }
        }
        guard !previousCR, lines >= 512 else { return nil }
        return try LogicalLineIndex(text: text)
    }
}

public enum TextChunker {
    public static func split(text: String, targetUTF16Length: Int = 256 * 1_024) -> [String] {
        var chunks: [String] = []
        forEachRange(
            in: text,
            initialTargetUTF16Length: targetUTF16Length,
            subsequentTargetUTF16Length: targetUTF16Length
        ) { source, range in
            chunks.append(source.substring(with: range))
        }
        return chunks
    }

    public static func firstRange(in text: String, targetUTF16Length: Int) -> NSRange? {
        let source = text as NSString
        guard source.length > 0 else { return nil }
        return nextRange(in: source, location: 0, targetUTF16Length: targetUTF16Length)
    }

    public static func ranges(
        in text: String,
        startingAtUTF16Location: Int = 0,
        initialTargetUTF16Length: Int,
        subsequentTargetUTF16Length: Int
    ) -> [NSRange] {
        var result: [NSRange] = []
        forEachRange(
            in: text,
            startingAtUTF16Location: startingAtUTF16Location,
            initialTargetUTF16Length: initialTargetUTF16Length,
            subsequentTargetUTF16Length: subsequentTargetUTF16Length
        ) { _, range in
            result.append(range)
        }
        return result
    }

    public static func forEachRange(
        in text: String,
        startingAtUTF16Location: Int = 0,
        initialTargetUTF16Length: Int,
        subsequentTargetUTF16Length: Int,
        body: (NSString, NSRange) throws -> Void
    ) rethrows {
        let nsText = text as NSString
        let startingLocation = min(max(0, startingAtUTF16Location), nsText.length)
        guard nsText.length > 0 else {
            if startingLocation == 0 {
                try body(nsText, NSRange(location: 0, length: 0))
            }
            return
        }
        guard startingLocation < nsText.length else { return }

        var location = startingLocation
        var isFirstRange = true
        while location < nsText.length {
            let requestedLength = isFirstRange ? initialTargetUTF16Length : subsequentTargetUTF16Length
            let range = nextRange(
                in: nsText,
                location: location,
                targetUTF16Length: requestedLength
            )
            try body(nsText, range)
            location = NSMaxRange(range)
            isFirstRange = false
        }
    }

    private static func nextRange(
        in source: NSString,
        location: Int,
        targetUTF16Length: Int
    ) -> NSRange {
        let safeTargetLength = max(1, targetUTF16Length)
        var length = min(safeTargetLength, source.length - location)
        if location + length < source.length {
            let searchStart = max(location, location + length - 8_192)
            let search = source.range(
                of: "\n",
                options: .backwards,
                range: NSRange(
                    location: searchStart,
                    length: location + length - searchStart
                )
            )
            if search.location != NSNotFound {
                length = search.location + search.length - location
            }
            if length > 0 {
                let last = source.character(at: location + length - 1)
                if last >= 0xD800 && last <= 0xDBFF {
                    length = length == 1 ? min(2, source.length - location) : length - 1
                }
            }
        }
        if length <= 0 { length = min(1, source.length - location) }
        return NSRange(location: location, length: length)
    }
}
