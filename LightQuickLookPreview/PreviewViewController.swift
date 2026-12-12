import AppKit
import QuickLookUI
import LightQuickLookCore

@MainActor
@objc(PreviewViewController)
final class PreviewViewController: NSViewController, @preconcurrency QLPreviewingController {
    private enum LoadStage: Sendable {
        case prefix(PreviewFilePrefix)
        case complete(PreviewDocument)
    }

    // Let Quick Look present the prefix before a second AppKit layout. This
    // is a minimum separation, not a timer blocking the first frame.
    static let firstScreenGrace: Duration = .milliseconds(70)
    private let codeView = CodePreviewView()
    private var previewTask: Task<Void, Never>?

    override func loadView() {
        view = codeView
        preferredContentSize = NSSize(width: 900, height: 650)
    }

    func preparePreviewOfFile(at url: URL, completionHandler handler: @escaping (Error?) -> Void) {
        previewTask?.cancel()
        codeView.reset()
        previewTask = Task { [weak self] in
            var completionSent = false
            var prefixShownAt: ContinuousClock.Instant?
            var prefixHighlight: Task<Void, Never>?
            func complete(_ error: Error?) {
                guard !completionSent else { return }
                completionSent = true
                handler(error)
                PreviewPerformance.event("CompletionHandlerCalled")
            }
            let (stages, continuation) = AsyncThrowingStream<LoadStage, Error>.makeStream()
            let reader = Task.detached(priority: .userInitiated) {
                let loading = PreviewPerformance.signposter.beginInterval("LoadAndDecode")
                defer { PreviewPerformance.signposter.endInterval("LoadAndDecode", loading) }
                do {
                    let document = try PreviewFileLoader.load(url: url) { prefix in
                        continuation.yield(.prefix(prefix))
                    }
                    continuation.yield(.complete(document))
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            defer { reader.cancel(); prefixHighlight?.cancel() }
            do {
                for try await stage in stages {
                    try Task.checkCancellation()
                    switch stage {
                    case .prefix(let prefix):
                        guard let view = self?.codeView else { throw CancellationError() }
                        view.displayPlainText(prefix.text, requiresSoftWrap: prefix.requiresSoftWrap)
                        view.setSearchSource(prefix.text, complete: false)
                        prefixShownAt = .now
                        PreviewPerformance.event("FirstPlainTextInstalled")
                        complete(nil)
                        prefixHighlight = Task { [weak view] in
                            guard let highlights = try? await Self.makeHighlightSession(prefix.text, prefix.language),
                                  !Task.isCancelled else { return }
                            view?.startViewportHighlighting(highlights.0, initial: highlights.1)
                        }
                    case .complete(let document):
                        var displayText = document.text
                        var notice: HighlightedRangeBatch?
                        if document.isTruncated {
                            let size = ByteCountFormatter.string(fromByteCount: Int64(document.fileSize), countStyle: .file)
                            let message = "\n\nPreview truncated for performance. File size: \(size).\n"
                            let range = NSRange(location: displayText.utf16.count, length: message.utf16.count)
                            displayText.append(message)
                            notice = HighlightedRangeBatch(range: range, spans: [TokenSpan(range.location, range.length, .comment)])
                        }
                        let indexWorker = Task.detached(priority: .userInitiated) { [displayText] in
                            document.requiresSoftWrap ? nil : try LogicalLineIndex.forIndexedPreview(text: displayText)
                        }
                        let index = try await withTaskCancellationHandler {
                            try await indexWorker.value
                        } onCancel: { indexWorker.cancel() }
                        if let prefixShownAt {
                            try await Task.sleep(until: prefixShownAt.advanced(by: Self.firstScreenGrace), clock: .continuous)
                        }
                        try Task.checkCancellation()
                        prefixHighlight?.cancel()
                        guard let view = self?.codeView else { throw CancellationError() }
                        view.finishLoadingText(displayText, source: document.text,
                                               wraps: document.requiresSoftWrap, index: index, notice: notice,
                                               preservingPrefix: prefixShownAt != nil)
                        view.setSearchSource(document.text, complete: true)
                        PreviewPerformance.event("FullPreviewAvailable")
                        complete(nil)
                        let highlights = try await Self.makeHighlightSession(document.text, document.language)
                        try Task.checkCancellation()
                        view.startViewportHighlighting(highlights.0, initial: index == nil ? highlights.1 : nil,
                                                       notice: notice)
                    }
                }
                // Cancellation may terminate the stream without throwing.
                if !completionSent { complete(CancellationError()) }
            } catch is CancellationError {
                complete(CancellationError())
            } catch TextDecodeError.binary {
                guard !Task.isCancelled else { complete(CancellationError()); return }
                self?.codeView.reset(message: "This file appears to contain binary data and cannot be previewed as source text.")
                complete(nil)
            } catch TextDecodeError.unsupportedEncoding {
                guard !Task.isCancelled else { complete(CancellationError()); return }
                self?.codeView.reset(message: "This file uses an unsupported or malformed text encoding.")
                complete(nil)
            } catch {
                guard !Task.isCancelled else { complete(CancellationError()); return }
                self?.codeView.reset(message: "The file could not be read.")
                complete(error)
            }
        }
    }

    private static func makeHighlightSession(_ text: String, _ language: SourceLanguage) async throws
        -> (ViewportHighlightSession, HighlightedRangeBatch?) {
        let worker = Task.detached(priority: .userInitiated) {
            let initial = try HighlightPipeline.initialBatch(text: text, language: language, cancellation: .currentTask)
            return (ViewportHighlightSession(text: text, language: language, initial: initial), initial?.batch)
        }
        return try await withTaskCancellationHandler { try await worker.value } onCancel: { worker.cancel() }
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        codeView.setHostedPreviewVisible(true)
        codeView.resumeViewportFeatures()
    }

    override func viewWillDisappear() {
        super.viewWillDisappear()
        codeView.setHostedPreviewVisible(false)
        codeView.endSearch()
        codeView.suspendViewportFeatures()
        previewTask?.cancel()
    }

    deinit { previewTask?.cancel() }
}
