import AppKit
import QuickLookUI
import LightQuickLookCore

@MainActor
@objc(PreviewViewController)
final class PreviewViewController: NSViewController, @preconcurrency QLPreviewingController {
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
            let preparation = PreviewPerformance.signposter.beginInterval("PreparePreview")
            defer { PreviewPerformance.signposter.endInterval("PreparePreview", preparation) }
            do {
                let loading = PreviewPerformance.signposter.beginInterval("LoadAndDecode")
                let document: PreviewDocument
                let initialHighlight: HighlightedBatchProgress?
                let viewportSession: ViewportHighlightSession
                do {
                    let worker = Task.detached(priority: .userInitiated) {
                        try Task.checkCancellation()
                        let loadedDocument = try PreviewFileLoader.load(url: url)
                        let firstBatch = try HighlightPipeline.initialBatch(
                            text: loadedDocument.text,
                            language: loadedDocument.language,
                            cancellation: .currentTask
                        )
                        let session = ViewportHighlightSession(
                            text: loadedDocument.text, language: loadedDocument.language, initial: firstBatch
                        )
                        return (loadedDocument, firstBatch, session)
                    }
                    (document, initialHighlight, viewportSession) = try await withTaskCancellationHandler {
                        try await worker.value
                    } onCancel: { worker.cancel() }
                } catch {
                    PreviewPerformance.signposter.endInterval("LoadAndDecode", loading)
                    throw error
                }
                PreviewPerformance.signposter.endInterval("LoadAndDecode", loading)
                try Task.checkCancellation()
                guard let self else { handler(CancellationError()); return }

                let sourceUTF16Length = (document.text as NSString).length
                var displayText = document.text
                var truncationBatch: HighlightedRangeBatch?
                if document.isTruncated {
                    let size = ByteCountFormatter.string(fromByteCount: Int64(document.fileSize), countStyle: .file)
                    let notice = "\n\nPreview truncated for performance. File size: \(size).\n"
                    let noticeRange = NSRange(location: sourceUTF16Length, length: (notice as NSString).length)
                    displayText.append(notice)
                    truncationBatch = HighlightedRangeBatch(
                        range: noticeRange,
                        spans: [TokenSpan(noticeRange.location, noticeRange.length, .comment)]
                    )
                }

                let installingText = PreviewPerformance.signposter.beginInterval("InstallPlainText")
                self.codeView.displayPlainText(
                    displayText,
                    requiresSoftWrap: document.requiresSoftWrap,
                    numberedSource: document.text
                )
                self.codeView.startViewportHighlighting(viewportSession, initial: initialHighlight?.batch, notice: truncationBatch)
                if initialHighlight != nil { PreviewPerformance.event("InitialHighlightInstalled") }
                PreviewPerformance.signposter.endInterval("InstallPlainText", installingText)
                PreviewPerformance.event("PlainTextInstalled")

                // Present the preview only after the small first highlight batch is
                // installed. Subsequent batches follow the viewport.
                handler(nil)
                PreviewPerformance.event("CompletionHandlerCalled")

            } catch is CancellationError {
                handler(CancellationError())
            } catch TextDecodeError.binary {
                guard !Task.isCancelled else { handler(CancellationError()); return }
                self?.codeView.reset(message: "This file appears to contain binary data and cannot be previewed as source text.")
                handler(nil)
            } catch TextDecodeError.unsupportedEncoding {
                guard !Task.isCancelled else { handler(CancellationError()); return }
                self?.codeView.reset(message: "This file uses an unsupported or malformed text encoding.")
                handler(nil)
            } catch {
                guard !Task.isCancelled else { handler(CancellationError()); return }
                self?.codeView.reset(message: "The file could not be read.")
                handler(error)
            }
        }
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        codeView.setHostedPreviewVisible(true)
        codeView.resumeViewportFeatures()
    }

    override func viewWillDisappear() {
        super.viewWillDisappear()
        codeView.setHostedPreviewVisible(false)
        codeView.suspendViewportFeatures()
        previewTask?.cancel()
    }

    deinit { previewTask?.cancel() }
}
