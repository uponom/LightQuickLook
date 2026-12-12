import AppKit
import LightQuickLookCore
import os

enum PreviewPerformance {
    static let signposter = OSSignposter(
        subsystem: "io.github.uponom.LightQuickLook",
        category: "PreviewPerformance"
    )

    static func event(_ name: StaticString) {
        signposter.emitEvent(name)
    }
}

private final class MainThreadEventBox: @unchecked Sendable {
    var event: NSEvent?

    init(_ event: NSEvent) {
        self.event = event
    }
}

private final class EventMonitorToken: @unchecked Sendable {
    var value: Any?
}

enum PreviewThemePreference: String, CaseIterable, Sendable {
    case automatic
    case light
    case dark
}

@MainActor
private final class TokenSpanIndex {
    struct AppendResult {
        let appendedCount: Int
        let hasRemainingCapacity: Bool
    }

    private struct Batch {
        let range: NSRange
        let spans: [TokenSpan]
        let prefixMaximumEnds: [Int]?
    }

    private var batches: [Batch] = []
    private(set) var count = 0

    func reset() {
        batches.removeAll(keepingCapacity: true)
        count = 0
    }

    func append(_ batch: HighlightedRangeBatch, maximumCount: Int) -> AppendResult {
        let remainingCapacity = max(0, maximumCount - count)
        let appendedCount = min(remainingCapacity, batch.spans.count)
        guard appendedCount > 0 else {
            return AppendResult(
                appendedCount: 0,
                hasRemainingCapacity: count < maximumCount
            )
        }

        let spans = appendedCount == batch.spans.count
            ? batch.spans
            : Array(batch.spans.prefix(appendedCount))
        var maximumEnd = 0
        var hasNestedOrOverlappingEnds = false
        let prefixMaximumEnds = spans.map { span -> Int in
            if span.range.location < maximumEnd { hasNestedOrOverlappingEnds = true }
            maximumEnd = max(maximumEnd, NSMaxRange(span.range))
            return maximumEnd
        }
        batches.append(Batch(
            range: batch.range,
            spans: spans,
            prefixMaximumEnds: hasNestedOrOverlappingEnds ? prefixMaximumEnds : nil
        ))
        count += spans.count
        return AppendResult(
            appendedCount: appendedCount,
            hasRemainingCapacity: count < maximumCount
        )
    }

    func forEachSpan(intersecting query: NSRange, _ body: (TokenSpan) -> Void) {
        guard query.length > 0 else { return }
        let queryEnd = NSMaxRange(query)
        for batch in batches where NSIntersectionRange(batch.range, query).length > 0 {
            var lower = 0
            var upper = batch.spans.count
            while lower < upper {
                let middle = lower + (upper - lower) / 2
                let maximumEnd = batch.prefixMaximumEnds?[middle] ?? NSMaxRange(batch.spans[middle].range)
                if maximumEnd <= query.location {
                    lower = middle + 1
                } else {
                    upper = middle
                }
            }

            var index = lower
            while index < batch.spans.count {
                let span = batch.spans[index]
                if span.range.location >= queryEnd { break }
                if NSIntersectionRange(span.range, query).length > 0 { body(span) }
                index += 1
            }
        }
    }
}

@MainActor
private final class FontZoomScrollView: NSScrollView {
    var controlScrollHandler: ((NSEvent) -> Void)?

    override func scrollWheel(with event: NSEvent) {
        let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        guard modifiers.contains(.control) else {
            super.scrollWheel(with: event)
            return
        }

        controlScrollHandler?(event)
    }
}

@MainActor
private final class FontZoomTextView: NSTextView {
    var keyEquivalentHandler: ((NSEvent) -> Bool)?
    var needsWholeDocument: (() -> Void)?
    var findAction: ((Int) -> Void)?
    var willSelectSourceText: (() -> Void)?

    override func mouseDown(with event: NSEvent) {
        willSelectSourceText?()
        super.mouseDown(with: event)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if keyEquivalentHandler?(event) == true { return true }
        return super.performKeyEquivalent(with: event)
    }

    override func selectAll(_ sender: Any?) {
        needsWholeDocument?()
        super.selectAll(sender)
    }

    override func performTextFinderAction(_ sender: Any?) {
        findAction?((sender as? NSMenuItem)?.tag ?? NSTextFinder.Action.showFindInterface.rawValue)
    }
}

@MainActor
final class PreviewSearchFocusDecoration: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func layout() {
        super.layout()
        layer?.cornerRadius = bounds.height / 2
    }

    func setFocused(_ focused: Bool, appearance: NSAppearance) {
        if isHidden == focused { isHidden = !focused }
        guard focused else { return }
        let dark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        appearance.performAsCurrentDrawingAppearance {
            let fill = NSColor.controlAccentColor.withAlphaComponent(dark ? 0.34 : 0.24).cgColor
            let outline = NSColor.controlAccentColor.cgColor
            if layer?.backgroundColor != fill { layer?.backgroundColor = fill }
            if layer?.borderColor != outline { layer?.borderColor = outline }
        }
    }
}

@MainActor
class PreviewFindField: NSSearchField {
    private(set) weak var focusDecoration: PreviewSearchFocusDecoration?
    var ownsSearchKeyboard: (() -> Bool)?
    var mirrorsHostedEditorFocus = false

    var showsKeyboardFocusOutline: Bool {
        guard ownsSearchKeyboard?() != false, let window, window.isKeyWindow, window.isVisible,
              !isHiddenOrHasHiddenAncestor, let editor = currentEditor() else { return false }
        return window.firstResponder === editor
    }

    func wrapWithFocusDecoration() -> NSView {
        let container = NSView()
        let indicator = PreviewSearchFocusDecoration()
        indicator.wantsLayer = true
        indicator.layer?.borderWidth = 2.5
        indicator.isHidden = true
        indicator.setAccessibilityElement(false)
        translatesAutoresizingMaskIntoConstraints = false
        indicator.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(self)
        container.addSubview(indicator, positioned: .above, relativeTo: self)
        NSLayoutConstraint.activate([
            leadingAnchor.constraint(equalTo: container.leadingAnchor),
            trailingAnchor.constraint(equalTo: container.trailingAnchor),
            topAnchor.constraint(equalTo: container.topAnchor),
            bottomAnchor.constraint(equalTo: container.bottomAnchor),
            indicator.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 0.5),
            indicator.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -0.5),
            indicator.topAnchor.constraint(equalTo: topAnchor, constant: 0.5),
            indicator.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -0.5)
        ])
        focusDecoration = indicator
        return container
    }

    func updateFocusAppearance() {
        focusDecoration?.setFocused(showsKeyboardFocusOutline || mirrorsHostedEditorFocus,
                                    appearance: effectiveAppearance)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateFocusAppearance()
    }

}

@MainActor
private final class PreviewToolbarSearchField: PreviewFindField {
    var usesHostedSearch: (() -> Bool)?
    var activateHostedSearch: (() -> Bool)?
    var clearHostedSearch: (() -> Void)?

    private func hitsCancelButton(_ point: NSPoint) -> Bool {
        guard !stringValue.isEmpty, let cell = cell as? NSSearchFieldCell else { return false }
        return cell.cancelButtonRect(forBounds: bounds).contains(point)
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let hit = super.hitTest(point) else { return nil }
        if NSApp.currentEvent?.type == .leftMouseDown, usesHostedSearch?() == true { return self }
        return hit
    }

    override func mouseDown(with event: NSEvent) {
        // Hosted hit testing routes clicks through this view, including the
        // cancel button. Do not treat the cancel button as "open search".
        if usesHostedSearch?() == true, hitsCancelButton(convert(event.locationInWindow, from: nil)) {
            clearHostedSearch?()
            return
        }
        if activateHostedSearch?() != true { super.mouseDown(with: event) }
    }

    override func accessibilityPerformPress() -> Bool {
        activateHostedSearch?() == true || super.accessibilityPerformPress()
    }
}

@MainActor
private final class PreviewSearchPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    var acceptsSearchKeyboard = false
    var handleKeyDown: ((NSEvent) -> Bool)?
    var didResignKey: (() -> Void)?
    var keyAppearanceChanged: (() -> Void)?

    override func becomeKey() {
        super.becomeKey()
        keyAppearanceChanged?()
    }

    override func resignKey() {
        acceptsSearchKeyboard = false
        super.resignKey()
        keyAppearanceChanged?()
        // Let the click that moved focus finish. Never reacquire it here.
        Task { @MainActor [weak self] in
            guard let self, self.isVisible, !self.acceptsSearchKeyboard else { return }
            self.didResignKey?()
        }
    }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, handleKeyDown?(event) == true { return }
        super.sendEvent(event)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.type == .keyDown, handleKeyDown?(event) == true { return true }
        return super.performKeyEquivalent(with: event)
    }
}

@MainActor
private final class IndexedPreviewSurface: NSView {
    override var isFlipped: Bool { true }
}

@MainActor
final class LineNumberGutter: NSView {
    struct Row: Equatable {
        let number: Int
        let y: CGFloat
    }

    var rows: [Row] = [] { didSet { if rows != oldValue { needsDisplay = true } } }
    var font = NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .regular)
    var color = NSColor.secondaryLabelColor
    var background = NSColor.textBackgroundColor
    var dividerColor = NSColor.separatorColor

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        background.setFill()
        bounds.intersection(dirtyRect).fill()
        let pixel = 1 / (window?.backingScaleFactor ?? 1)
        let divider = NSRect(x: bounds.maxX - pixel, y: bounds.minY, width: pixel, height: bounds.height)
        dividerColor.setFill()
        divider.intersection(dirtyRect).fill()
        let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
        for row in rows {
            let label = String(row.number) as NSString
            label.draw(at: NSPoint(x: bounds.width - 8 - label.size(withAttributes: attributes).width, y: row.y),
                       withAttributes: attributes)
        }
    }
}

@MainActor
final class CodePreviewView: NSView, NSSearchFieldDelegate {
    struct FinderPreviewTarget {
        let windowID: CGWindowID
        let frame: CGRect
    }
    static let defaultFontSize: CGFloat = 13
    static let minimumFontSize: CGFloat = 8
    static let maximumFontSize: CGFloat = 32
    static let themePreferenceDefaultsKey = "previewThemePreference"
    private static let previewPlainColor: NSColor = {
        let light = VSCode2026Theme.light.foreground.nsColor
        let dark = VSCode2026Theme.dark.foreground.nsColor
        return NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
        }
    }()

    private static let preciseScrollStep: CGFloat = 8
    private let userDefaults: UserDefaults
    private let controlsBar = NSView()
    private let searchField = PreviewToolbarSearchField()
    private var finderSearchTarget: FinderPreviewTarget?
    private var finderSearchPanel: PreviewSearchPanel?
    private var finderSearchField: PreviewFindField?
    private var finderSearchKeyboardHint: NSTextField?
    // The host window is external to this process. Inject its identity in
    // AppKit regression tests rather than making them depend on live Finder.
    var finderPreviewTargetProvider: (() -> FinderPreviewTarget?)?
    private let previousMatchButton = NSButton(title: "↑", target: nil, action: nil)
    private let nextMatchButton = NSButton(title: "↓", target: nil, action: nil)
    private var editorPreviousMatchButton: NSButton?
    private var editorNextMatchButton: NSButton?
    private let searchStatus = NSTextField(labelWithString: "")
    private var searchSource: String?
    private var searchSourceComplete = false
    private var searchQuery = ""
    private var searchAnchor = 0
    private var searchTask: Task<Void, Never>?
    private var searchRevealTask: Task<Void, Never>?
    private var searchNeighbors: PreviewTextSearch.Neighbors?
    private(set) var searchMatch: NSRange?
    private var paintedSearchMatch: NSRange?
    private let separator = NSBox()
    private let scrollView = FontZoomScrollView()
    // Construct the text system explicitly with NSTextLayoutManager. Using the
    // frame initializer would silently create the TextKit 1 compatibility stack.
    private let textView = FontZoomTextView(usingTextLayoutManager: true)
    private struct IndexedDocument {
        let source: String
        let display: NSString
        let index: LogicalLineIndex
        let notice: HighlightedRangeBatch?
    }
    private let indexedSurface = IndexedPreviewSurface()
    private var indexedDocument: IndexedDocument?
    private var indexedRows: Range<Int> = 1..<1
    private var windowOffset = 0
    private var updatingIndexedSurface = false
    private let decreaseFontButton = NSButton(title: "−", target: nil, action: nil)
    private let increaseFontButton = NSButton(title: "+", target: nil, action: nil)
    private let themeControl = NSSegmentedControl()
    private static let themeSegments: [PreviewThemePreference] = [.light, .dark, .automatic]
    private let lineNumbersButton = NSButton(title: "#", target: nil, action: nil)
    private let lineGutter = LineNumberGutter()
    private lazy var lineGutterWidth = lineGutter.widthAnchor.constraint(equalToConstant: 0)
    private var expandedGutterWidth: CGFloat = 0
    private var lineIndex: LogicalLineIndex?
    private var lineIndexTask: Task<Void, Never>?
    private var lineNumberSource: String?
    private var sourceLength = 0
    private var lineNumbersEnabled = false
    private let aboutTrigger = PreviewHoverRegion()
    private let aboutCard = PreviewHoverRegion()
    private static let repositoryURL = "https://github.com/uponom/LightQuickLook"
    private let aboutLink = NSButton(title: CodePreviewView.repositoryURL, target: nil, action: nil)
    private let aboutLinkFeedback = NSTextField(labelWithString: "")
    private var aboutDismissal: Task<Void, Never>?
    var repositoryPasteboard: NSPasteboard?
    private let tokenIndex = TokenSpanIndex()
    private var viewportSession: ViewportHighlightSession?
    private var viewportHighlightTask: Task<Void, Never>?
    private var requestedHighlightWindow: Range<Int>?
    private var installedHighlightWindow: Range<Int>?
    private(set) var activeHighlightRange: NSRange?
    private(set) var paintedStorageRange: NSRange?
    private var lastVisibleHighlightRange: NSRange?
    private var noticeHighlight: HighlightedRangeBatch?
    private var viewportFeaturesScheduled = false
    private var viewportFeaturesSuspended = false
    private var viewportSettleTask: Task<Void, Never>?
    private var lastClipBounds: NSRect?
    private var lastScrollMovement: ContinuousClock.Instant?
    private let maximumHighlightSpans: Int
    private(set) var fontSize = CodePreviewView.defaultFontSize
    private(set) var themePreference: PreviewThemePreference
    private var preciseScrollAccumulator: CGFloat = 0
    private var activeTheme: VSCode2026Theme = .light
    private var cachedRegularFont = NSFont.monospacedSystemFont(ofSize: CodePreviewView.defaultFontSize, weight: .regular)
    private var cachedHeadingFont = NSFont.monospacedSystemFont(ofSize: CodePreviewView.defaultFontSize, weight: .semibold)
    private var baseRenderingAttributes: [NSAttributedString.Key: Any] = [:]
    private var tokenRenderingAttributes: [TokenKind: [NSAttributedString.Key: Any]] = [:]
    private(set) var isSoftWrappingEnabled = false
    private(set) var isHighlightingLimited = false
    private var firstViewportValidationPending = false
    private var viewportRenderingRefreshScheduled = false
    private(set) var viewportRenderingRefreshCount = 0
    private var isApplyingTheme = false
    private var acceptsSystemHotKeys = false
    private var finderPanelWatch: Task<Void, Never>?
    private var finderActivationWatch: Task<Void, Never>?
    private var isHostedPreviewVisible = false
    private let keyDownMonitor = EventMonitorToken()
    private var windowActivationObservers: [NSObjectProtocol] = []
    private lazy var systemHotKeyMonitor = FontSizeHotKeyMonitor { [weak self] action in
        guard let self else { return }
        if action == .find {
            self.handleFinderSearchShortcut()
            return
        }
        guard self.window?.isKeyWindow == true || self.isForegroundFinderPanel() else { return }
        switch action {
        case .decrease:
            self.adjustFontSize(by: -1)
        case .increase:
            self.adjustFontSize(by: 1)
        case .find: break
        }
    }

    var isKeyboardMonitorInstalled: Bool {
        keyDownMonitor.value != nil
    }

    var isSystemHotKeyMonitorRunning: Bool {
        systemHotKeyMonitor.isRunning
    }

    override init(frame frameRect: NSRect) {
        let defaults = UserDefaults.standard
        userDefaults = defaults
        maximumHighlightSpans = PreviewPolicy.maximumHighlightSpans
        themePreference = Self.loadThemePreference(from: defaults)
        super.init(frame: frameRect)
        configure()
    }

    init(
        frame frameRect: NSRect,
        userDefaults: UserDefaults,
        maximumHighlightSpans: Int = PreviewPolicy.maximumHighlightSpans
    ) {
        self.userDefaults = userDefaults
        self.maximumHighlightSpans = max(0, maximumHighlightSpans)
        themePreference = Self.loadThemePreference(from: userDefaults)
        super.init(frame: frameRect)
        configure()
    }

    required init?(coder: NSCoder) {
        let defaults = UserDefaults.standard
        userDefaults = defaults
        maximumHighlightSpans = PreviewPolicy.maximumHighlightSpans
        themePreference = Self.loadThemePreference(from: defaults)
        super.init(coder: coder)
        configure()
    }

    private static func loadThemePreference(from defaults: UserDefaults) -> PreviewThemePreference {
        guard
            let rawValue = defaults.string(forKey: themePreferenceDefaultsKey),
            let preference = PreviewThemePreference(rawValue: rawValue)
        else { return .automatic }
        return preference
    }

    private func configure() {
        controlsBar.translatesAutoresizingMaskIntoConstraints = false
        addSubview(controlsBar)

        configureFontButton(
            decreaseFontButton,
            identifier: "decreaseFontSize",
            accessibilityLabel: "Decrease font size",
            toolTip: "Decrease font size (⌘−)",
            keyEquivalent: "-",
            action: #selector(decreaseFontSize(_:))
        )
        configureFontButton(
            increaseFontButton,
            identifier: "increaseFontSize",
            accessibilityLabel: "Increase font size",
            toolTip: "Increase font size (⌘+)",
            keyEquivalent: "+",
            action: #selector(increaseFontSize(_:))
        )

        configureThemeControl()

        let fontControls = NSStackView(views: [decreaseFontButton, increaseFontButton])
        fontControls.orientation = .horizontal
        fontControls.alignment = .centerY
        fontControls.spacing = 6

        configureThemeButton(
            lineNumbersButton, identifier: "lineNumbers", accessibilityLabel: "Show line numbers",
            toolTip: "Show or hide line numbers", action: #selector(toggleLineNumbers(_:))
        )
        let controls = NSStackView(views: [fontControls, themeControl, lineNumbersButton, aboutTrigger])
        controls.translatesAutoresizingMaskIntoConstraints = false
        controls.orientation = .horizontal
        controls.alignment = .centerY
        controls.spacing = 12
        configureSearchControls(before: controls)

        separator.translatesAutoresizingMaskIntoConstraints = false
        separator.boxType = .separator
        addSubview(separator)

        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder
        scrollView.drawsBackground = true
        addSubview(scrollView)
        lineGutter.identifier = NSUserInterfaceItemIdentifier("lineNumberGutter")
        lineGutter.translatesAutoresizingMaskIntoConstraints = false
        lineGutter.clipsToBounds = true
        lineGutter.isHidden = true
        addSubview(lineGutter)
        configureAboutCard()
        NSLayoutConstraint.activate([
            controlsBar.leadingAnchor.constraint(equalTo: leadingAnchor),
            controlsBar.trailingAnchor.constraint(equalTo: trailingAnchor),
            controlsBar.topAnchor.constraint(equalTo: topAnchor),
            controlsBar.heightAnchor.constraint(equalToConstant: 38),
            controls.trailingAnchor.constraint(equalTo: controlsBar.trailingAnchor, constant: -12),
            controls.centerYAnchor.constraint(equalTo: controlsBar.centerYAnchor),
            decreaseFontButton.widthAnchor.constraint(equalToConstant: 30),
            decreaseFontButton.heightAnchor.constraint(equalToConstant: 24),
            increaseFontButton.widthAnchor.constraint(equalToConstant: 30),
            increaseFontButton.heightAnchor.constraint(equalToConstant: 24),
            lineNumbersButton.widthAnchor.constraint(equalToConstant: 30),
            lineNumbersButton.heightAnchor.constraint(equalToConstant: 24),
            separator.leadingAnchor.constraint(equalTo: leadingAnchor),
            separator.trailingAnchor.constraint(equalTo: trailingAnchor),
            separator.topAnchor.constraint(equalTo: controlsBar.bottomAnchor),
            lineGutterWidth,
            lineGutter.leadingAnchor.constraint(equalTo: leadingAnchor),
            lineGutter.topAnchor.constraint(equalTo: scrollView.topAnchor),
            lineGutter.bottomAnchor.constraint(equalTo: scrollView.bottomAnchor),
            scrollView.leadingAnchor.constraint(equalTo: lineGutter.trailingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: trailingAnchor),
            scrollView.topAnchor.constraint(equalTo: separator.bottomAnchor),
            scrollView.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])

        textView.isEditable = false
        textView.isSelectable = true
        textView.identifier = NSUserInterfaceItemIdentifier("previewSourceText")
        textView.needsWholeDocument = { [weak self] in self?.materializeIndexedDocument() }
        textView.willSelectSourceText = { [weak self] in self?.releaseFinderSearchFocus() }
        textView.isRichText = false
        textView.allowsUndo = false
        textView.findAction = { [weak self] action in
            guard let self else { return }
            switch NSTextFinder.Action(rawValue: action) {
            case .nextMatch: self.goToNextMatch(nil)
            case .previousMatch: self.goToPreviousMatch(nil)
            case .hideFindInterface: self.dismissSearchEditing()
            case .showFindInterface: self.focusSearch()
            default: break
            }
        }
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.isContinuousSpellCheckingEnabled = false
        textView.isGrammarCheckingEnabled = false
        textView.isAutomaticLinkDetectionEnabled = false
        textView.textContainerInset = NSSize(width: 16, height: 14)
        textView.minSize = NSSize(width: 0, height: 0)
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.isVerticallyResizable = true
        textView.drawsBackground = true
        configureSoftWrapping(false)
        textView.textLayoutManager?.limitsLayoutForSuspiciousContents = true
        textView.textLayoutManager?.renderingAttributesValidator = { [weak self] layoutManager, fragment in
            MainActor.assumeIsolated {
                self?.validateRenderingAttributes(layoutManager: layoutManager, fragment: fragment)
            }
        }
        scrollView.documentView = textView
        scrollView.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(clipBoundsChanged),
                                               name: NSView.boundsDidChangeNotification, object: scrollView.contentView)
        NotificationCenter.default.addObserver(self, selector: #selector(cancelSearchReveal),
                                               name: NSScrollView.didLiveScrollNotification, object: scrollView)
        scrollView.controlScrollHandler = { [weak self] event in
            self?.handleControlScroll(event)
        }
        textView.keyEquivalentHandler = { [weak self] event in
            self?.handlePreviewKeyEquivalent(event) ?? false
        }
        updateFontButtonState()
        updateThemeButtonState()
        applyCurrentTheme()
    }

    private func configureSearchControls(before controls: NSStackView) {
        searchField.identifier = NSUserInterfaceItemIdentifier("previewSearch")
        configureSearchField(searchField)
        searchField.toolTip = "Find in preview (⌘F)"
        // Finder owns this embedded surface; its mirrored field is not
        // the in-process keyboard editor in the floating preview.
        searchField.ownsSearchKeyboard = { [weak self] in
            guard self?.isHostedPreviewVisible == true else { return true }
            return NSWorkspace.shared.frontmostApplication?.bundleIdentifier != "com.apple.finder"
        }
        searchField.usesHostedSearch = { [weak self] in self?.isForegroundFinderPanel() ?? false }
        searchField.activateHostedSearch = { [weak self] in self?.showFinderSearchIfNeeded() ?? false }
        searchField.clearHostedSearch = { [weak self] in self?.clearSearchFromControl(nil) }
        searchField.setContentHuggingPriority(.defaultLow, for: .horizontal)
        searchField.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        configureMatchButton(previousMatchButton, previous: true, inEditor: false)
        configureMatchButton(nextMatchButton, previous: false, inEditor: false)
        searchStatus.identifier = NSUserInterfaceItemIdentifier("previewSearchStatus")
        searchStatus.textColor = .secondaryLabelColor
        searchStatus.font = .systemFont(ofSize: 11)
        searchStatus.lineBreakMode = .byTruncatingTail
        searchStatus.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let search = NSStackView(views: [searchField.wrapWithFocusDecoration(), previousMatchButton, nextMatchButton])
        search.spacing = 4
        search.alignment = .centerY
        search.translatesAutoresizingMaskIntoConstraints = false
        searchStatus.translatesAutoresizingMaskIntoConstraints = false
        controlsBar.addSubview(search)
        controlsBar.addSubview(searchStatus)
        controlsBar.addSubview(controls)
        let desiredWidth = searchField.widthAnchor.constraint(equalToConstant: 205)
        desiredWidth.priority = .defaultHigh
        NSLayoutConstraint.activate([
            desiredWidth,
            search.leadingAnchor.constraint(equalTo: controlsBar.leadingAnchor, constant: 12),
            search.centerYAnchor.constraint(equalTo: controlsBar.centerYAnchor),
            previousMatchButton.widthAnchor.constraint(equalToConstant: 25),
            nextMatchButton.widthAnchor.constraint(equalToConstant: 25),
            search.trailingAnchor.constraint(lessThanOrEqualTo: controls.leadingAnchor, constant: -8),
            searchStatus.leadingAnchor.constraint(equalTo: search.trailingAnchor, constant: 8),
            searchStatus.trailingAnchor.constraint(lessThanOrEqualTo: controls.leadingAnchor, constant: -4),
            searchStatus.centerYAnchor.constraint(equalTo: search.centerYAnchor)
        ])
        updateSearchControls()
    }

    private func configureThemeControl() {
        themeControl.identifier = NSUserInterfaceItemIdentifier("previewTheme")
        themeControl.setAccessibilityLabel("Preview theme")
        themeControl.controlSize = .small
        themeControl.segmentStyle = .rounded
        themeControl.trackingMode = .selectOne
        themeControl.segmentCount = Self.themeSegments.count
        themeControl.target = self
        themeControl.action = #selector(selectThemeSegment(_:))
        let segments: [(symbol: String?, glyph: String, description: String, toolTip: String)] = [
            ("sun.max", "☀︎", "Light", "Always use the light theme"),
            ("moon", "☾", "Dark", "Always use the dark theme"),
            (nil, "A", "Auto", "Follow the system appearance")
        ]
        let configuration = NSImage.SymbolConfiguration(pointSize: 13, weight: .medium)
        for (index, segment) in segments.enumerated() {
            let symbol = segment.symbol.flatMap {
                NSImage(systemSymbolName: $0, accessibilityDescription: segment.description)?
                    .withSymbolConfiguration(configuration)
            }
            let image = symbol ?? Self.themeGlyph(segment.glyph)
            image.accessibilityDescription = segment.description
            themeControl.setImage(image, forSegment: index)
            themeControl.setToolTip(segment.toolTip, forSegment: index)
            themeControl.setWidth(28, forSegment: index)
        }
    }

    private static func themeGlyph(_ text: String) -> NSImage {
        // Use an image for A as well: AppKit can then announce each segment
        // consistently, and all three use the same template tint.
        let image = NSImage(size: NSSize(width: 16, height: 16), flipped: false) { rect in
            let glyph = text as NSString
            let attributes: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 12, weight: .semibold),
                .foregroundColor: NSColor.black
            ]
            let size = glyph.size(withAttributes: attributes)
            glyph.draw(at: NSPoint(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2),
                       withAttributes: attributes)
            return true
        }
        image.isTemplate = true
        return image
    }

    private func configureSearchField(_ field: PreviewFindField) {
        field.setAccessibilityLabel("Find in preview")
        field.placeholderString = "Find in preview"
        field.focusRingType = .none
        field.isEditable = true
        field.isSelectable = true
        field.sendsSearchStringImmediately = true
        field.recentsAutosaveName = nil
        field.maximumRecents = 0
        field.delegate = self
        field.target = self
        field.action = #selector(searchFieldAction(_:))
        if let cell = field.cell as? NSSearchFieldCell {
            cell.cancelButtonCell?.target = self
            cell.cancelButtonCell?.action = #selector(clearSearchFromControl(_:))
        }
    }

    private func configureMatchButton(_ button: NSButton, previous: Bool, inEditor: Bool) {
        let label = previous ? "Previous match" : "Next match"
        let key = previous ? "↑" : "↓"
        let suffix = previous ? "previousSearchMatch" : "nextSearchMatch"
        configureThemeButton(button, identifier: inEditor ? "editor-\(suffix)" : suffix,
                             accessibilityLabel: label,
                             toolTip: "\(label) (\(key) while the search field is active)",
                             action: previous ? #selector(goToPreviousMatch(_:)) : #selector(goToNextMatch(_:)))
        button.setButtonType(.momentaryPushIn)
        button.refusesFirstResponder = true
    }

    private func configureAboutCard() {
        aboutTrigger.identifier = NSUserInterfaceItemIdentifier("aboutTrigger")
        aboutTrigger.translatesAutoresizingMaskIntoConstraints = false
        let question = NSTextField(labelWithString: "?")
        question.font = .systemFont(ofSize: 14, weight: .semibold)
        question.textColor = .secondaryLabelColor
        question.setAccessibilityLabel("About LightQuickLook")
        question.translatesAutoresizingMaskIntoConstraints = false
        aboutTrigger.addSubview(question)

        let title = NSTextField(labelWithString: "LightQuickLook")
        title.font = .systemFont(ofSize: 13, weight: .semibold)
        let version = Bundle(for: CodePreviewView.self).object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        let versionLabel = NSTextField(labelWithString: version.map { "Version \($0)" } ?? "Version unavailable")
        versionLabel.textColor = .secondaryLabelColor
        let author = NSTextField(labelWithString: "Yurii Ponomarenko")
        aboutLink.target = self
        aboutLink.action = #selector(copySourceRepository(_:))
        aboutLink.isBordered = false
        aboutLink.toolTip = "Copy GitHub link to clipboard"
        aboutLink.setAccessibilityLabel("Copy GitHub link: \(Self.repositoryURL)")
        aboutLink.attributedTitle = NSAttributedString(string: Self.repositoryURL, attributes: [
            .font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize),
            .foregroundColor: NSColor.linkColor,
            .underlineStyle: NSUnderlineStyle.single.rawValue,
        ])
        aboutLinkFeedback.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        aboutLinkFeedback.textColor = .secondaryLabelColor
        aboutLinkFeedback.isHidden = true
        let content = NSStackView(views: [title, versionLabel, author, aboutLink, aboutLinkFeedback])
        content.orientation = .vertical
        content.alignment = .leading
        content.spacing = 5
        content.edgeInsets = NSEdgeInsets(top: 10, left: 12, bottom: 10, right: 12)
        content.translatesAutoresizingMaskIntoConstraints = false

        let background = NSBox()
        background.boxType = .custom
        background.cornerRadius = 8
        background.borderWidth = 1
        background.borderColor = .separatorColor
        background.fillColor = .windowBackgroundColor
        background.translatesAutoresizingMaskIntoConstraints = false

        aboutCard.identifier = NSUserInterfaceItemIdentifier("aboutCard")
        aboutCard.translatesAutoresizingMaskIntoConstraints = false
        aboutCard.isHidden = true
        aboutCard.addSubview(background)
        aboutCard.addSubview(content)
        // Keep the card in the Quick Look view, above the document. Touching the
        // anchor's bottom edge gives the pointer a continuous path to the link.
        addSubview(aboutCard)
        NSLayoutConstraint.activate([
            aboutTrigger.widthAnchor.constraint(equalToConstant: 24),
            aboutTrigger.heightAnchor.constraint(equalToConstant: 24),
            question.centerXAnchor.constraint(equalTo: aboutTrigger.centerXAnchor),
            question.centerYAnchor.constraint(equalTo: aboutTrigger.centerYAnchor),
            aboutCard.topAnchor.constraint(equalTo: aboutTrigger.bottomAnchor),
            aboutCard.trailingAnchor.constraint(equalTo: aboutTrigger.trailingAnchor),
            background.topAnchor.constraint(equalTo: aboutCard.topAnchor),
            background.bottomAnchor.constraint(equalTo: aboutCard.bottomAnchor),
            background.leadingAnchor.constraint(equalTo: aboutCard.leadingAnchor),
            background.trailingAnchor.constraint(equalTo: aboutCard.trailingAnchor),
            content.topAnchor.constraint(equalTo: aboutCard.topAnchor),
            content.bottomAnchor.constraint(equalTo: aboutCard.bottomAnchor),
            content.leadingAnchor.constraint(equalTo: aboutCard.leadingAnchor),
            content.trailingAnchor.constraint(equalTo: aboutCard.trailingAnchor),
        ])
        aboutTrigger.onEnter = { [weak self] in
            self?.aboutDismissal?.cancel()
            self?.aboutCard.isHidden = false
        }
        aboutCard.onEnter = { [weak self] in self?.aboutDismissal?.cancel() }
        for region in [aboutTrigger, aboutCard] {
            region.onExit = { [weak self] in self?.scheduleAboutDismissal() }
        }
    }

    private func scheduleAboutDismissal() {
        guard !aboutTrigger.isHovered, !aboutCard.isHovered else { return }
        aboutDismissal?.cancel()
        // AppKit can deliver an exit before the neighbouring region's entry.
        aboutDismissal = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(120)) }
            catch { return }
            self?.dismissAboutCard()
        }
    }

    private func dismissAboutCard() {
        aboutDismissal?.cancel()
        aboutDismissal = nil
        aboutTrigger.isHovered = false
        aboutCard.isHovered = false
        aboutCard.isHidden = true
        aboutLinkFeedback.isHidden = true
    }

    @objc private func copySourceRepository(_ sender: NSButton) {
        let pasteboard = repositoryPasteboard ?? .general
        pasteboard.clearContents()
        aboutLinkFeedback.stringValue = pasteboard.setString(Self.repositoryURL, forType: .string)
            ? "Link copied to clipboard."
            : "Couldn’t copy the link."
        aboutLinkFeedback.isHidden = false
    }

    private func configureFontButton(
        _ button: NSButton,
        identifier: String,
        accessibilityLabel: String,
        toolTip: String,
        keyEquivalent: String,
        action: Selector
    ) {
        button.translatesAutoresizingMaskIntoConstraints = false
        button.identifier = NSUserInterfaceItemIdentifier(identifier)
        button.target = self
        button.action = action
        button.bezelStyle = .rounded
        button.controlSize = .small
        button.font = NSFont.systemFont(ofSize: 16, weight: .medium)
        button.toolTip = toolTip
        button.keyEquivalent = keyEquivalent
        button.keyEquivalentModifierMask = [.command]
        // Keep AppKit's native tracking loop and allow repeated clicks to invoke
        // the button action independently.
        button.ignoresMultiClick = false
        button.setAccessibilityLabel(accessibilityLabel)
    }

    private func configureThemeButton(
        _ button: NSButton,
        identifier: String,
        accessibilityLabel: String,
        toolTip: String,
        action: Selector
    ) {
        button.translatesAutoresizingMaskIntoConstraints = false
        button.identifier = NSUserInterfaceItemIdentifier(identifier)
        button.target = self
        button.action = action
        button.setButtonType(.toggle)
        button.bezelStyle = .rounded
        button.controlSize = .small
        button.font = NSFont.systemFont(ofSize: 11, weight: .medium)
        button.toolTip = toolTip
        button.setAccessibilityLabel(accessibilityLabel)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        dismissAboutCard()
        removeWindowActivationObservers()
        guard let window else {
            removeKeyboardMonitor()
            setHostedPreviewVisible(false)
            setSystemHotKeysEnabled(false)
            return
        }

        installKeyboardMonitor()
        observeActivation(of: window)
        setSystemHotKeysEnabled(window.isKeyWindow)
    }

    private func observeActivation(of window: NSWindow) {
        let center = NotificationCenter.default
        let transitions: [(name: Notification.Name, isEnabled: Bool)] = [
            (NSWindow.didBecomeKeyNotification, true),
            (NSWindow.didResignKeyNotification, false),
            (NSWindow.willCloseNotification, false),
        ]
        windowActivationObservers = transitions.map { transition in
            center.addObserver(forName: transition.name, object: window, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.updateSearchFocusAppearance()
                    if transition.name == NSWindow.willCloseNotification {
                        self?.setHostedPreviewVisible(false)
                    }
                    self?.setSystemHotKeysEnabled(transition.isEnabled)
                }
            }
        }
    }

    private func removeWindowActivationObservers() {
        let center = NotificationCenter.default
        for observer in windowActivationObservers {
            center.removeObserver(observer)
        }
        windowActivationObservers.removeAll()
    }

    private func setSystemHotKeysEnabled(_ isEnabled: Bool) {
        acceptsSystemHotKeys = isEnabled
        refreshSystemHotKeyRegistration()
    }

    func setHostedPreviewVisible(_ visible: Bool) {
        isHostedPreviewVisible = visible
        if !visible { releaseFinderSearchFocus() }
        finderPanelWatch?.cancel()
        finderPanelWatch = nil
        finderActivationWatch?.cancel()
        finderActivationWatch = nil
        refreshSystemHotKeyRegistration()
        guard visible else { return }

        let workspace = NSWorkspace.shared
        finderActivationWatch = Task { [weak self] in
            for await _ in workspace.notificationCenter.notifications(named: NSWorkspace.didActivateApplicationNotification) {
                guard !Task.isCancelled, let self else { return }
                self.refreshSystemHotKeyRegistration()
            }
        }
        // Finder owns the floating panel; key-window notifications in the
        // extension process cannot tell us when it moves, or when another
        // Finder window comes forward without an application switch.
        finderPanelWatch = Task { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: .milliseconds(200)) }
                catch { return }
                guard let self else { return }
                self.refreshSystemHotKeyRegistration()
            }
        }
    }

    private func refreshSystemHotKeyRegistration() {
        let target = foregroundFinderPreview()
        synchronizeFinderSearch(with: target)
        guard acceptsSystemHotKeys || target != nil else {
            if systemHotKeyMonitor.isRunning { systemHotKeyMonitor.stop() }
            return
        }
        guard systemHotKeyMonitor.start() else { return }
        // Finder search is independent of zoom; a conflict on one or even
        // all of the zoom combinations must not prevent registering ⌘F.
        systemHotKeyMonitor.setFindEnabled(target != nil)
        systemHotKeyMonitor.refreshZoomShortcuts()
    }

    private func isForegroundFinderPanel() -> Bool {
        foregroundFinderPreview() != nil
    }

    private func foregroundFinderPreview() -> FinderPreviewTarget? {
        if let finderPreviewTargetProvider { return finderPreviewTargetProvider() }
        guard isHostedPreviewVisible, window != nil, !isHiddenOrHasHiddenAncestor,
              let foreground = NSWorkspace.shared.frontmostApplication,
              foreground.bundleIdentifier == "com.apple.finder",
              let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
                  as? [[String: Any]] else { return nil }

        let floatingLevel = Int(CGWindowLevelForKey(.floatingWindow))
        // Entries are front to back. Only consider Finder's document and
        // floating windows, not tooltips or other transient overlays.
        for entry in windows {
            guard entry[kCGWindowOwnerPID as String] as? Int32 == foreground.processIdentifier,
                  let layer = entry[kCGWindowLayer as String] as? Int, layer == 0 || layer == floatingLevel,
                  let rect = entry[kCGWindowBounds as String] as? [String: Any],
                  let frame = CGRect(dictionaryRepresentation: rect as CFDictionary),
                  frame.width >= 100, frame.height >= 80 else { continue }
            guard let id = entry[kCGWindowNumber as String] as? CGWindowID,
                  Self.matchesFinderPanel(layer: layer, panelSize: frame.size, previewSize: bounds.size) else { return nil }
            return FinderPreviewTarget(windowID: id, frame: frame)
        }
        return nil
    }

    static func matchesFinderPanel(layer: Int, panelSize: CGSize, previewSize: CGSize) -> Bool {
        let horizontalChrome = panelSize.width - previewSize.width
        let verticalChrome = panelSize.height - previewSize.height
        return layer == Int(CGWindowLevelForKey(.floatingWindow)) &&
            previewSize.width > 0 && previewSize.height > 0 &&
            (0...32).contains(horizontalChrome) && (0...80).contains(verticalChrome)
    }

    private func installKeyboardMonitor() {
        guard keyDownMonitor.value == nil else { return }
        keyDownMonitor.value = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            // Local event monitors run on the main thread. The box makes that AppKit
            // guarantee explicit to Swift 6 without transferring NSEvent elsewhere.
            let eventBox = MainThreadEventBox(event)
            MainActor.assumeIsolated {
                guard let monitoredEvent = eventBox.event, let self else { return }
                eventBox.event = self.filterMonitoredKeyDown(monitoredEvent)
            }
            return eventBox.event
        }
    }

    private func removeKeyboardMonitor() {
        guard let token = keyDownMonitor.value else { return }
        NSEvent.removeMonitor(token)
        keyDownMonitor.value = nil
    }

    func filterMonitoredKeyDown(_ event: NSEvent) -> NSEvent? {
        if let panel = finderSearchPanel, event.window === panel {
            return handlePreviewKeyEquivalent(event) ? nil : event
        }
        guard let window else { return event }
        let belongsToWindow = event.window === window ||
            event.windowNumber == window.windowNumber ||
            (event.windowNumber == 0 && window.isKeyWindow)
        guard belongsToWindow else { return event }
        if isEditingSearch, handleSearchNavigationKey(event, field: searchField) { return nil }
        return handlePreviewKeyEquivalent(event) ? nil : event
    }

    private var isEditingSearch: Bool {
        guard let editor = searchField.currentEditor() else { return false }
        return window?.firstResponder === editor
    }

    @discardableResult private func focusSearch() -> Bool {
        if showFinderSearchIfNeeded() { return true }
        return focusInlineSearch()
    }

    private func focusInlineSearch() -> Bool {
        if isEditingSearch { return true }
        guard let window else { return false }
        window.makeFirstResponder(searchField)
        searchField.selectText(nil)
        return isEditingSearch
    }

    private func showFinderSearchIfNeeded() -> Bool {
        guard let target = foregroundFinderPreview() else { return false }
        return showFinderSearch(attachedTo: target)
    }

    func handleFinderSearchShortcut() {
        guard let intendedTarget = foregroundFinderPreview() else { return }
        // Finish dispatching Carbon's shortcut before making the AppKit
        // panel key. Recheck the target before taking keyboard focus.
        Task { @MainActor [weak self] in
            guard let self, let current = self.foregroundFinderPreview(),
                  current.windowID == intendedTarget.windowID else { return }
            self.showFinderSearch(attachedTo: current)
        }
    }

    func synchronizeFinderSearch(with target: FinderPreviewTarget?) {
        guard let attached = finderSearchTarget else { return }
        // The editor never follows a drag or retakes the keyboard when
        // Finder comes forward. Leave the existing query in the toolbar.
        if target?.windowID != attached.windowID || target?.frame != attached.frame {
            releaseFinderSearchFocus()
        } else {
            updateSearchFocusAppearance()
        }
    }

    @discardableResult func showFinderSearch(attachedTo target: FinderPreviewTarget) -> Bool {
        finderSearchTarget = target
        if finderSearchPanel == nil {
            let panel = PreviewSearchPanel(
                contentRect: NSRect(x: 0, y: 0, width: 346, height: 39),
                styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false
            )
            panel.title = "Find in LightQuickLook"
            panel.isReleasedWhenClosed = false
            panel.hidesOnDeactivate = false
            panel.level = .popUpMenu
            panel.hasShadow = true
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.didResignKey = { [weak self] in self?.releaseFinderSearchFocus() }
            let background = NSVisualEffectView()
            background.material = .popover
            background.state = .active
            background.wantsLayer = true
            background.layer?.cornerRadius = 9
            background.layer?.masksToBounds = true
            let field = PreviewFindField()
            configureSearchField(field)
            field.ownsSearchKeyboard = { [weak panel] in panel?.acceptsSearchKeyboard == true }
            panel.keyAppearanceChanged = { [weak self] in self?.updateSearchFocusAppearance() }
            field.identifier = NSUserInterfaceItemIdentifier("finderPreviewSearchEditor")
            let previous = NSButton(title: "↑", target: nil, action: nil)
            let next = NSButton(title: "↓", target: nil, action: nil)
            configureMatchButton(previous, previous: true, inEditor: true)
            configureMatchButton(next, previous: false, inEditor: true)
            let hint = NSTextField(labelWithString: "↑ ↓ Matches")
            hint.identifier = NSUserInterfaceItemIdentifier("finderSearchKeyboardHint")
            hint.setAccessibilityLabel("Up and Down navigate search matches")
            hint.font = .systemFont(ofSize: 11, weight: .semibold)
            hint.alignment = .center
            hint.translatesAutoresizingMaskIntoConstraints = false
            hint.isHidden = true
            let controls = NSStackView(views: [field.wrapWithFocusDecoration(), previous, next])
            controls.alignment = .centerY
            controls.spacing = 4
            controls.translatesAutoresizingMaskIntoConstraints = false
            background.addSubview(controls)
            background.addSubview(hint)
            NSLayoutConstraint.activate([
                controls.leadingAnchor.constraint(equalTo: background.leadingAnchor, constant: 8),
                controls.trailingAnchor.constraint(equalTo: hint.leadingAnchor, constant: -4),
                controls.centerYAnchor.constraint(equalTo: background.centerYAnchor),
                previous.widthAnchor.constraint(equalToConstant: 25),
                next.widthAnchor.constraint(equalToConstant: 25),
                hint.trailingAnchor.constraint(equalTo: background.trailingAnchor, constant: -8),
                hint.centerYAnchor.constraint(equalTo: controls.centerYAnchor),
                hint.widthAnchor.constraint(equalToConstant: 75)
            ])
            panel.contentView = background
            panel.initialFirstResponder = field
            panel.handleKeyDown = { [weak self, weak field] event in
                guard let self, let field else { return false }
                return self.handleSearchNavigationKey(event, field: field)
            }
            finderSearchPanel = panel
            finderSearchField = field
            finderSearchKeyboardHint = hint
            editorPreviousMatchButton = previous
            editorNextMatchButton = next
            updateSearchControls()
        }
        guard let panel = finderSearchPanel, let field = finderSearchField else { return false }
        panel.acceptsSearchKeyboard = true  // Only an explicit search action arms keyboard navigation.
        let origin = finderSearchPanelOrigin(target.frame)
        if panel.frame.origin != origin { panel.setFrameOrigin(origin) }
        if !panel.isVisible || !panel.isKeyWindow {
            if field.stringValue != searchQuery { field.stringValue = searchQuery }
            panel.appearance = appearance
            panel.makeKeyAndOrderFront(nil)
            // Finder owns the host window. Order the nonactivating editor
            // above it only on an explicit search action.
            if panel.isKeyWindow { panel.orderFrontRegardless() }
            PreviewPerformance.event("FinderSearchPanelOpened")
        }
        if field.currentEditor() == nil || panel.firstResponder !== field.currentEditor() {
            field.selectText(nil)
        }
        updateSearchFocusAppearance()
        return true
    }

    private func finderSearchPanelOrigin(_ finderFrame: CGRect) -> NSPoint {
        // Window Services measures down from the primary display's top;
        // AppKit screens use the same x axis but measure up from the bottom.
        let top = (NSScreen.screens.first?.frame.maxY ?? 0) - finderFrame.minY
        return NSPoint(x: finderFrame.minX + 12, y: top - 109)
    }

    func releaseFinderSearchFocus() {
        finderSearchTarget = nil
        finderSearchPanel?.acceptsSearchKeyboard = false
        if finderSearchPanel?.isVisible == true { finderSearchPanel?.orderOut(nil) }
        updateSearchFocusAppearance()
    }

    private func updateSearchFocusAppearance() {
        let hostedEditorFocused = finderSearchTarget != nil && finderSearchField?.showsKeyboardFocusOutline == true
        // The Finder toolbar is the visible search surface even when the
        // separate key editor belongs to another window. Reflect the
        // editor's real focus here without routing any keys to this field.
        searchField.mirrorsHostedEditorFocus = hostedEditorFocused
        searchField.updateFocusAppearance()
        finderSearchField?.updateFocusAppearance()
        finderSearchKeyboardHint?.isHidden = !hostedEditorFocused || searchQuery.isEmpty
        updateSearchStatus()
    }

    private func dismissSearchEditing() {
        clearSearch()
        releaseFinderSearchFocus()
        if isEditingSearch { window?.makeFirstResponder(textView) }
    }

    @objc private func clearSearchFromControl(_ sender: Any?) {
        dismissSearchEditing()
    }

    private func clearSearch() {
        for field in [searchField, finderSearchField].compactMap({ $0 }) {
            if let editor = field.currentEditor() as? NSTextView {
                if editor.hasMarkedText() { editor.unmarkText() }
                editor.string = ""
            }
            field.stringValue = ""
        }
        changeSearchQuery("")
    }

    @objc private func searchFieldAction(_ field: NSSearchField) {
        // The immediate search action also fires when Backspace removes
        // the last character. Only the explicit cancel action dismisses.
        updateSearchQuery(from: field)
    }

    private func handleSearchNavigationKey(_ event: NSEvent, field: PreviewFindField) -> Bool {
        let excluded: NSEvent.ModifierFlags = [.shift, .control, .option, .command]
        guard field.showsKeyboardFocusOutline, !searchQuery.isEmpty, event.modifierFlags.intersection(excluded).isEmpty,
              (field.currentEditor() as? NSTextView)?.hasMarkedText() != true else { return false }
        switch event.charactersIgnoringModifiers {
        case "\u{F700}": goToPreviousMatch(nil)
        case "\u{F701}": goToNextMatch(nil)
        default: return false
        }
        return true
    }

    func controlTextDidBeginEditing(_ notification: Notification) {
        guard let field = notification.object as? NSSearchField,
              field === searchField || field === finderSearchField,
              let editor = field.currentEditor() as? NSTextView else { return }
        updateSearchFocusAppearance()
        editor.isAutomaticQuoteSubstitutionEnabled = false
        editor.isAutomaticDashSubstitutionEnabled = false
        editor.isAutomaticTextReplacementEnabled = false
        editor.isAutomaticSpellingCorrectionEnabled = false
    }

    func controlTextDidEndEditing(_ notification: Notification) {
        guard notification.object is PreviewFindField else { return }
        updateSearchFocusAppearance()
    }

    func controlTextDidChange(_ notification: Notification) {
        guard let field = notification.object as? NSSearchField else { return }
        updateSearchQuery(from: field)
    }

    private func updateSearchQuery(from field: NSSearchField) {
        guard field === searchField || field === finderSearchField else { return }
        let editor = field.currentEditor() as? NSTextView
        guard editor?.hasMarkedText() != true else { return }
        let query = editor?.string ?? field.stringValue
        if field === finderSearchField { searchField.stringValue = query }
        changeSearchQuery(query)
    }

    func control(_ control: NSControl, textView fieldEditor: NSTextView, doCommandBy command: Selector) -> Bool {
        guard let field = control as? PreviewFindField, field === searchField || field === finderSearchField,
              field.showsKeyboardFocusOutline, !fieldEditor.hasMarkedText() else { return false }
        switch command {
        case #selector(NSResponder.moveUp(_:)) where !searchQuery.isEmpty: goToPreviousMatch(nil)
        case #selector(NSResponder.moveDown(_:)) where !searchQuery.isEmpty,
             #selector(NSResponder.insertNewline(_:)) where !searchQuery.isEmpty:
            if NSApp.currentEvent?.modifierFlags.contains(.shift) == true {
                goToPreviousMatch(nil)
            } else {
                goToNextMatch(nil)
            }
        case #selector(NSResponder.cancelOperation(_:)): dismissSearchEditing()
        default: return false
        }
        return true
    }

    func setSearchSource(_ source: String, complete: Bool) {
        searchSource = source
        searchSourceComplete = complete
        if !searchQuery.isEmpty { scheduleSearch(startingAt: searchMatch?.location ?? searchAnchor, delay: .zero) }
    }

    func endSearch() {
        cancelSearchReveal()
        releaseFinderSearchFocus()
        if isEditingSearch { window?.makeFirstResponder(textView) }
        searchSource = nil
        searchSourceComplete = false
        searchAnchor = 0
        clearSearch()
    }

    private func changeSearchQuery(_ query: String) {
        guard query != searchQuery else { return }
        cancelSearchReveal()
        if searchQuery.isEmpty { searchAnchor = searchOffsetAtTop() }
        searchQuery = query
        updateSearchFocusAppearance()
        searchMatch = nil
        paintSearchMatch()
        scheduleSearch(startingAt: searchAnchor, delay: .milliseconds(90))
    }

    private func searchOffsetAtTop() -> Int {
        let clip = scrollView.contentView.bounds
        if let indexedDocument {
            let row = Int(max(0, clip.minY - textView.textContainerInset.height) / indexedRowHeight)
            return indexedDocument.index.offset(ofLine: min(row + 1, indexedDocument.index.count))
        }
        let visible = textView.visibleRect
        let origin = textView.textContainerOrigin
        guard visible.minY > origin.y, !visible.isEmpty else { return 0 }
        return textView.characterIndexForInsertion(at: NSPoint(x: max(origin.x, visible.minX), y: visible.minY))
    }

    private func scheduleSearch(startingAt offset: Int, delay: Duration) {
        searchTask?.cancel()
        searchTask = nil
        searchNeighbors = nil
        guard !searchQuery.isEmpty, searchQuery.utf16.count <= PreviewTextSearch.maximumQueryLength,
              let source = searchSource else { updateSearchControls(); return }
        let query = searchQuery
        searchTask = Task { [weak self] in
            do {
                if delay > .zero { try await Task.sleep(for: delay) }
                let match = try await Self.searchOffMain { try PreviewTextSearch.first(in: source, query: query, startingAt: offset) }
                try Task.checkCancellation()
                guard self != nil else { return }
                if let match {
                    if self?.searchMatch != match {
                        self?.showSearchMatch(match)
                    }
                    let neighbors = try await Self.searchOffMain {
                        try PreviewTextSearch.neighbors(in: source, query: query, around: match)
                    }
                    try Task.checkCancellation()
                    self?.searchNeighbors = neighbors
                } else {
                    self?.searchMatch = nil
                    self?.paintSearchMatch()
                }
                self?.searchTask = nil
                self?.updateSearchControls()
            } catch {}
        }
        updateSearchControls()
    }

    nonisolated private static func searchOffMain<T: Sendable>(_ operation: @escaping @Sendable () throws -> T) async throws -> T {
        let worker = Task.detached(priority: .userInitiated, operation: operation)
        return try await withTaskCancellationHandler { try await worker.value } onCancel: { worker.cancel() }
    }

    private func updateSearchControls() {
        previousMatchButton.isEnabled = searchNeighbors?.previous != nil
        nextMatchButton.isEnabled = searchNeighbors?.next != nil
        editorPreviousMatchButton?.isEnabled = previousMatchButton.isEnabled
        editorNextMatchButton?.isEnabled = nextMatchButton.isEnabled
        updateSearchStatus()
    }

    private func updateSearchStatus() {
        let status: String
        if searchQuery.isEmpty {
            status = searchField.mirrorsHostedEditorFocus ? "Search active" : ""
        } else if searchMatch != nil {
            status = searchField.mirrorsHostedEditorFocus ? "↑ ↓ Matches" : ""
        } else if searchQuery.utf16.count > PreviewTextSearch.maximumQueryLength {
            status = "Search text too long"
        } else if searchTask != nil || !searchSourceComplete {
            status = "Searching…"
        } else {
            status = "No matches"
        }
        if searchStatus.stringValue != status { searchStatus.stringValue = status }
    }

    @objc private func goToPreviousMatch(_ sender: NSButton?) {
        if sender != nil { releaseSearchEditorAfterClick() }
        goToMatch(searchNeighbors?.previous)
    }
    @objc private func goToNextMatch(_ sender: NSButton?) {
        if sender != nil { releaseSearchEditorAfterClick() }
        goToMatch(searchNeighbors?.next)
    }

    private func releaseSearchEditorAfterClick() {
        releaseFinderSearchFocus()
        if isEditingSearch { window?.makeFirstResponder(textView) }
        updateSearchFocusAppearance()
    }

    private func goToMatch(_ match: NSRange?) {
        guard let match, let source = searchSource else { return }
        searchTask?.cancel()
        searchNeighbors = nil
        let query = searchQuery
        showSearchMatch(match)
        searchTask = Task { [weak self] in
            do {
                let neighbors = try await Self.searchOffMain {
                    try PreviewTextSearch.neighbors(in: source, query: query, around: match)
                }
                try Task.checkCancellation()
                self?.searchNeighbors = neighbors
                self?.searchTask = nil
                self?.updateSearchControls()
            } catch {}
        }
        updateSearchControls()
    }

    private func showSearchMatch(_ match: NSRange) {
        cancelSearchReveal()
        searchMatch = match
        let clip = scrollView.contentView
        let isIndexed = indexedDocument != nil
        if let row = indexedDocument?.index.lineNumber(at: match.location) {
            let y = CGFloat(row - 1) * indexedRowHeight + textView.textContainerInset.height + indexedRowHeight / 2
            let target = NSPoint(x: clip.bounds.minX, y: y - clip.bounds.height / 2)
            // Install the new text window before changing the clip origin.
            // AppKit must not lay out the old window at the distant new offset.
            updateIndexedWindow(scrollTo: target)
        }
        paintSearchMatch()
        updateSearchControls()
        guard let manager = textView.textLayoutManager, let content = manager.textContentManager,
              let local = paintedSearchMatch, let source = textView.textStorage?.mutableString else { return }
        let anchor = source.rangeOfComposedCharacterSequence(at: local.location)
        guard let range = textRange(for: anchor, contentManager: content) else { return }

        // Layout the destination first; an off-screen text segment may
        // otherwise be expressed in estimated coordinates. Only request the
        // first glyph cluster, not the intervening document or the whole match.
        manager.ensureLayout(for: range)
        if !isIndexed {
            textView.scrollRangeToVisible(anchor)
        }
        if let segment = searchSegment(in: range, manager: manager) {
            alignSearchSegment(segment, centerVertically: !isIndexed)
        }
        let viewport = manager.textViewportLayoutController
        viewport.layoutViewport()
        // Neighboring fragments can change the estimated origin as they are
        // laid out. Recheck once, after enumeration and before painting.
        if let segment = searchSegment(in: range, manager: manager),
           alignSearchSegment(segment, centerVertically: !isIndexed) {
            viewport.layoutViewport()
        }
        textView.needsDisplay = true
        scheduleViewportFeatures()
        if !isIndexed, isSoftWrappingEnabled { reconcileWrappedSearch(match) }
    }

    @objc private func cancelSearchReveal() {
        searchRevealTask?.cancel()
        searchRevealTask = nil
    }

    private func reconcileWrappedSearch(_ match: NSRange) {
        // The layout of many long paragraphs can continue changing their
        // absolute positions after the initial jump. Keep the source anchor
        // briefly, without fighting scrolling or newer search input.
        searchRevealTask = Task { [weak self] in
            for delay in [20, 45, 90, 180] {
                do { try await Task.sleep(for: .milliseconds(delay)) } catch { return }
                guard !Task.isCancelled, let self, self.searchMatch == match,
                      self.indexedDocument == nil else { return }
                self.reconcileWrappedSearchPosition()
            }
            self?.searchRevealTask = nil
        }
    }

    private func reconcileWrappedSearchPosition() {
        guard let local = paintedSearchMatch, let source = textView.textStorage?.mutableString,
              let manager = textView.textLayoutManager, let content = manager.textContentManager else { return }
        let anchor = source.rangeOfComposedCharacterSequence(at: local.location)
        guard let range = textRange(for: anchor, contentManager: content) else { return }
        let viewport = manager.textViewportLayoutController
        let isLaidOutInViewport = viewport.viewportRange.map {
            $0.location.compare(range.location) != .orderedDescending &&
                $0.endLocation.compare(range.endLocation) != .orderedAscending
        } ?? false
        if isLaidOutInViewport, let segment = searchSegment(in: range, manager: manager),
           textView.visibleRect.intersects(segment) { return }

        manager.ensureLayout(for: range)
        if !isLaidOutInViewport {
            // Ask TextKit to make this source location the viewport's anchor
            // when its estimates have led it to lay out a different paragraph.
            let top = viewport.relocateViewport(to: range.location)
            if top.isFinite {
                let clip = scrollView.contentView
                let origin = NSPoint(x: clip.bounds.minX, y: top + textView.textContainerOrigin.y)
                clip.scroll(to: clip.constrainBoundsRect(NSRect(origin: origin, size: clip.bounds.size)).origin)
                scrollView.reflectScrolledClipView(clip)
                viewport.layoutViewport()
            }
        }
        if let segment = searchSegment(in: range, manager: manager) {
            alignSearchSegment(segment, centerVertically: true)
        }
        viewport.layoutViewport()
        if let segment = searchSegment(in: range, manager: manager),
           alignSearchSegment(segment, centerVertically: true) {
            viewport.layoutViewport()
        }
        textView.needsDisplay = true
        scheduleViewportFeatures()
    }

    private func searchSegment(in range: NSTextRange, manager: NSTextLayoutManager) -> NSRect? {
        var result: NSRect?
        manager.enumerateTextSegments(in: range, type: .standard) { _, rect, _, _ in
            // Do not change the clip bounds from inside TextKit's enumeration.
            if !rect.isEmpty, rect.minX.isFinite, rect.minY.isFinite, rect.maxX.isFinite, rect.maxY.isFinite {
                let origin = self.textView.textContainerOrigin
                result = rect.offsetBy(dx: origin.x, dy: origin.y)
            }
            return false
        }
        // A segment can carry earlier viewport geometry after neighboring
        // paragraphs are realized. Get the vertical position again directly
        // from the matching line in its current layout fragment.
        if let fragment = manager.textLayoutFragment(for: range.location), fragment.state == .layoutAvailable,
           let line = fragment.textLineFragment(for: range.location, isUpstreamAffinity: false) {
            let lineY = fragment.layoutFragmentFrame.minY + line.typographicBounds.minY + textView.textContainerOrigin.y
            if lineY.isFinite, line.typographicBounds.height > 0 {
                if var rect = result {
                    rect.origin.y = lineY
                    rect.size.height = line.typographicBounds.height
                    result = rect
                } else {
                    result = NSRect(x: textView.visibleRect.minX, y: lineY, width: 1, height: line.typographicBounds.height)
                }
            }
        }
        return result
    }

    @discardableResult
    private func alignSearchSegment(_ segment: NSRect, centerVertically: Bool) -> Bool {
        let clip = scrollView.contentView
        let rect = clip.convert(segment, from: textView)
        var bounds = clip.bounds
        if rect.minX < bounds.minX {
            bounds.origin.x = rect.minX - 8
        } else if rect.maxX > bounds.maxX {
            bounds.origin.x = rect.maxX - bounds.width + 8
        }
        if centerVertically { bounds.origin.y = rect.midY - bounds.height / 2 }
        let origin = clip.constrainBoundsRect(bounds).origin
        guard abs(origin.x - clip.bounds.minX) > 0.5 || abs(origin.y - clip.bounds.minY) > 0.5 else { return false }
        clip.scroll(to: origin)
        scrollView.reflectScrolledClipView(clip)
        return true
    }

    private func paintSearchMatch(force: Bool = false) {
        guard let storage = textView.textStorage else { return }
        let windowRange = NSRange(location: windowOffset, length: storage.length)
        let local = searchMatch.map { NSIntersectionRange($0, windowRange) }.flatMap { intersection in
            intersection.length > 0 ? NSRange(location: intersection.location - windowOffset, length: intersection.length) : nil
        }
        let prior = paintedSearchMatch
        paintedSearchMatch = local
        guard force || prior != local else { return }
        guard prior != nil || local != nil else { return }
        let color = activeTheme.background == VSCode2026Theme.dark.background
            ? NSColor(srgbRed: 0.39, green: 0.29, blue: 0.13, alpha: 1)
            : NSColor(srgbRed: 1, green: 0.87, blue: 0.50, alpha: 1)
        if let prior, prior != local, NSMaxRange(prior) <= storage.length {
            // A single transaction with two disjoint edits makes TextKit
            // invalidate the entire span between them.
            editStyleStorage { $0.removeAttribute(.backgroundColor, range: prior) }
        }
        if let local {
            editStyleStorage { $0.addAttribute(.backgroundColor, value: color, range: local) }
        }
    }

    func reset(message: String = "Loading preview…") {
        endSearch()
        dismissAboutCard()
        displayPlainText(message, requiresSoftWrap: false, numberedSource: "")
        scrollView.contentView.scroll(to: .zero)
    }

    func replace(with first: HighlightedChunk) {
        displayPlainText(first.text, requiresSoftWrap: TextLayoutPolicy.requiresSoftWrap(first.text))
        appendHighlightBatch(HighlightedRangeBatch(
            range: NSRange(location: 0, length: (first.text as NSString).length),
            spans: first.spans
        ))
    }

    func append(_ chunk: HighlightedChunk) {
        guard let storage = textView.textStorage else { return }
        let offset = storage.length
        storage.append(NSAttributedString(string: chunk.text, attributes: storageBaseAttributes))
        let spans = chunk.spans.map {
            TokenSpan(offset + $0.range.location, $0.range.length, $0.kind)
        }
        appendHighlightBatch(HighlightedRangeBatch(
            range: NSRange(location: offset, length: (chunk.text as NSString).length),
            spans: spans
        ))
    }

    func appendTruncationNotice(fileSize: UInt64) {
        let size = ByteCountFormatter.string(fromByteCount: Int64(fileSize), countStyle: .file)
        let text = "\n\nPreview truncated for performance. File size: \(size).\n"
        append(HighlightedChunk(
            text: text,
            spans: [TokenSpan(0, (text as NSString).length, .comment)]
        ))
    }

    func displayPlainText(_ text: String, requiresSoftWrap: Bool, numberedSource: String? = nil) {
        removeIndexedSurface()
        suspendViewportFeatures()
        viewportFeaturesSuspended = false
        viewportSession = nil
        installedHighlightWindow = nil
        activeHighlightRange = nil
        paintedStorageRange = nil
        lastVisibleHighlightRange = nil
        noticeHighlight = nil
        lineIndex = nil
        lineGutter.rows = []
        configureNumberedSource(numberedSource ?? text)
        // Size once per document so the async index does not trigger a second
        // layout pass or move the divider when its results arrive.
        tokenIndex.reset()
        isHighlightingLimited = false
        configureSoftWrapping(requiresSoftWrap)
        textView.textStorage?.setAttributedString(NSAttributedString(
            string: text,
            attributes: [.font: cachedRegularFont, .foregroundColor: Self.previewPlainColor]
        ))
        paintedSearchMatch = nil
        paintSearchMatch()
        firstViewportValidationPending = true
        prepareLineIndexIfNeeded()
    }

    private func configureNumberedSource(_ source: String) {
        lineNumberSource = source
        sourceLength = source.utf16.count
        let digits = max(3, String(sourceLength + 1).count)
        let width = (String(repeating: "0", count: digits) as NSString).size(withAttributes: [.font: gutterFont]).width
        expandedGutterWidth = ceil(width) + 12
        updateGutterVisibility()
    }

    func finishLoadingText(_ text: String, source: String, wraps: Bool, index: LogicalLineIndex?,
                           notice: HighlightedRangeBatch?, preservingPrefix: Bool) {
        let priorText = preservingPrefix ? textView.string : ""
        let compatible = preservingPrefix && text.utf16.starts(with: priorText.utf16)
        let origin = compatible ? scrollView.contentView.bounds.origin : .zero
        let selection = compatible ? textView.selectedRange() : NSRange(location: 0, length: 0)
        if let index {
            suspendViewportFeatures()
            viewportFeaturesSuspended = false
            viewportSession = nil
            configureNumberedSource(source)
            lineIndex = index
            indexedDocument = IndexedDocument(source: source, display: text as NSString, index: index, notice: notice)
            updatingIndexedSurface = true
            scrollView.documentView = indexedSurface
            indexedSurface.addSubview(textView)
            textView.isVerticallyResizable = false
            textView.autoresizingMask = []
            resizeIndexedSurface()
            scrollView.contentView.scroll(to: origin)
            updatingIndexedSurface = false
            updateIndexedWindow(force: true, selection: selection)
        } else if compatible, isSoftWrappingEnabled == wraps, let storage = textView.textStorage {
            suspendViewportFeatures()
            viewportFeaturesSuspended = false
            viewportSession = nil
            clearWindowHighlights()
            lineIndex = nil
            configureNumberedSource(source)
            let suffix = (text as NSString).substring(from: storage.length)
            // Preserve the visible prefix and its selection, especially for a
            // giant wrapped paragraph where replacing it triggers extra layout.
            editStyleStorage { storage in
                storage.append(NSAttributedString(string: suffix, attributes: self.storageBaseAttributes))
                // Final tokens may cross the former EOF. Evict provisional fonts as well as colors.
                storage.setAttributes(self.storageBaseAttributes, range: NSRange(location: 0, length: priorText.utf16.count))
            }
            textView.setSelectedRange(selection)
            prepareLineIndexIfNeeded()
        } else {
            displayPlainText(text, requiresSoftWrap: wraps, numberedSource: source)
            if compatible { textView.setSelectedRange(selection) }
        }
        if compatible, index == nil {
            scrollView.contentView.scroll(to: origin)
            scrollView.reflectScrolledClipView(scrollView.contentView)
        }
        if index == nil { paintSearchMatch(force: true) }
    }

    private var indexedRowHeight: CGFloat {
        ceil(cachedRegularFont.ascender - cachedRegularFont.descender + cachedRegularFont.leading)
    }

    private func resizeIndexedSurface() {
        guard let indexedDocument else { return }
        let clip = scrollView.contentView.bounds
        // Keep the horizontal range stable. Eligible rows are bounded to 512
        // columns, but only grow to the width of actual windows when needed.
        let width = max(clip.width, indexedSurface.frame.width, textView.frame.width)
        let height = CGFloat(indexedDocument.index.count) * indexedRowHeight + 2 * textView.textContainerInset.height
        if indexedSurface.frame.size != NSSize(width: width, height: height) {
            indexedSurface.setFrameSize(NSSize(width: width, height: height))
        }
    }

    private func updateIndexedWindow(force: Bool = false, selection: NSRange? = nil, scrollTo target: NSPoint? = nil) {
        guard let doc = indexedDocument, !updatingIndexedSurface else { return }
        updatingIndexedSurface = true
        defer { updatingIndexedSurface = false }
        resizeIndexedSurface()
        let clip = scrollView.contentView
        let origin = target.map { clip.constrainBoundsRect(NSRect(origin: $0, size: clip.bounds.size)).origin }
            ?? clip.bounds.origin
        let rowHeight = indexedRowHeight
        let visibleFirst = min(doc.index.count, max(1, Int(max(0, origin.y - textView.textContainerInset.height) / rowHeight) + 1))
        let visibleLast = min(doc.index.count, visibleFirst + Int(ceil(clip.bounds.height / rowHeight)) + 1)
        guard force || visibleFirst < indexedRows.lowerBound || visibleLast >= indexedRows.upperBound
            || (indexedRows.lowerBound > 1 && visibleFirst - indexedRows.lowerBound < 8)
            || (indexedRows.upperBound <= doc.index.count && indexedRows.upperBound - visibleLast <= 8) else {
            if target != nil {
                clip.scroll(to: origin)
                scrollView.reflectScrolledClipView(clip)
            }
            return
        }
        let first = max(1, visibleFirst - 32)
        let end = min(doc.index.count + 1, visibleLast + 33)
        let oldSelection = textView.selectedRange()
        let globalSelection = selection ?? NSRange(location: windowOffset + oldSelection.location, length: oldSelection.length)
        windowOffset = doc.index.offset(ofLine: first)
        indexedRows = first..<end
        let range = NSRange(location: windowOffset, length: doc.index.offset(ofLine: end) - windowOffset)
        viewportHighlightTask?.cancel()
        viewportHighlightTask = nil
        requestedHighlightWindow = nil
        clearWindowHighlights()
        let paragraph = NSMutableParagraphStyle()
        paragraph.minimumLineHeight = rowHeight
        paragraph.maximumLineHeight = rowHeight
        var attributes = storageBaseAttributes
        attributes[.paragraphStyle] = paragraph
        textView.setFrameSize(NSSize(width: max(clip.bounds.width, textView.frame.width),
                                     height: CGFloat(end - first + 2) * rowHeight + 2 * textView.textContainerInset.height))
        textView.setFrameOrigin(NSPoint(x: 0, y: CGFloat(first - 1) * rowHeight))
        textView.textStorage?.setAttributedString(NSAttributedString(string: doc.display.substring(with: range), attributes: attributes))
        paintedSearchMatch = nil
        paintSearchMatch()
        noticeHighlight = localBatch(doc.notice)
        if let noticeHighlight { appendHighlightBatch(noticeHighlight); updateStoredNoticeColor() }
        if globalSelection.location >= range.location, NSMaxRange(globalSelection) <= NSMaxRange(range) {
            textView.setSelectedRange(NSRange(location: globalSelection.location - windowOffset, length: globalSelection.length))
        } else {
            textView.setSelectedRange(NSRange(location: 0, length: 0))
        }
        resizeIndexedSurface()
        clip.scroll(to: origin)
        scrollView.reflectScrolledClipView(clip)
        textView.needsLayout = true
        scheduleViewportFeatures()
    }

    private func clearWindowHighlights() {
        tokenIndex.reset()
        installedHighlightWindow = nil
        activeHighlightRange = nil
        paintedStorageRange = nil
        lastVisibleHighlightRange = nil
        noticeHighlight = nil
        lineGutter.rows = []
        isHighlightingLimited = false
    }

    private func removeIndexedSurface() {
        guard indexedDocument != nil else { return }
        indexedDocument = nil
        indexedRows = 1..<1
        windowOffset = 0
        textView.removeFromSuperview()
        scrollView.documentView = textView
        indexedSurface.setFrameSize(.zero)
        textView.setFrameOrigin(.zero)
        textView.isVerticallyResizable = true
    }

    private func materializeIndexedDocument() {
        guard let doc = indexedDocument else { return }
        let offset = windowOffset
        let selection = textView.selectedRange()
        let origin = scrollView.contentView.bounds.origin
        let session = viewportSession
        displayPlainText(doc.display as String, requiresSoftWrap: false, numberedSource: doc.source)
        if let session { startViewportHighlighting(session, initial: nil, notice: doc.notice) }
        textView.setSelectedRange(NSRange(location: offset + selection.location, length: selection.length))
        layoutSubtreeIfNeeded()
        scrollView.contentView.scroll(to: origin)
        scrollView.reflectScrolledClipView(scrollView.contentView)
    }

    private func localBatch(_ batch: HighlightedRangeBatch?) -> HighlightedRangeBatch? {
        guard let batch, let storage = textView.textStorage else { return nil }
        guard indexedDocument != nil else { return batch }
        let source = NSRange(location: windowOffset, length: storage.length)
        let intersection = NSIntersectionRange(batch.range, source)
        guard intersection.length > 0 else { return nil }
        return HighlightedRangeBatch(
            range: NSRange(location: intersection.location - windowOffset, length: intersection.length),
            spans: batch.spans.compactMap { span in
                let clip = NSIntersectionRange(span.range, intersection)
                return clip.length > 0 ? TokenSpan(clip.location - windowOffset, clip.length, span.kind) : nil
            }
        )
    }

    func startViewportHighlighting(_ session: ViewportHighlightSession, initial: HighlightedRangeBatch?,
                                   notice: HighlightedRangeBatch? = nil) {
        viewportSession = session
        if let layout = textView.textLayoutManager, let content = layout.textContentManager {
            layout.invalidateRenderingAttributes(for: content.documentRange)
        }
        let notice = localBatch(notice)
        noticeHighlight = notice
        if let initial {
            activeHighlightRange = initial.range
            appendHighlightBatch(initial)
        }
        if let notice { appendHighlightBatch(notice); updateStoredNoticeColor() }
        if let initial {
            // Text is already available; seed colors while the viewport settles.
            paintVisibleHighlight(NSRange(location: initial.range.location, length: min(initial.range.length, 2_048)),
                                  beforePresentation: true)
        }
        scheduleViewportFeatures()
    }

    func suspendViewportFeatures() {
        viewportFeaturesSuspended = true
        viewportHighlightTask?.cancel()
        viewportHighlightTask = nil
        requestedHighlightWindow = nil
        viewportSettleTask?.cancel()
        viewportSettleTask = nil
        lastClipBounds = nil
        lastScrollMovement = nil
        lineIndexTask?.cancel()
        lineIndexTask = nil
    }

    func resumeViewportFeatures() {
        viewportFeaturesSuspended = false
        prepareLineIndexIfNeeded()
        scheduleViewportFeatures()
    }

    @objc private func toggleLineNumbers(_ sender: NSButton) {
        lineNumbersEnabled = sender.state == .on
        updateGutterVisibility()
        if lineNumbersEnabled {
            prepareLineIndexIfNeeded()
        } else {
            lineIndexTask?.cancel()
            lineIndexTask = nil
            lineGutter.rows = []
        }
        scheduleViewportFeatures()
    }

    private func updateGutterVisibility() {
        lineGutterWidth.constant = lineNumbersEnabled ? expandedGutterWidth : 0
        lineGutter.isHidden = !lineNumbersEnabled
    }

    private func prepareLineIndexIfNeeded() {
        guard lineNumbersEnabled, !viewportFeaturesSuspended, sourceLength > 0,
              lineIndex == nil, lineIndexTask == nil, let lineNumberSource else { return }
        let worker = Task.detached(priority: .userInitiated) { try LogicalLineIndex(text: lineNumberSource) }
        lineIndexTask = Task { [weak self] in
            let result = await withTaskCancellationHandler { try? await worker.value } onCancel: { worker.cancel() }
            guard !Task.isCancelled, let self else { return }
            self.lineIndexTask = nil
            self.lineIndex = result
            self.scheduleViewportFeatures()
        }
    }

    private func updateGutterStyle() {
        lineGutter.font = gutterFont
        let dark = activeTheme == .dark
        lineGutter.color = NSColor(srgbRed: dark ? 0.62 : 0.42, green: dark ? 0.62 : 0.42,
                                   blue: dark ? 0.62 : 0.42, alpha: 1)
        lineGutter.dividerColor = NSColor(srgbRed: dark ? 0.34 : 0.76, green: dark ? 0.34 : 0.76,
                                          blue: dark ? 0.34 : 0.76, alpha: 1)
        lineGutter.background = activeTheme.background.nsColor
        lineGutter.needsDisplay = true
    }

    private var gutterFont: NSFont { .monospacedDigitSystemFont(ofSize: 11, weight: .regular) }

    var visibleLineNumbers: [Int] { lineGutter.rows.map(\.number) }

    private var isScrollInMotion: Bool {
        guard let lastScrollMovement else { return false }
        return lastScrollMovement.duration(to: .now) < .milliseconds(90)
    }

    @objc private func clipBoundsChanged() {
        guard !updatingIndexedSurface else { return }
        updateIndexedWindow()
        guard !viewportFeaturesSuspended, viewportSession != nil || lineNumbersEnabled else { return }
        let bounds = scrollView.contentView.bounds
        guard bounds != lastClipBounds else { return }
        if bounds.minY != (lastClipBounds?.minY ?? 0) { lastScrollMovement = .now }
        lastClipBounds = bounds
        scheduleViewportFeatures()

        // Thumb tracking can sample estimated TextKit geometry before the final
        // visible fragments are positioned. Reconcile once input goes quiet,
        // even if AppKit sends no further bounds change after mouse-up.
        viewportSettleTask?.cancel()
        viewportSettleTask = Task { [weak self] in
            for (attempt, delay) in [120, 100, 240].enumerated() {
                do { try await Task.sleep(for: .milliseconds(delay)) } catch { return }
                guard !Task.isCancelled, let self, !self.viewportFeaturesSuspended,
                      let manager = self.textView.textLayoutManager else { return }
                let controller = manager.textViewportLayoutController
                let translated = self.textView.visibleRect.offsetBy(dx: -self.textView.textContainerOrigin.x,
                                                                    dy: -self.textView.textContainerOrigin.y)
                if controller.viewportRange == nil ||
                    (attempt == 0 && !controller.viewportBounds.intersects(translated)) {
                    controller.layoutViewport()
                }
                if attempt > 0, self.searchMatch != nil, !self.isScrollInMotion {
                    self.repairVisibleSearchViewport(manager)
                }
                // Layout itself can move the clip view and replace this task.
                guard !Task.isCancelled else { return }
                self.updateViewportFeatures(manager)
            }
            self?.viewportSettleTask = nil
        }
    }

    override func layout() {
        super.layout()
        updateIndexedWindow()
        scheduleViewportFeatures()
    }

    private func scheduleViewportFeatures() {
        guard !viewportFeaturesSuspended,
              viewportSession != nil || lineNumbersEnabled,
              lineNumbersEnabled || !isScrollInMotion else { return }
        guard !viewportFeaturesScheduled else { return }
        viewportFeaturesScheduled = true
        Task { @MainActor [weak self] in
            await Task.yield()
            guard let self else { return }
            self.viewportFeaturesScheduled = false
            guard !self.viewportFeaturesSuspended, self.lineNumbersEnabled || !self.isScrollInMotion,
                  let manager = self.textView.textLayoutManager else { return }
            if manager.textViewportLayoutController.viewportRange == nil {
                manager.textViewportLayoutController.layoutViewport()
            }
            self.updateViewportFeatures(manager)
        }
    }

    private func updateViewportFeatures(_ manager: NSTextLayoutManager) {
        let controller = manager.textViewportLayoutController
        guard !viewportFeaturesSuspended, let viewport = controller.viewportRange,
              let contentManager = manager.textContentManager else { return }
        let origin = textView.textContainerOrigin
        let visible = textView.visibleRect.offsetBy(dx: -origin.x, dy: -origin.y)
        var visibleOffsets: NSRange?
        var rows: [LineNumberGutter.Row] = []
        var foundVisibleFragment = false

        manager.enumerateTextLayoutFragments(from: viewport.location, options: [.ensuresExtraLineFragment]) { fragment in
            if fragment.rangeInElement.location.compare(viewport.endLocation) == .orderedDescending { return false }
            guard fragment.state == .layoutAvailable else { return true }
            let frame = fragment.layoutFragmentFrame
            if frame.minY >= visible.maxY { return false }
            guard frame.maxY > visible.minY,
                  let fragmentRange = self.nsRange(for: fragment.rangeInElement, contentManager: contentManager) else { return true }
            foundVisibleFragment = true
            let lines = fragment.textLineFragments

            // The first visual line of a large paragraph may be thousands of
            // rows above the viewport. Share the lookup between the gutter and
            // highlighting; neither needs to walk the wrapped rows.
            func firstLineEnding(after y: CGFloat) -> Int {
                var low = 0
                var high = lines.count
                while low < high {
                    let middle = low + (high - low) / 2
                    if frame.minY + lines[middle].typographicBounds.maxY <= y { low = middle + 1 } else { high = middle }
                }
                return low
            }
            guard !lines.isEmpty else { return true }
            let firstVisible = firstLineEnding(after: visible.minY)

            if self.lineNumbersEnabled, let lineIndex = self.lineIndex,
               self.windowOffset + fragmentRange.location <= self.sourceLength, firstVisible < lines.count {
                let firstLine = lines[firstVisible]
                let y = frame.minY + firstLine.typographicBounds.minY
                if y < visible.maxY {
                    let number = lineIndex.lineNumber(at: self.windowOffset + fragmentRange.location)
                    if rows.last?.number != number {
                        let labelHeight = self.lineGutter.font.ascender - self.lineGutter.font.descender
                        var centeredY = y + (firstLine.typographicBounds.height - labelHeight) / 2
                        // If only a sliver of the top wrapped row is visible,
                        // use the next row of the same source line for its label.
                        if centeredY < visible.minY, firstVisible + 1 < lines.count {
                            let next = lines[firstVisible + 1].typographicBounds
                            let nextY = frame.minY + next.minY
                            if nextY + next.height <= visible.maxY {
                                centeredY = nextY + (next.height - labelHeight) / 2
                            }
                        }
                        let position = self.lineGutter.convert(NSPoint(x: 0, y: centeredY + origin.y), from: self.textView)
                        rows.append(.init(number: number, y: position.y))
                    }
                }
            }

            guard self.viewportSession != nil else { return true }
            var range = fragmentRange
            if lines.count > 1, let elementRange = fragment.textElement?.elementRange,
               let element = self.nsRange(for: elementRange, contentManager: contentManager) {
                // A TextKit paragraph can cover a whole minified document.
                // Take just its visible wrapped fragments, not the entire line.
                let first = lines[min(firstVisible, lines.count - 1)].characterRange
                let last = lines[min(firstLineEnding(after: visible.maxY), lines.count - 1)].characterRange
                range = NSIntersectionRange(fragmentRange, NSRange(
                    location: element.location + first.location, length: max(0, NSMaxRange(last) - first.location)
                ))
            }
            if range.length > 0 { visibleOffsets = visibleOffsets.map { NSUnionRange($0, range) } ?? range }
            return true
        }
        if lineNumbersEnabled, foundVisibleFragment { lineGutter.rows = rows }
        if visibleOffsets == nil, viewportSession != nil,
           let range = nsRange(for: viewport, contentManager: contentManager),
           range.length <= PreviewPolicy.initialHighlightUTF16Length {
            // The range can already describe the new viewport while its
            // fragments still report estimated or old coordinates after a jump.
            // A small range is safe to use as-is. A huge wrapped paragraph still
            // needs the visual line lookup above to pick the right part of it.
            visibleOffsets = range
        }
        if let offsets = visibleOffsets {
            lastVisibleHighlightRange = offsets
            updateViewportHighlighting(for: offsets)
            paintVisibleHighlight(offsets)
        }
    }

    private func updateViewportHighlighting(for offsets: NSRange) {
        let global = NSRange(location: windowOffset + offsets.location, length: offsets.length)
        guard let session = viewportSession, let window = session.window(around: global),
              window != requestedHighlightWindow else { return }
        viewportHighlightTask?.cancel()
        if window == installedHighlightWindow {
            requestedHighlightWindow = nil
            viewportHighlightTask = nil
            return
        }
        requestedHighlightWindow = window
        viewportHighlightTask = Task { [weak self] in
            let batch = try? await session.highlight(window)
            guard !Task.isCancelled, let self, self.requestedHighlightWindow == window else { return }
            self.requestedHighlightWindow = nil
            self.viewportHighlightTask = nil
            if let batch {
                self.installViewportHighlight(batch)
                self.installedHighlightWindow = window
            }
        }
    }

    private func installViewportHighlight(_ batch: HighlightedRangeBatch) {
        guard let batch = localBatch(batch) else { return }
        tokenIndex.reset()
        isHighlightingLimited = false
        activeHighlightRange = batch.range
        if let noticeHighlight { appendHighlightBatch(noticeHighlight) }
        appendHighlightBatch(batch)
        if let lastVisibleHighlightRange { paintVisibleHighlight(lastVisibleHighlightRange) }
    }

    private func editStyleStorage(_ edit: (NSTextStorage) -> Void) {
        guard let storage = textView.textStorage, let content = textView.textLayoutManager?.textContentManager else { return }
        content.performEditingTransaction {
            storage.beginEditing()
            edit(storage)
            storage.endEditing()
        }
    }

    private func updateStoredNoticeColor() {
        guard let noticeHighlight else { return }
        editStyleStorage { self.applyTokenStyles(in: noticeHighlight.range, storage: $0) }
    }

    private func applyTokenStyles(in range: NSRange, storage: NSTextStorage) {
        tokenIndex.forEachSpan(intersecting: range) { span in
            let intersection = NSIntersectionRange(range, span.range)
            guard intersection.length > 0, let attributes = tokenRenderingAttributes[span.kind] else { return }
            storage.addAttributes(attributes, range: intersection)
            if span.kind == .heading { storage.addAttribute(.font, value: cachedHeadingFont, range: intersection) }
        }
    }

    private func paintVisibleHighlight(_ visible: NSRange, beforePresentation: Bool = false) {
        guard let activeHighlightRange else { return }
        // TextKit edits can cause layout work even for attributes. Keep edits
        // off the input path; the settle task applies the final viewport once
        // the scroll pauses. Previously styled text is left intact meanwhile.
        if !beforePresentation, isScrollInMotion { return }
        let onscreen = NSIntersectionRange(visible, activeHighlightRange)
        guard onscreen.length > 0 else { return }
        if let paintedStorageRange,
           NSIntersectionRange(onscreen, paintedStorageRange) == onscreen,
           NSIntersectionRange(activeHighlightRange, paintedStorageRange) == paintedStorageRange { return }

        // A small guard band lets normal scrolling reuse already styled text.
        // State and token lookahead cover much more than we have to repaint.
        guard let source = textView.textStorage?.mutableString else { return }
        var start = max(activeHighlightRange.location, onscreen.location - 4_096)
        var end = min(NSMaxRange(activeHighlightRange), NSMaxRange(onscreen) + 4_096)
        // Chunk and line boundaries are already valid. Align the guard band's
        // arbitrary cut points as well, so no style splits a UTF-16 pair.
        if start > activeHighlightRange.location, (0xDC00...0xDFFF).contains(source.character(at: start)) { start -= 1 }
        if end < NSMaxRange(activeHighlightRange), (0xDC00...0xDFFF).contains(source.character(at: end)) { end += 1 }
        let target = NSRange(location: start, length: end - start)
        let previous = paintedStorageRange
        paintedStorageRange = target
        // Do not hand TextKit one edit spanning a distant old and new viewport.
        // Real content-manager edits notify the native text view of paint changes
        // even after AppKit has drawn the scrollbar's initial plain viewport.
        if let previous, NSIntersectionRange(previous, target).length > 0 {
            editStyleStorage { storage in
                for removed in self.difference(previous, subtracting: target) {
                    self.clearViewportStyles(in: removed, storage: storage)
                }
                for added in self.difference(target, subtracting: previous) {
                    self.applyTokenStyles(in: added, storage: storage)
                }
            }
        } else {
            if let previous { editStyleStorage { self.clearViewportStyles(in: previous, storage: $0) } }
            editStyleStorage { self.applyTokenStyles(in: target, storage: $0) }
        }
        if searchMatch != nil, !beforePresentation, let manager = textView.textLayoutManager {
            repairVisibleSearchViewport(manager)
        }
    }

    private func repairVisibleSearchViewport(_ manager: NSTextLayoutManager) {
        let viewport = manager.textViewportLayoutController
        let visible = textView.visibleRect
        guard !visible.isEmpty else { return }
        let origin = textView.textContainerOrigin
        let bounds = visible.offsetBy(dx: -origin.x, dy: -origin.y)
        guard !hasVisibleFragmentCoverage(manager, bounds: bounds) else { return }

        // The viewport's range and bounds can still describe the right
        // destination while its realized fragments were discarded by a text
        // storage edit. Resolve layout by the current visible rect, not by
        // the cached text range, and ask AppKit to redraw that region.
        manager.ensureLayout(for: bounds)
        viewport.layoutViewport()
        textView.setNeedsDisplay(visible)
    }

    private func hasVisibleFragmentCoverage(_ manager: NSTextLayoutManager, bounds: CGRect) -> Bool {
        guard let viewport = manager.textViewportLayoutController.viewportRange else { return false }
        let tolerance: CGFloat = 2
        let start = max(0, bounds.minY)
        var coveredEnd = start
        var reachedDocumentEnd = false
        let documentEnd = manager.documentRange.endLocation
        manager.enumerateTextLayoutFragments(from: viewport.location) { fragment in
            guard fragment.rangeInElement.location.compare(viewport.endLocation) != .orderedDescending else { return false }
            guard fragment.state == .layoutAvailable else { return true }
            let frame = fragment.layoutFragmentFrame
            guard frame.maxY >= start - tolerance else { return true }
            guard frame.minY <= coveredEnd + tolerance else { return false }
            coveredEnd = max(coveredEnd, frame.maxY)
            reachedDocumentEnd = fragment.rangeInElement.endLocation.compare(documentEnd) != .orderedAscending
            return coveredEnd < bounds.maxY - tolerance && !reachedDocumentEnd
        }
        return coveredEnd >= bounds.maxY - tolerance || reachedDocumentEnd
    }

    private func clearViewportStyles(in range: NSRange, storage: NSTextStorage) {
        // Most lexers use only paint attributes; do not dirty font metrics for
        // all the other formats when evicting an old color window.
        storage.addAttribute(.foregroundColor, value: Self.previewPlainColor, range: range)
        if viewportSession?.canStyleHeadings == true {
            storage.addAttribute(.font, value: cachedRegularFont, range: range)
        }
    }

    private func difference(_ range: NSRange, subtracting other: NSRange) -> [NSRange] {
        // The caller has checked that the intervals overlap.
        var result: [NSRange] = []
        if range.location < other.location {
            result.append(NSRange(location: range.location, length: other.location - range.location))
        }
        if NSMaxRange(range) > NSMaxRange(other) {
            result.append(NSRange(location: NSMaxRange(other), length: NSMaxRange(range) - NSMaxRange(other)))
        }
        return result
    }

    @discardableResult
    func appendHighlightBatch(_ batch: HighlightedRangeBatch) -> Bool {
        guard let storage = textView.textStorage else { return false }
        let documentRange = NSRange(location: 0, length: storage.length)
        guard NSIntersectionRange(documentRange, batch.range) == batch.range else { return false }
        let result = tokenIndex.append(batch, maximumCount: maximumHighlightSpans)
        if result.appendedCount > 0, viewportSession == nil {
            applyHeadingFonts(in: batch.range)
            // TextKit 2 can cache the base attributes in fragments created before an
            // asynchronous highlight batch arrives. Invalidate that cache, then
            // reinstall the attributes synchronously so visible fragments recolor now
            // while the validator remains the lazy fallback for later fragments.
            applyRenderingAttributes(in: batch.range)
        }
        if !result.hasRemainingCapacity { isHighlightingLimited = true }
        return result.hasRemainingCapacity
    }

    var highlightedTokenCount: Int { tokenIndex.count }
    var renderedFontSize: CGFloat { cachedRegularFont.pointSize }

    func foregroundColor(atUTF16Offset offset: Int) -> NSColor {
        foregroundAndFont(atUTF16Offset: offset).color
    }

    func foregroundAndFont(atUTF16Offset offset: Int) -> (color: NSColor, font: NSFont) {
        var color = baseRenderingAttributes[.foregroundColor] as? NSColor ?? activeTheme.foreground.nsColor
        let storageFont = textView.textStorage.flatMap { storage -> NSFont? in
            guard offset >= 0, offset < storage.length else { return nil }
            return storage.attribute(.font, at: offset, effectiveRange: nil) as? NSFont
        }
        let font = storageFont ?? cachedRegularFont
        tokenIndex.forEachSpan(intersecting: NSRange(location: offset, length: 1)) { span in
            if let tokenColor = tokenRenderingAttributes[span.kind]?[.foregroundColor] as? NSColor {
                color = tokenColor
            }
        }
        return (color, font)
    }

    @objc private func decreaseFontSize(_ sender: Any?) {
        adjustFontSize(by: -1)
    }

    @objc private func increaseFontSize(_ sender: Any?) {
        adjustFontSize(by: 1)
    }

    @objc private func selectThemeSegment(_ sender: NSSegmentedControl) {
        let segment = sender.selectedSegment
        guard Self.themeSegments.indices.contains(segment) else { return }
        setThemePreference(Self.themeSegments[segment])
    }

    func setThemePreference(_ preference: PreviewThemePreference, persist: Bool = true) {
        themePreference = preference
        if persist {
            userDefaults.set(preference.rawValue, forKey: Self.themePreferenceDefaultsKey)
        }
        updateThemeButtonState()
        applyCurrentTheme()
    }

    func adjustFontSize(by steps: Int) {
        guard steps != 0 else { return }
        let requestedSize = fontSize + CGFloat(steps)
        let boundedSize = min(max(requestedSize, Self.minimumFontSize), Self.maximumFontSize)
        guard boundedSize != fontSize else {
            updateFontButtonState()
            return
        }

        fontSize = boundedSize
        applyFontSize()
        updateFontButtonState()
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if handlePreviewKeyEquivalent(event) { return true }
        return super.performKeyEquivalent(with: event)
    }

    private func handlePreviewKeyEquivalent(_ event: NSEvent) -> Bool {
        if handleFontSizeKeyEquivalent(event) { return true }
        let flags = event.modifierFlags.intersection([.command, .control, .option, .shift])
        guard flags == .command, event.charactersIgnoringModifiers?.lowercased() == "f" else { return false }
        return focusSearch()
    }

    private func handleFontSizeKeyEquivalent(_ event: NSEvent) -> Bool {
        let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        guard modifiers.contains(.command), !modifiers.contains(.control), !modifiers.contains(.option) else {
            return false
        }

        let characters = event.characters ?? ""
        let charactersIgnoringModifiers = event.charactersIgnoringModifiers ?? ""
        if characters == "+" || charactersIgnoringModifiers == "+" || charactersIgnoringModifiers == "=" {
            adjustFontSize(by: 1)
            return true
        }
        if characters == "-" || charactersIgnoringModifiers == "-" {
            adjustFontSize(by: -1)
            return true
        }
        return false
    }

    private func handleControlScroll(_ event: NSEvent) {
        let delta = event.scrollingDeltaY
        guard delta != 0 else {
            if event.phase.contains(.ended) || event.phase.contains(.cancelled) {
                preciseScrollAccumulator = 0
            }
            return
        }

        if event.hasPreciseScrollingDeltas {
            if event.phase.contains(.began) { preciseScrollAccumulator = 0 }
            preciseScrollAccumulator += delta
            let steps = Int(abs(preciseScrollAccumulator) / Self.preciseScrollStep)
            if steps > 0 {
                let direction = preciseScrollAccumulator > 0 ? 1 : -1
                adjustFontSize(by: direction * steps)
                preciseScrollAccumulator -= CGFloat(direction * steps) * Self.preciseScrollStep
            }
        } else {
            adjustFontSize(by: delta > 0 ? 1 : -1)
        }

        if event.phase.contains(.ended) || event.phase.contains(.cancelled) {
            preciseScrollAccumulator = 0
        }
    }

    private var storageBaseAttributes: [NSAttributedString.Key: Any] {
        [
            .font: cachedRegularFont,
            .foregroundColor: activeTheme.foreground.nsColor
        ]
    }

    private func configureSoftWrapping(_ enabled: Bool) {
        isSoftWrappingEnabled = enabled
        textView.isHorizontallyResizable = !enabled
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = enabled
        textView.textContainer?.containerSize = NSSize(
            width: enabled ? max(1, scrollView.contentSize.width) : CGFloat.greatestFiniteMagnitude,
            height: CGFloat.greatestFiniteMagnitude
        )
        scrollView.hasHorizontalScroller = !enabled
    }

    private func rebuildThemeCache() {
        activeTheme = currentTheme
        cachedRegularFont = NSFont.monospacedSystemFont(ofSize: fontSize, weight: .regular)
        cachedHeadingFont = NSFont.monospacedSystemFont(ofSize: fontSize, weight: .semibold)
        baseRenderingAttributes = [
            .foregroundColor: activeTheme.foreground.nsColor
        ]
        tokenRenderingAttributes = Dictionary(uniqueKeysWithValues: TokenKind.allCases.map { kind in
            (kind, [.foregroundColor: activeTheme.color(for: kind).nsColor])
        })
    }

    private func applyStorageFonts() {
        guard let storage = textView.textStorage, storage.length > 0 else { return }
        let documentRange = NSRange(location: 0, length: storage.length)
        storage.beginEditing()
        storage.addAttribute(.font, value: cachedRegularFont, range: documentRange)
        tokenIndex.forEachSpan(intersecting: documentRange) { span in
            guard span.kind == .heading else { return }
            storage.addAttribute(.font, value: cachedHeadingFont, range: span.range)
        }
        storage.endEditing()
    }

    private func applyHeadingFonts(in range: NSRange) {
        guard let storage = textView.textStorage, range.length > 0 else { return }
        var headingRanges: [NSRange] = []
        tokenIndex.forEachSpan(intersecting: range) { span in
            guard span.kind == .heading else { return }
            let intersection = NSIntersectionRange(span.range, range)
            guard intersection.length > 0 else { return }
            headingRanges.append(intersection)
        }
        guard !headingRanges.isEmpty else { return }
        storage.beginEditing()
        for headingRange in headingRanges {
            storage.addAttribute(.font, value: cachedHeadingFont, range: headingRange)
        }
        storage.endEditing()
    }

    private func validateRenderingAttributes(
        layoutManager: NSTextLayoutManager,
        fragment: NSTextLayoutFragment
    ) {
        guard
            let contentManager = layoutManager.textContentManager,
            let fragmentRange = nsRange(for: fragment.rangeInElement, contentManager: contentManager)
        else { return }

        if viewportSession == nil {
            applyRenderingAttributes(
                in: fragmentRange,
                layoutManager: layoutManager,
                contentManager: contentManager,
                schedulesViewportRefresh: false
            )
        } else if let paintedStorageRange,
                  NSIntersectionRange(paintedStorageRange, fragmentRange).length == 0 {
            // TextKit can place different fragments at the same clip position
            // as its estimates converge. Watch newly realized fragments too,
            // rather than relying only on clip-bounds notifications.
            scheduleViewportFeatures()
        }

        if firstViewportValidationPending {
            firstViewportValidationPending = false
            PreviewPerformance.event("FirstViewportValidated")
        }
    }

    private func textRange(
        for range: NSRange,
        contentManager: NSTextContentManager
    ) -> NSTextRange? {
        let documentStart = contentManager.documentRange.location
        guard
            range.location >= 0,
            range.length >= 0,
            let start = contentManager.location(documentStart, offsetBy: range.location),
            let end = contentManager.location(start, offsetBy: range.length)
        else { return nil }
        return NSTextRange(location: start, end: end)
    }

    private func nsRange(
        for textRange: NSTextRange,
        contentManager: NSTextContentManager
    ) -> NSRange? {
        let documentStart = contentManager.documentRange.location
        let location = contentManager.offset(from: documentStart, to: textRange.location)
        let length = contentManager.offset(from: textRange.location, to: textRange.endLocation)
        guard location >= 0, length >= 0 else { return nil }
        return NSRange(location: location, length: length)
    }

    private func applyRenderingAttributes(in range: NSRange) {
        guard
            let layoutManager = textView.textLayoutManager,
            let contentManager = layoutManager.textContentManager,
            let rangeToRender = textRange(for: range, contentManager: contentManager)
        else { return }
        layoutManager.invalidateRenderingAttributes(for: rangeToRender)
        applyRenderingAttributes(
            in: range,
            layoutManager: layoutManager,
            contentManager: contentManager,
            schedulesViewportRefresh: true
        )
    }

    private func applyRenderingAttributes(
        in range: NSRange,
        layoutManager: NSTextLayoutManager,
        contentManager: NSTextContentManager,
        schedulesViewportRefresh: Bool
    ) {
        guard
            range.length > 0,
            let rangeToRender = textRange(for: range, contentManager: contentManager)
        else { return }

        layoutManager.setRenderingAttributes(baseRenderingAttributes, for: rangeToRender)
        tokenIndex.forEachSpan(intersecting: range) { span in
            let intersection = NSIntersectionRange(span.range, range)
            guard
                intersection.length > 0,
                let tokenRange = textRange(for: intersection, contentManager: contentManager),
                let attributes = tokenRenderingAttributes[span.kind]
            else { return }
            layoutManager.setRenderingAttributes(attributes, for: tokenRange)
        }

        guard schedulesViewportRefresh else { return }

        let viewportController = layoutManager.textViewportLayoutController
        guard
            let viewport = viewportController.viewportRange,
            let viewportRange = nsRange(for: viewport, contentManager: contentManager)
        else {
            scheduleViewportRenderingRefresh()
            return
        }
        if NSIntersectionRange(viewportRange, range).length > 0 {
            scheduleViewportRenderingRefresh()
        }
    }

    private func invalidateAllRenderingAttributes() {
        guard
            let layoutManager = textView.textLayoutManager,
            let contentManager = layoutManager.textContentManager,
            let documentRange = nsRange(for: contentManager.documentRange, contentManager: contentManager),
            documentRange.length > 0
        else { return }
        layoutManager.invalidateRenderingAttributes(for: contentManager.documentRange)
        // Reinstall the attributes synchronously. This both refreshes fragments
        // that are already visible and leaves the validator as the lazy fallback
        // for fragments TextKit creates later.
        applyRenderingAttributes(
            in: documentRange,
            layoutManager: layoutManager,
            contentManager: contentManager,
            schedulesViewportRefresh: true
        )
    }

    private func scheduleViewportRenderingRefresh() {
        guard !viewportRenderingRefreshScheduled else { return }
        viewportRenderingRefreshScheduled = true
        Task { @MainActor [weak self] in
            await Task.yield()
            guard let self else { return }
            self.viewportRenderingRefreshScheduled = false
            self.viewportRenderingRefreshCount += 1
            if let layoutManager = self.textView.textLayoutManager {
                let viewportController = layoutManager.textViewportLayoutController
                if let viewportRange = viewportController.viewportRange {
                    layoutManager.ensureLayout(for: viewportRange)
                }
                viewportController.layoutViewport()
            }
            self.textView.needsDisplay = true
            self.scheduleViewportFeatures()
        }
    }

    private func applyFontSize() {
        let interval = PreviewPerformance.signposter.beginInterval("ApplyFontSize")
        defer {
            PreviewPerformance.signposter.endInterval("ApplyFontSize", interval)
        }
        let previousRowHeight = indexedRowHeight
        rebuildThemeCache()
        updateGutterStyle()
        if indexedDocument != nil {
            let clip = scrollView.contentView
            var origin = clip.bounds.origin
            origin.y *= indexedRowHeight / previousRowHeight
            updatingIndexedSurface = true
            resizeIndexedSurface()
            clip.scroll(to: origin)
            updatingIndexedSurface = false
            updateIndexedWindow(force: true)
            return
        }
        // Font is a layout-affecting attribute. TextKit 2 intentionally ignores
        // it in rendering attributes, which are only for paint-time styling.
        // Update NSTextStorage so both glyph metrics and drawing use the new size.
        applyStorageFonts()
        if viewportSession == nil {
            invalidateAllRenderingAttributes()
        } else {
            scheduleViewportRenderingRefresh()
        }
    }

    private func updateFontButtonState() {
        decreaseFontButton.isEnabled = fontSize > Self.minimumFontSize
        increaseFontButton.isEnabled = fontSize < Self.maximumFontSize
    }

    private func updateThemeButtonState() {
        themeControl.selectedSegment = Self.themeSegments.firstIndex(of: themePreference) ?? 2
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        guard !isApplyingTheme else { return }
        applyCurrentTheme()
    }

    private var currentTheme: VSCode2026Theme {
        switch themePreference {
        case .automatic:
            effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? .dark : .light
        case .light:
            .light
        case .dark:
            .dark
        }
    }

    private func applyCurrentTheme() {
        guard !isApplyingTheme else { return }
        isApplyingTheme = true
        defer { isApplyingTheme = false }

        let requestedAppearanceName: NSAppearance.Name?
        switch themePreference {
        case .automatic:
            requestedAppearanceName = nil
        case .light:
            requestedAppearanceName = .aqua
        case .dark:
            requestedAppearanceName = .darkAqua
        }
        if appearance?.name != requestedAppearanceName {
            appearance = requestedAppearanceName.flatMap(NSAppearance.init(named:))
        }

        rebuildThemeCache()
        updateGutterStyle()
        textView.backgroundColor = activeTheme.background.nsColor
        scrollView.backgroundColor = activeTheme.background.nsColor
        controlsBar.wantsLayer = true
        controlsBar.layer?.backgroundColor = activeTheme.background.nsColor.cgColor
        paintSearchMatch(force: true)
        if viewportSession != nil {
            if let painted = paintedStorageRange {
                editStyleStorage { self.applyTokenStyles(in: painted, storage: $0) }
            }
            updateStoredNoticeColor()
            // The appearance change also affects the unstyled text. Flush only
            // the viewport, not a document-wide color edit.
            scheduleViewportRenderingRefresh()
            return
        }
        invalidateAllRenderingAttributes()
    }

    deinit {
        searchRevealTask?.cancel()
        searchTask?.cancel()
        viewportHighlightTask?.cancel()
        viewportSettleTask?.cancel()
        lineIndexTask?.cancel()
        finderPanelWatch?.cancel()
        finderActivationWatch?.cancel()
        if let token = keyDownMonitor.value {
            NSEvent.removeMonitor(token)
        }
    }
}

@MainActor
private final class PreviewHoverRegion: NSView {
    var onEnter: (() -> Void)?
    var onExit: (() -> Void)?
    var isHovered = false
    private var hoverTrackingArea: NSTrackingArea?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverTrackingArea { removeTrackingArea(hoverTrackingArea) }
        let area = NSTrackingArea(
            rect: .zero,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        hoverTrackingArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        guard !isHiddenOrHasHiddenAncestor else { return }
        isHovered = true
        onEnter?()
    }

    override func mouseExited(with event: NSEvent) {
        guard !isHiddenOrHasHiddenAncestor else { return }
        isHovered = false
        onExit?()
    }
}

private extension ThemeRGBColor {
    var nsColor: NSColor {
        NSColor(
            srgbRed: CGFloat(red) / 255,
            green: CGFloat(green) / 255,
            blue: CGFloat(blue) / 255,
            alpha: 1
        )
    }
}
