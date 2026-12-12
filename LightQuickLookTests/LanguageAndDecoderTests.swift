import AppKit
import Carbon.HIToolbox
import Foundation
import XCTest
@testable import LightQuickLookCore

private final class SendableCounter: @unchecked Sendable {
    var value = 0
}

@MainActor
private final class SearchStorageEditRecorder: NSObject {
    var ranges: [NSRange] = []

    @objc func didProcessEditing(_ notification: Notification) {
        if let storage = notification.object as? NSTextStorage { ranges.append(storage.editedRange) }
    }
}

@MainActor
private final class SimulatedKeySearchWindow: NSWindow {
    // XCTest does not own the active app. This test injects local key
    // events and simulates the key-window status a real host would have.
    override var isKeyWindow: Bool { true }
}

final class LanguageAndDecoderTests: XCTestCase {
    @MainActor
    func testToolbarOrderAndAboutCardHover() async throws {
        let view = CodePreviewView(frame: NSRect(x: 0, y: 0, width: 800, height: 500))
        view.layoutSubtreeIfNeeded()
        let views = descendants(of: NSView.self, in: view)
        let order = ["previewSearch", "previousSearchMatch", "nextSearchMatch", "decreaseFontSize",
                     "increaseFontSize", "previewTheme", "lineNumbers", "aboutTrigger"]
        let controls = try order.map { identifier in
            try XCTUnwrap(views.first { $0.identifier?.rawValue == identifier })
        }
        let positions = controls.map { $0.convert($0.bounds, to: view).midX }
        XCTAssertEqual(positions, positions.sorted())
        XCTAssertEqual(Set(positions).count, order.count)

        let trigger = try XCTUnwrap(controls.last)
        XCTAssertFalse(trigger is NSButton)
        let card = try XCTUnwrap(views.first { $0.identifier?.rawValue == "aboutCard" })
        XCTAssertTrue(card.isHidden)
        let hover = try XCTUnwrap(NSEvent.enterExitEvent(
            with: .mouseEntered, location: .zero, modifierFlags: [], timestamp: 0,
            windowNumber: 0, context: nil, eventNumber: 0, trackingNumber: 0, userData: nil
        ))
        trigger.mouseEntered(with: hover)
        XCTAssertFalse(card.isHidden)
        view.layoutSubtreeIfNeeded()
        let triggerFrame = trigger.convert(trigger.bounds, to: view)
        XCTAssertEqual(card.frame.maxY, triggerFrame.minY, accuracy: 0.5)
        XCTAssertEqual(card.frame.maxX, triggerFrame.maxX, accuracy: 0.5)
        let content = try XCTUnwrap(descendants(of: NSStackView.self, in: card).first)
        let labels = content.arrangedSubviews.filter { !$0.isHidden }.compactMap { ($0 as? NSTextField)?.stringValue }
        let bundleVersion = Bundle(for: CodePreviewView.self).object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        XCTAssertEqual(labels, ["LightQuickLook", bundleVersion.map { "Version \($0)" } ?? "Version unavailable", "Yurii Ponomarenko"])
        let link = try XCTUnwrap(descendants(of: NSButton.self, in: card).first)
        let repositoryURL = "https://github.com/uponom/LightQuickLook"
        XCTAssertEqual(link.attributedTitle.string, repositoryURL)
        let center = link.convert(NSPoint(x: link.bounds.midX, y: link.bounds.midY), to: view)
        XCTAssertTrue(view.hitTest(center) === link)

        trigger.mouseExited(with: hover)
        card.mouseEntered(with: hover)
        try await Task.sleep(for: .milliseconds(250))
        XCTAssertFalse(card.isHidden, "Moving onto the card must keep it open")
        trigger.mouseEntered(with: hover)
        card.mouseExited(with: hover)
        try await Task.sleep(for: .milliseconds(250))
        XCTAssertFalse(card.isHidden, "Entry before exit must also keep the card open")
        trigger.mouseExited(with: hover)
        try await Task.sleep(for: .milliseconds(250))
        XCTAssertTrue(card.isHidden)
        trigger.mouseEntered(with: hover)
        view.reset()
        XCTAssertTrue(card.isHidden)

        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        view.repositoryPasteboard = pasteboard
        trigger.mouseEntered(with: hover)
        link.performClick(nil)
        XCTAssertEqual(pasteboard.string(forType: .string), repositoryURL)
        XCTAssertFalse(card.isHidden)
        let confirmation = try XCTUnwrap(descendants(of: NSTextField.self, in: card).first {
            $0.stringValue == "Link copied to clipboard."
        })
        XCTAssertFalse(confirmation.isHidden)
        view.reset()
        trigger.mouseEntered(with: hover)
        XCTAssertTrue(confirmation.isHidden)
    }

    @MainActor
    func testCodePreviewViewUsesTextKit2BeforeAndAfterContentChanges() throws {
        let view = CodePreviewView(frame: NSRect(x: 0, y: 0, width: 800, height: 500))
        let scrollView = try XCTUnwrap(descendants(of: NSScrollView.self, in: view).first)
        let textView = try XCTUnwrap(scrollView.documentView as? NSTextView)

        XCTAssertNotNil(textView.textLayoutManager)
        XCTAssertNotNil(textView.textContentStorage)

        view.replace(with: HighlightedChunk(
            text: #"{"enabled":true}"#,
            spans: [TokenSpan(1, 9, .property), TokenSpan(11, 4, .literal)]
        ))

        XCTAssertNotNil(textView.textLayoutManager)
        XCTAssertNotNil(textView.textContentStorage)
        XCTAssertEqual(textView.string, #"{"enabled":true}"#)
    }

    func testVSCode2026ThemesUseOfficialEditorColorsAndReadableTokens() {
        XCTAssertEqual(VSCode2026Theme.dark.background.hex, 0x121314)
        XCTAssertEqual(VSCode2026Theme.dark.foreground.hex, 0xBBBEBF)
        XCTAssertEqual(VSCode2026Theme.light.background.hex, 0xFFFFFF)
        XCTAssertEqual(VSCode2026Theme.light.foreground.hex, 0x202020)
        XCTAssertEqual(VSCode2026Theme.dark.color(for: .keyword).hex, 0xFF7B72)
        XCTAssertEqual(VSCode2026Theme.dark.color(for: .controlKeyword).hex, 0xC586C0)
        XCTAssertEqual(VSCode2026Theme.dark.color(for: .type).hex, 0xFF7B72)
        XCTAssertEqual(VSCode2026Theme.dark.color(for: .support).hex, 0x79C0FF)
        XCTAssertEqual(VSCode2026Theme.dark.color(for: .supportFunction).hex, 0xDCDCAA)
        XCTAssertEqual(VSCode2026Theme.dark.color(for: .variable).hex, 0xC9D1D9)
        XCTAssertEqual(VSCode2026Theme.light.color(for: .keyword).hex, 0xCF222E)
        XCTAssertEqual(VSCode2026Theme.light.color(for: .controlKeyword).hex, 0xAF00DB)
        XCTAssertEqual(VSCode2026Theme.light.color(for: .type).hex, 0xCF222E)
        XCTAssertEqual(VSCode2026Theme.light.color(for: .support).hex, 0x0550AE)
        XCTAssertEqual(VSCode2026Theme.light.color(for: .supportFunction).hex, 0x795E26)
        XCTAssertEqual(VSCode2026Theme.light.color(for: .variable).hex, 0x1F2328)

        for theme in VSCode2026Theme.allCases {
            XCTAssertEqual(theme.color(for: .operator), theme.foreground)
            XCTAssertEqual(theme.color(for: .punctuation), theme.foreground)
            for kind in TokenKind.allCases {
                XCTAssertGreaterThanOrEqual(
                    contrastRatio(theme.color(for: kind), theme.background),
                    4.5,
                    "\(theme) \(kind) does not meet WCAG AA text contrast"
                )
            }
        }
    }

    @MainActor
    func testThemeSegmentsAreCompactAccessibleAndPersistTheSelection() throws {
        let suiteName = "io.github.uponom.LightQuickLook.tests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let frame = NSRect(x: 0, y: 0, width: 520, height: 500)
        let view = CodePreviewView(frame: frame, userDefaults: defaults)
        view.appearance = NSAppearance(named: .darkAqua)
        view.viewDidChangeEffectiveAppearance()
        view.layoutSubtreeIfNeeded()

        let control = try XCTUnwrap(descendants(of: NSSegmentedControl.self, in: view).first)
        let search = try XCTUnwrap(descendants(of: NSSearchField.self, in: view).first)
        let scrollView = try XCTUnwrap(descendants(of: NSScrollView.self, in: view).first)
        let textView = try XCTUnwrap(scrollView.documentView as? NSTextView)
        XCTAssertEqual(control.identifier?.rawValue, "previewTheme")
        XCTAssertEqual(control.segmentCount, 3)
        XCTAssertEqual(control.trackingMode, .selectOne)
        XCTAssertEqual((0..<3).map { control.image(forSegment: $0)?.accessibilityDescription }, ["Light", "Dark", "Auto"])
        XCTAssertEqual((0..<3).map { control.toolTip(forSegment: $0) },
                       ["Always use the light theme", "Always use the dark theme", "Follow the system appearance"])
        XCTAssertLessThan(control.frame.width, 120, "Use substantially less than the original 152 pt button group")
        XCTAssertLessThan(search.convert(search.bounds, to: view).maxX,
                          control.convert(control.bounds, to: view).minX)
        let action = try XCTUnwrap(control.action)
        func choose(_ segment: Int) {
            control.selectedSegment = segment
            XCTAssertTrue(NSApp.sendAction(action, to: control.target, from: control))
            XCTAssertEqual((0..<3).filter { control.isSelected(forSegment: $0) }, [segment])
        }
        XCTAssertEqual(view.themePreference, .automatic)
        XCTAssertEqual(control.selectedSegment, 2)
        XCTAssertEqual(nsColorHex(textView.backgroundColor), VSCode2026Theme.dark.background.hex)

        choose(0)
        XCTAssertEqual(view.themePreference, .light)
        XCTAssertEqual(view.appearance?.name, .aqua)
        XCTAssertEqual(nsColorHex(textView.backgroundColor), VSCode2026Theme.light.background.hex)

        choose(1)
        XCTAssertEqual(view.appearance?.name, .darkAqua)
        XCTAssertEqual(defaults.string(forKey: CodePreviewView.themePreferenceDefaultsKey), "dark")
        XCTAssertEqual(nsColorHex(textView.backgroundColor), VSCode2026Theme.dark.background.hex)

        let restoredView = CodePreviewView(frame: frame, userDefaults: defaults)
        XCTAssertEqual(restoredView.themePreference, .dark)
        let restored = try XCTUnwrap(descendants(of: NSSegmentedControl.self, in: restoredView).first)
        XCTAssertEqual(restored.selectedSegment, 1)

        choose(2)
        XCTAssertNil(view.appearance)
        XCTAssertEqual(defaults.string(forKey: CodePreviewView.themePreferenceDefaultsKey), "automatic")
    }

    @MainActor
    func testCodePreviewViewUsesReadableHCLPunctuationAndRecolorsLive() throws {
        let view = CodePreviewView(frame: NSRect(x: 0, y: 0, width: 800, height: 500))
        view.setThemePreference(.dark, persist: false)
        let source = "resource \"example\" \"test\" {\n  enabled = true\n}\n"
        let highlighted = TerraformHighlighter().highlight(source, state: .normal)
        view.replace(with: HighlightedChunk(text: source, spans: highlighted.spans))

        let scrollView = try XCTUnwrap(view.subviews.compactMap { $0 as? NSScrollView }.first)
        let textView = try XCTUnwrap(scrollView.documentView as? NSTextView)
        let text = source as NSString
        let punctuationOffsets = ["{", "=", "}"].map { text.range(of: $0).location }

        XCTAssertEqual(nsColorHex(textView.backgroundColor), VSCode2026Theme.dark.background.hex)
        for offset in punctuationOffsets {
            XCTAssertEqual(
                nsColorHex(view.foregroundColor(atUTF16Offset: offset)),
                VSCode2026Theme.dark.foreground.hex
            )
        }

        view.setThemePreference(.light, persist: false)
        XCTAssertEqual(nsColorHex(textView.backgroundColor), VSCode2026Theme.light.background.hex)
        for offset in punctuationOffsets {
            XCTAssertEqual(
                nsColorHex(view.foregroundColor(atUTF16Offset: offset)),
                VSCode2026Theme.light.foreground.hex
            )
        }
    }

    @MainActor
    func testPowerShellPreviewMatchesVSCode2026ScopePrecedence() throws {
        let view = CodePreviewView(frame: NSRect(x: 0, y: 0, width: 800, height: 500))
        view.setThemePreference(.dark, persist: false)
        let source = "param([string]$Name)\nWrite-Output \"Hello $Name\""
        let highlighted = PowerShellHighlighter().highlight(source, state: .normal)
        view.replace(with: HighlightedChunk(text: source, spans: highlighted.spans))

        let text = source as NSString
        let firstVariable = text.range(of: "$Name")
        let secondSearchRange = NSRange(location: NSMaxRange(firstVariable), length: text.length - NSMaxRange(firstVariable))
        let secondVariable = text.range(of: "$Name", options: [], range: secondSearchRange)
        let expectations: [(NSRange, TokenKind)] = [
            (text.range(of: "param"), .controlKeyword),
            (text.range(of: "string"), .type),
            (firstVariable, .variable),
            (text.range(of: "Write-Output"), .supportFunction),
            (text.range(of: "Hello"), .string),
            (secondVariable, .support),
        ]

        func assertColors(for theme: VSCode2026Theme, file: StaticString = #filePath, line: UInt = #line) throws {
            for (range, kind) in expectations {
                let color = view.foregroundColor(atUTF16Offset: range.location)
                XCTAssertEqual(nsColorHex(color), theme.color(for: kind).hex, "Unexpected color for \(kind)", file: file, line: line)
            }
        }

        try assertColors(for: .dark)
        view.setThemePreference(.light, persist: false)
        try assertColors(for: .light)
    }

    @MainActor
    func testHighlightingUsesLazyRenderingAttributesWithoutFragmentingStorage() async throws {
        let view = CodePreviewView(frame: NSRect(x: 0, y: 0, width: 800, height: 500))
        view.setThemePreference(.light, persist: false)
        let source = #"{"name":"value","enabled":true}"#
        let result = JSONHighlighter().highlight(source, state: .normal)
        view.displayPlainText(source, requiresSoftWrap: false)

        let scrollView = try XCTUnwrap(descendants(of: NSScrollView.self, in: view).first)
        let textView = try XCTUnwrap(scrollView.documentView as? NSTextView)
        let storage = try XCTUnwrap(textView.textStorage)
        let window = NSWindow(
            contentRect: view.frame,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.contentView = view
        window.orderFront(nil)
        defer {
            window.orderOut(nil)
            window.contentView = NSView()
        }
        window.layoutIfNeeded()
        textView.textLayoutManager?.textViewportLayoutController.layoutViewport()
        for _ in 0..<4 { await Task.yield() }
        let refreshesBeforeTokens = view.viewportRenderingRefreshCount
        XCTAssertNotNil(textView.textLayoutManager?.renderingAttributesValidator)
        var runsBefore = 0
        storage.enumerateAttributes(in: NSRange(location: 0, length: storage.length)) { _, _, _ in
            runsBefore += 1
        }
        let before = storage.attributes(at: 1, effectiveRange: nil)
        view.appendHighlightBatch(HighlightedRangeBatch(
            range: NSRange(location: 0, length: storage.length),
            spans: result.spans
        ))
        for _ in 0..<4 { await Task.yield() }
        let after = storage.attributes(at: 1, effectiveRange: nil)
        var runsAfter = 0
        storage.enumerateAttributes(in: NSRange(location: 0, length: storage.length)) { _, _, _ in
            runsAfter += 1
        }

        XCTAssertEqual(before[.foregroundColor] as? NSColor, after[.foregroundColor] as? NSColor)
        XCTAssertEqual(runsBefore, 1)
        XCTAssertEqual(runsAfter, 1)
        XCTAssertEqual(view.highlightedTokenCount, result.spans.count)
        XCTAssertGreaterThan(view.viewportRenderingRefreshCount, refreshesBeforeTokens)
        XCTAssertEqual(
            nsColorHex(view.foregroundColor(atUTF16Offset: 1)),
            VSCode2026Theme.light.color(for: .property).hex
        )
    }

    @MainActor
    func testHighlightSpanBudgetCapsRetainedTokensAndResetsWithNewContent() {
        let view = CodePreviewView(
            frame: NSRect(x: 0, y: 0, width: 800, height: 500),
            userDefaults: .standard,
            maximumHighlightSpans: 5
        )
        view.displayPlainText("abcdefghij", requiresSoftWrap: false)

        let firstHasCapacity = view.appendHighlightBatch(HighlightedRangeBatch(
            range: NSRange(location: 0, length: 3),
            spans: [
                TokenSpan(0, 1, .string),
                TokenSpan(1, 1, .string),
                TokenSpan(2, 1, .string),
            ]
        ))
        XCTAssertTrue(firstHasCapacity)
        XCTAssertEqual(view.highlightedTokenCount, 3)
        XCTAssertFalse(view.isHighlightingLimited)

        let secondHasCapacity = view.appendHighlightBatch(HighlightedRangeBatch(
            range: NSRange(location: 3, length: 4),
            spans: [
                TokenSpan(3, 1, .number),
                TokenSpan(4, 1, .number),
                TokenSpan(5, 1, .number),
                TokenSpan(6, 1, .number),
            ]
        ))
        XCTAssertFalse(secondHasCapacity)
        XCTAssertEqual(view.highlightedTokenCount, 5)
        XCTAssertTrue(view.isHighlightingLimited)

        XCTAssertFalse(view.appendHighlightBatch(HighlightedRangeBatch(
            range: NSRange(location: 7, length: 1),
            spans: [TokenSpan(7, 1, .keyword)]
        )))
        XCTAssertEqual(view.highlightedTokenCount, 5)

        view.displayPlainText("new", requiresSoftWrap: false)
        XCTAssertEqual(view.highlightedTokenCount, 0)
        XCTAssertFalse(view.isHighlightingLimited)
    }

    @MainActor
    func testLineNumbersToggleUsesLogicalLinesAndKeepsSourceUntouched() async throws {
        let view = CodePreviewView(frame: NSRect(x: 0, y: 0, width: 800, height: 500))
        let source = "first\r\n\r\n" + String(repeating: "abc ", count: 300) + "\nlast"
        view.displayPlainText(source, requiresSoftWrap: true)
        let button = try XCTUnwrap(descendants(of: NSButton.self, in: view).first { $0.identifier?.rawValue == "lineNumbers" })
        let gutter = try XCTUnwrap(descendants(of: LineNumberGutter.self, in: view).first)
        let scroll = try XCTUnwrap(descendants(of: NSScrollView.self, in: view).first)
        let text = try XCTUnwrap(scroll.documentView as? NSTextView)
        let window = NSWindow(contentRect: view.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = view
        window.orderFront(nil)
        defer { window.orderOut(nil); window.contentView = NSView() }
        window.layoutIfNeeded()
        XCTAssertEqual(button.state, .off)
        XCTAssertEqual(button.title, "#")
        XCTAssertTrue(view.visibleLineNumbers.isEmpty)
        XCTAssertTrue(gutter.isHidden)
        XCTAssertEqual(gutter.frame.width, 0)
        XCTAssertTrue(gutter.clipsToBounds, "The gutter must not paint over text or controls during a full-window redraw")
        let initialScrollFrame = scroll.frame
        let initialContainerWidth = try XCTUnwrap(text.textContainer).containerSize.width
        button.performClick(nil)
        for _ in 0..<60 where view.visibleLineNumbers != [1, 2, 3, 4] {
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertEqual(button.state, .on)
        XCTAssertEqual(view.visibleLineNumbers, [1, 2, 3, 4])
        XCTAssertEqual(text.string, source)
        XCTAssertGreaterThan(gutter.frame.width, 0)
        XCTAssertFalse(gutter.isHidden)
        XCTAssertEqual(scroll.frame.minX, initialScrollFrame.minX + gutter.frame.width, accuracy: 0.5)
        XCTAssertEqual(scroll.frame.maxX, initialScrollFrame.maxX, accuracy: 0.5)
        XCTAssertLessThan(try XCTUnwrap(text.textContainer?.containerSize.width), initialContainerWidth)
        let withNumbersFrame = scroll.frame
        view.adjustFontSize(by: 3)
        window.layoutIfNeeded()
        XCTAssertEqual(scroll.frame, withNumbersFrame)
        for theme in [PreviewThemePreference.light, .dark] {
            view.setThemePreference(theme, persist: false)
            for color in [gutter.color, gutter.dividerColor] {
                let rgb = try XCTUnwrap(color.usingColorSpace(.sRGB))
                XCTAssertEqual(rgb.redComponent, rgb.greenComponent, accuracy: 0.001)
                XCTAssertEqual(rgb.redComponent, rgb.blueComponent, accuracy: 0.001)
                XCTAssertNotEqual(nsColorHex(color), nsColorHex(gutter.background))
            }
            let bitmap = try XCTUnwrap(gutter.bitmapImageRepForCachingDisplay(in: gutter.bounds))
            gutter.cacheDisplay(in: gutter.bounds, to: bitmap)
            let edge = try XCTUnwrap(bitmap.colorAt(x: bitmap.pixelsWide - 1, y: bitmap.pixelsHigh / 2))
            let interior = try XCTUnwrap(bitmap.colorAt(x: 0, y: bitmap.pixelsHigh / 2))
            XCTAssertNotEqual(nsColorHex(edge), nsColorHex(interior), "A vertical divider must be drawn at the right edge")
        }
        button.performClick(nil)
        window.layoutIfNeeded()
        XCTAssertTrue(view.visibleLineNumbers.isEmpty)
        XCTAssertTrue(gutter.isHidden)
        XCTAssertEqual(scroll.frame, initialScrollFrame)
        XCTAssertEqual(text.string, source)
    }

    @MainActor
    func testScrollingLoadsNewHighlightWindowAndEvictsOldColors() async throws {
        let view = CodePreviewView(frame: NSRect(x: 0, y: 0, width: 800, height: 400))
        view.setThemePreference(.light, persist: false)
        let entry = #"{"value":123,"enabled":true}"# + "\n"
        let source = String(repeating: entry, count: 4_000)
        let session = ViewportHighlightSession(text: source, language: .json)
        view.displayPlainText(source, requiresSoftWrap: false)
        let window = NSWindow(contentRect: view.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = view
        window.orderFront(nil)
        defer { window.orderOut(nil); window.contentView = NSView() }
        window.layoutIfNeeded()
        let text = try XCTUnwrap(descendants(of: NSScrollView.self, in: view).first?.documentView as? NSTextView)
        view.startViewportHighlighting(session, initial: nil)
        let propertyColor = VSCode2026Theme.light.color(for: .property).hex
        for _ in 0..<80 where nsColorHex(view.foregroundColor(atUTF16Offset: 2)) != propertyColor {
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertEqual(nsColorHex(view.foregroundColor(atUTF16Offset: 2)), propertyColor)
        let nearEnd = entry.utf16.count * 3_990 + 2
        text.scrollRangeToVisible(NSRange(location: nearEnd, length: 1))
        for _ in 0..<80 where nsColorHex(view.foregroundColor(atUTF16Offset: nearEnd)) != propertyColor {
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertEqual(nsColorHex(view.foregroundColor(atUTF16Offset: nearEnd)), propertyColor)
        XCTAssertEqual(nsColorHex(view.foregroundColor(atUTF16Offset: 2)), VSCode2026Theme.light.foreground.hex)
        XCTAssertLessThanOrEqual(view.highlightedTokenCount, PreviewPolicy.maximumHighlightSpans)
        let linesButton = try XCTUnwrap(descendants(of: NSButton.self, in: view).first { $0.identifier?.rawValue == "lineNumbers" })
        linesButton.performClick(nil)
        for _ in 0..<80 where !view.visibleLineNumbers.contains(3_991) {
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertTrue(view.visibleLineNumbers.contains(3_991))
        text.scrollRangeToVisible(NSRange(location: 2, length: 1))
        for _ in 0..<80 where nsColorHex(view.foregroundColor(atUTF16Offset: 2)) != propertyColor {
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertEqual(nsColorHex(view.foregroundColor(atUTF16Offset: 2)), propertyColor)
    }

    @MainActor
    func testRapidScrollbarJumpsRecolorTheDrawnViewportWithoutMoreInput() async throws {
        let view = CodePreviewView(frame: NSRect(x: 0, y: 0, width: 800, height: 400))
        view.setThemePreference(.light, persist: false)
        let entry = #"{"id":123,"enabled":true,"name":"quick look regression test"},"# + "\n"
        let source = "[\n" + String(repeating: entry, count: 95_000) + "null\n]"
        let session = ViewportHighlightSession(text: source, language: .json)
        view.displayPlainText(source, requiresSoftWrap: false)
        let window = NSWindow(contentRect: view.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = view
        window.orderFront(nil)
        defer { window.orderOut(nil); window.contentView = NSView() }
        window.layoutIfNeeded()
        let scroll = try XCTUnwrap(descendants(of: NSScrollView.self, in: view).first)
        let text = try XCTUnwrap(scroll.documentView as? NSTextView)
        let clip = scroll.contentView
        let scroller = try XCTUnwrap(scroll.verticalScroller)
        view.startViewportHighlighting(session, initial: nil)
        let propertyColor = VSCode2026Theme.light.color(for: .property).hex
        for _ in 0..<100 where nsColorHex(view.foregroundColor(atUTF16Offset: 4)) != propertyColor {
            try await Task.sleep(for: .milliseconds(30))
        }
        XCTAssertEqual(nsColorHex(view.foregroundColor(atUTF16Offset: 4)), propertyColor)

        func jump(to fraction: CGFloat) {
            let height = max(0, text.frame.height - clip.bounds.height)
            clip.scroll(to: NSPoint(x: clip.bounds.minX, y: height * fraction))
            scroll.reflectScrolledClipView(clip)
        }

        func drawnSyntaxColorPixelCount() throws -> Int {
            let bounds = NSRect(x: scroll.frame.minX + 18, y: scroll.frame.midY - 50, width: 310, height: 100)
            let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: bounds))
            view.cacheDisplay(in: bounds, to: bitmap)
            var count = 0
            for y in stride(from: 0, to: bitmap.pixelsHigh, by: 2) {
                for x in stride(from: 0, to: bitmap.pixelsWide, by: 2) {
                    guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { continue }
                    if color.blueComponent - color.redComponent > 0.12,
                       color.blueComponent - color.greenComponent > 0.05 { count += 1 }
                }
            }
            return count
        }

        let jumps: [(CGFloat, CGFloat)] = [(0.14, 0.52), (0.84, 0.27), (0.39, 0.78)]
        for (start, destination) in jumps {
            // Moving the clip view mimics the scrollbar: unlike scrollRangeToVisible,
            // this does not pre-layout a known text range or anchor its location.
            jump(to: start)
            try await Task.sleep(for: .milliseconds(16))
            jump(to: destination)
            let layout = try XCTUnwrap(text.textLayoutManager)
            let controller = layout.textViewportLayoutController
            let content = try XCTUnwrap(layout.textContentManager)
            // Wait for the lexer, without forcing extra layout by capturing a
            // bitmap or moving the scrollbar again.
            for _ in 0..<120 {
                try await Task.sleep(for: .milliseconds(30))
                guard abs(scroller.doubleValue - destination) < 0.05,
                      let visible = controller.viewportRange, let painted = view.paintedStorageRange else { continue }
                let offset = content.offset(from: content.documentRange.location, to: visible.location)
                let end = content.offset(from: content.documentRange.location, to: visible.endLocation)
                if NSLocationInRange(offset, painted), end <= NSMaxRange(painted) { break }
            }
            // Allow the scheduled rendering refresh to run before inspecting the pixels.
            try await Task.sleep(for: .milliseconds(35))
            XCTAssertEqual(scroller.doubleValue, destination, accuracy: 0.05)
            let viewport = try XCTUnwrap(controller.viewportRange)
            let offset = content.offset(from: content.documentRange.location, to: viewport.location)
            let length = content.offset(from: viewport.location, to: viewport.endLocation)
            let painted = try XCTUnwrap(view.paintedStorageRange)
            let visibleRange = NSRange(location: offset, length: length)
            XCTAssertEqual(NSIntersectionRange(painted, visibleRange), visibleRange)
            XCTAssertLessThan(painted.length, 16_384, "Far-offscreen content must not be styled in text storage")
            let nearbyProperty = 4 + ((max(offset, 4) - 4 + entry.utf16.count - 1) / entry.utf16.count) * entry.utf16.count
            let actual = text.textStorage?.attribute(.foregroundColor, at: nearbyProperty, effectiveRange: nil) as? NSColor
            XCTAssertEqual(actual.flatMap(nsColorHex), propertyColor)
            let evicted = text.textStorage?.attribute(.foregroundColor, at: 4, effectiveRange: nil) as? NSColor
            view.effectiveAppearance.performAsCurrentDrawingAppearance {
                XCTAssertEqual(evicted.flatMap(nsColorHex), VSCode2026Theme.light.foreground.hex)
            }
            XCTAssertGreaterThan(try drawnSyntaxColorPixelCount(), 20,
                                 "The text drawn at scrollbar position \(destination) stayed plain; viewport \(visibleRange), painted \(painted)")
            XCTAssertEqual(nsColorHex(view.foregroundColor(atUTF16Offset: 4)), VSCode2026Theme.light.foreground.hex)
        }
        XCTAssertLessThanOrEqual(view.highlightedTokenCount, PreviewPolicy.maximumHighlightSpans)
        let painted = try XCTUnwrap(view.paintedStorageRange)
        let propertyOffset = 4 + ((max(painted.location, 4) - 4 + entry.utf16.count - 1) / entry.utf16.count) * entry.utf16.count
        let selection = NSRange(location: propertyOffset, length: 2)
        text.setSelectedRange(selection)
        view.setThemePreference(.dark, persist: false)
        XCTAssertEqual(text.selectedRange(), selection)
        XCTAssertEqual(text.string, source)
        XCTAssertEqual((text.textStorage?.attribute(.foregroundColor, at: propertyOffset, effectiveRange: nil) as? NSColor).flatMap(nsColorHex),
                       VSCode2026Theme.dark.color(for: .property).hex)
        view.effectiveAppearance.performAsCurrentDrawingAppearance {
            let plain = text.textStorage?.attribute(.foregroundColor, at: 4, effectiveRange: nil) as? NSColor
            XCTAssertEqual(plain.flatMap(nsColorHex), VSCode2026Theme.dark.foreground.hex)
        }
        try await Task.sleep(for: .milliseconds(150))
        XCTAssertGreaterThan(try drawnSyntaxColorPixelCount(), 20, "Changing theme must redraw without scrolling")
    }

    @MainActor
    func testScrollingWithinOneLargeWrappedJSONLine() async throws {
        let view = CodePreviewView(frame: NSRect(x: 0, y: 0, width: 800, height: 400))
        view.setThemePreference(.light, persist: false)
        // Short tokens ensure that this crosses the old document-wide budget.
        let source = "[" + String(repeating: "1,", count: 140_000) + "123456789]"
        let session = ViewportHighlightSession(text: source, language: .json)
        view.displayPlainText(source, requiresSoftWrap: true)
        let window = NSWindow(contentRect: view.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = view
        window.orderFront(nil)
        defer { window.orderOut(nil); window.contentView = NSView() }
        window.layoutIfNeeded()
        let text = try XCTUnwrap(descendants(of: NSScrollView.self, in: view).first?.documentView as? NSTextView)
        view.startViewportHighlighting(session, initial: nil)
        let lastNumber = source.utf16.count - 3
        let numberColor = VSCode2026Theme.light.color(for: .number).hex
        func storedColor() -> UInt32? {
            (text.textStorage?.attribute(.foregroundColor, at: lastNumber, effectiveRange: nil) as? NSColor).flatMap(nsColorHex)
        }
        text.scrollRangeToVisible(NSRange(location: lastNumber, length: 1))
        for _ in 0..<100 where storedColor() != numberColor {
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertEqual(nsColorHex(view.foregroundColor(atUTF16Offset: lastNumber)), numberColor)
        XCTAssertEqual(storedColor(), numberColor)
        XCTAssertLessThanOrEqual(view.highlightedTokenCount, PreviewPolicy.maximumHighlightSpans)
        XCTAssertNotNil(text.textLayoutManager)
        let button = try XCTUnwrap(descendants(of: NSButton.self, in: view).first { $0.identifier?.rawValue == "lineNumbers" })
        let scroll = try XCTUnwrap(descendants(of: NSScrollView.self, in: view).first)
        let width = scroll.frame.width
        for _ in 0..<4 {
            button.performClick(nil)
            window.layoutIfNeeded()
            if button.state == .on {
                XCTAssertLessThan(scroll.frame.width, width)
            } else {
                XCTAssertEqual(scroll.frame.width, width)
            }
            text.scrollRangeToVisible(NSRange(location: lastNumber, length: 1))
            for _ in 0..<100 where storedColor() != numberColor {
                try await Task.sleep(for: .milliseconds(20))
            }
            XCTAssertEqual(storedColor(), numberColor)
        }
        XCTAssertEqual(text.string, source)
    }

    @MainActor
    func testTogglingNumbersAfterScrollbarJumpLabelsWrappedSourceLineOnce() async throws {
        let view = CodePreviewView(frame: NSRect(x: 0, y: 0, width: 800, height: 400))
        view.setThemePreference(.light, persist: false)
        let source = "0\n[" + String(repeating: "1,", count: 140_000) + "2]\ntrue\nfalse"
        view.displayPlainText(source, requiresSoftWrap: true)
        view.startViewportHighlighting(ViewportHighlightSession(text: source, language: .json), initial: nil)
        let window = NSWindow(contentRect: view.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = view
        window.orderFront(nil)
        defer { window.orderOut(nil); window.contentView = NSView() }
        window.layoutIfNeeded()
        let button = try XCTUnwrap(descendants(of: NSButton.self, in: view).first { $0.identifier?.rawValue == "lineNumbers" })
        let gutter = try XCTUnwrap(descendants(of: LineNumberGutter.self, in: view).first)
        let scroll = try XCTUnwrap(descendants(of: NSScrollView.self, in: view).first)
        let text = try XCTUnwrap(scroll.documentView as? NSTextView)
        let clip = scroll.contentView
        let jumps: [CGFloat] = [0.17, 0.68]
        for fraction in jumps {
            let y = (text.frame.height - clip.bounds.height) * fraction
            clip.scroll(to: NSPoint(x: clip.bounds.minX, y: y))
            scroll.reflectScrolledClipView(clip)
        }
        XCTAssertGreaterThan(clip.bounds.minY, 500, "The start of source line 2 must be off-screen")
        XCTAssertTrue(gutter.isHidden)
        button.performClick(nil)
        window.layoutIfNeeded()
        for _ in 0..<100 where view.visibleLineNumbers != [2] {
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertEqual(view.visibleLineNumbers, [2])
        XCTAssertGreaterThan(clip.bounds.minY, 500, "Toggling numbers must not scroll back to the line start")
        let row = try XCTUnwrap(gutter.rows.first)
        XCTAssertTrue(gutter.bounds.contains(NSPoint(x: gutter.bounds.midX, y: row.y)))
        let bitmap = try XCTUnwrap(gutter.bitmapImageRepForCachingDisplay(in: gutter.bounds))
        gutter.cacheDisplay(in: gutter.bounds, to: bitmap)
        let background = nsColorHex(gutter.background)
        // Exclude the right divider; a number must be drawn in the gutter itself.
        XCTAssertTrue((0..<bitmap.pixelsHigh).contains { y in
            (0..<max(0, bitmap.pixelsWide - 4)).contains { x in
                guard let pixel = bitmap.colorAt(x: x, y: y).flatMap(nsColorHex) else { return false }
                return pixel != background
            }
        })
        text.scrollRangeToVisible(NSRange(location: source.utf16.count - 1, length: 1))
        for _ in 0..<100 where view.visibleLineNumbers != [2, 3, 4] {
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertEqual(view.visibleLineNumbers, [2, 3, 4], "The continuation must not shift later source line numbers")
        XCTAssertEqual(text.string, source)
    }

    @MainActor
    func testLargeSingleLineJSONRecolorsAlreadyLaidOutFirstViewport() async throws {
        let view = CodePreviewView(frame: NSRect(x: 0, y: 0, width: 1_000, height: 600))
        view.setThemePreference(.dark, persist: false)
        let repeatedEntry = #""visibleKey":"visibleValue","enabled":true,"count":12345,"#
        let source = "{" + String(repeating: repeatedEntry, count: 12_000) + #""last":false}"#
        XCTAssertGreaterThan(source.utf8.count, 600_000)
        XCTAssertTrue(TextLayoutPolicy.requiresSoftWrap(source))
        view.displayPlainText(source, requiresSoftWrap: true)

        let scrollView = try XCTUnwrap(descendants(of: NSScrollView.self, in: view).first)
        let textView = try XCTUnwrap(scrollView.documentView as? NSTextView)
        let layoutManager = try XCTUnwrap(textView.textLayoutManager)
        let window = NSWindow(
            contentRect: view.frame,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.contentView = view
        window.orderFront(nil)
        defer {
            window.orderOut(nil)
            window.contentView = NSView()
        }
        window.layoutIfNeeded()
        layoutManager.textViewportLayoutController.layoutViewport()
        for _ in 0..<4 { await Task.yield() }

        let initial = try XCTUnwrap(try HighlightPipeline.initialBatch(text: source, language: .json))
        view.appendHighlightBatch(initial.batch)
        for _ in 0..<4 { await Task.yield() }
        layoutManager.textViewportLayoutController.layoutViewport()
        window.displayIfNeeded()

        let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: bitmap)
        var syntaxColoredPixels = 0
        for y in 0..<bitmap.pixelsHigh {
            for x in 0..<bitmap.pixelsWide {
                guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { continue }
                if color.blueComponent - color.redComponent > 0.12,
                   color.blueComponent - color.greenComponent > 0.05 {
                    syntaxColoredPixels += 1
                }
            }
        }
        XCTAssertGreaterThan(syntaxColoredPixels, 20, "The laid-out first viewport should contain JSON token colors")
    }

    @MainActor
    func testLongLinesEnableSoftWrapAndSuspiciousLayoutProtection() throws {
        let view = CodePreviewView(frame: NSRect(x: 0, y: 0, width: 800, height: 500))
        let longLine = String(repeating: "x", count: PreviewPolicy.longLineWrapUTF16Length + 1)
        view.displayPlainText(longLine, requiresSoftWrap: TextLayoutPolicy.requiresSoftWrap(longLine))

        let scrollView = try XCTUnwrap(descendants(of: NSScrollView.self, in: view).first)
        let textView = try XCTUnwrap(scrollView.documentView as? NSTextView)
        XCTAssertTrue(view.isSoftWrappingEnabled)
        XCTAssertFalse(scrollView.hasHorizontalScroller)
        XCTAssertTrue(textView.textContainer?.widthTracksTextView == true)
        XCTAssertTrue(textView.textLayoutManager?.limitsLayoutForSuspiciousContents == true)
    }

    @MainActor
    func testFontSizeButtonsResizeRenderingAttributesWithoutRestylingAndClampAtBounds() throws {
        let view = CodePreviewView(frame: NSRect(x: 0, y: 0, width: 800, height: 500))
        let source = "# Heading\nplain\n"
        view.replace(with: HighlightedChunk(
            text: source,
            spans: [
                TokenSpan(0, 9, .heading),
                TokenSpan(10, 5, .string),
            ]
        ))

        let scrollView = try XCTUnwrap(descendants(of: NSScrollView.self, in: view).first)
        let textView = try XCTUnwrap(scrollView.documentView as? NSTextView)
        let storage = try XCTUnwrap(textView.textStorage)
        let decreaseButton = try XCTUnwrap(
            descendants(of: NSButton.self, in: view).first {
                $0.identifier?.rawValue == "decreaseFontSize"
            }
        )
        let increaseButton = try XCTUnwrap(
            descendants(of: NSButton.self, in: view).first {
                $0.identifier?.rawValue == "increaseFontSize"
            }
        )

        XCTAssertEqual(view.fontSize, CodePreviewView.defaultFontSize)
        XCTAssertTrue(decreaseButton.isEnabled)
        XCTAssertTrue(increaseButton.isEnabled)
        XCTAssertEqual(decreaseButton.keyEquivalent, "-")
        XCTAssertEqual(decreaseButton.keyEquivalentModifierMask, [.command])
        XCTAssertEqual(increaseButton.keyEquivalent, "+")
        XCTAssertEqual(increaseButton.keyEquivalentModifierMask, [.command])

        increaseButton.performClick(nil)
        XCTAssertEqual(view.fontSize, CodePreviewView.defaultFontSize + 1)
        XCTAssertEqual(view.renderedFontSize, CodePreviewView.defaultFontSize + 1)
        XCTAssertEqual(
            view.foregroundAndFont(atUTF16Offset: 10).font.pointSize,
            CodePreviewView.defaultFontSize + 1
        )
        XCTAssertEqual(scrollView.magnification, 1, accuracy: 0.0001)
        for offset in [0, storage.length - 1] {
            let font = try XCTUnwrap(storage.attribute(.font, at: offset, effectiveRange: nil) as? NSFont)
            XCTAssertEqual(font.pointSize, CodePreviewView.defaultFontSize + 1)
        }
        let headingFont = try XCTUnwrap(storage.attribute(.font, at: 0, effectiveRange: nil) as? NSFont)
        XCTAssertEqual(headingFont.pointSize, CodePreviewView.defaultFontSize + 1)
        XCTAssertTrue(headingFont.fontDescriptor.symbolicTraits.contains(.bold))

        view.adjustFontSize(by: 100)
        XCTAssertEqual(view.fontSize, CodePreviewView.maximumFontSize)
        XCTAssertFalse(increaseButton.isEnabled)
        XCTAssertTrue(decreaseButton.isEnabled)

        view.adjustFontSize(by: -100)
        XCTAssertEqual(view.fontSize, CodePreviewView.minimumFontSize)
        XCTAssertTrue(increaseButton.isEnabled)
        XCTAssertFalse(decreaseButton.isEnabled)
    }

    @MainActor
    func testFontButtonsUseNativeMultiClickTracking() throws {
        let view = CodePreviewView(frame: NSRect(x: 0, y: 0, width: 800, height: 500))
        let increaseButton = try XCTUnwrap(
            descendants(of: NSButton.self, in: view).first {
                $0.identifier?.rawValue == "increaseFontSize"
            }
        )

        XCTAssertTrue(type(of: increaseButton) == NSButton.self)
        XCTAssertFalse(increaseButton.ignoresMultiClick)
        for _ in 0..<6 { increaseButton.performClick(nil) }

        XCTAssertEqual(view.fontSize, CodePreviewView.defaultFontSize + 6)
    }

    @MainActor
    func testLargeDocumentZoomUpdatesFontWithoutChangingText() throws {
        let view = CodePreviewView(frame: NSRect(x: 0, y: 0, width: 800, height: 500))
        let line = #"{"key":"value","enabled":true,"count":12345,"description":"large preview"}"# + "\n"
        let source = String(repeating: line, count: 7_000)
        XCTAssertGreaterThan(source.utf8.count, 450_000)
        view.replace(with: HighlightedChunk(text: source, spans: []))

        let scrollView = try XCTUnwrap(descendants(of: NSScrollView.self, in: view).first)
        let textView = try XCTUnwrap(scrollView.documentView as? NSTextView)
        let storage = try XCTUnwrap(textView.textStorage)
        let window = NSWindow(
            contentRect: view.frame,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.contentView = view
        defer { window.contentView = NSView() }
        window.layoutIfNeeded()
        let editNotificationCount = SendableCounter()
        let observer = NotificationCenter.default.addObserver(
            forName: NSTextStorage.didProcessEditingNotification,
            object: storage,
            queue: nil
        ) { _ in
            editNotificationCount.value += 1
        }
        defer { NotificationCenter.default.removeObserver(observer) }

        view.adjustFontSize(by: 1)
        window.layoutIfNeeded()
        let enlargedFont = try XCTUnwrap(storage.attribute(.font, at: 0, effectiveRange: nil) as? NSFont)
        XCTAssertEqual(enlargedFont.pointSize, CodePreviewView.defaultFontSize + 1)

        view.adjustFontSize(by: -1)
        window.layoutIfNeeded()

        XCTAssertGreaterThan(editNotificationCount.value, 0)
        XCTAssertLessThanOrEqual(editNotificationCount.value, 2)
        XCTAssertEqual(storage.string, source)
        XCTAssertEqual(scrollView.magnification, 1, accuracy: 0.0001)
    }

    @MainActor
    func testCommandKeyEquivalentsAndControlScrollChangeFontSize() throws {
        let view = CodePreviewView(frame: NSRect(x: 0, y: 0, width: 800, height: 500))
        let commandPlus = try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: [.command, .shift],
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            characters: "+",
            charactersIgnoringModifiers: "=",
            isARepeat: false,
            keyCode: 24
        ))
        let commandMinus = try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: [.command],
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            characters: "-",
            charactersIgnoringModifiers: "-",
            isARepeat: false,
            keyCode: 27
        ))

        let scrollView = try XCTUnwrap(descendants(of: NSScrollView.self, in: view).first)
        let textView = try XCTUnwrap(scrollView.documentView as? NSTextView)
        XCTAssertTrue(textView.performKeyEquivalent(with: commandPlus))
        XCTAssertEqual(view.fontSize, CodePreviewView.defaultFontSize + 1)
        XCTAssertTrue(view.performKeyEquivalent(with: commandMinus))
        XCTAssertEqual(view.fontSize, CodePreviewView.defaultFontSize)

        let cgEvent = try XCTUnwrap(CGEvent(
            scrollWheelEvent2Source: nil,
            units: .line,
            wheelCount: 1,
            wheel1: 1,
            wheel2: 0,
            wheel3: 0
        ))
        cgEvent.flags = .maskControl
        let controlScroll = try XCTUnwrap(NSEvent(cgEvent: cgEvent))
        scrollView.scrollWheel(with: controlScroll)
        XCTAssertEqual(view.fontSize, CodePreviewView.defaultFontSize + 1)
    }

    @MainActor
    func testFinderQuickLookHotKeyScopeRejectsStandardAndUnrelatedWindows() {
        let preview = CGSize(width: 900, height: 650)
        let floating = Int(CGWindowLevelForKey(.floatingWindow))
        let panel = CGSize(width: 910, height: 693)
        XCTAssertTrue(CodePreviewView.matchesFinderPanel(layer: floating, panelSize: panel, previewSize: preview))
        XCTAssertFalse(CodePreviewView.matchesFinderPanel(layer: 0, panelSize: panel, previewSize: preview))
        XCTAssertFalse(CodePreviewView.matchesFinderPanel(layer: floating, panelSize: panel, previewSize: .zero))
        XCTAssertFalse(CodePreviewView.matchesFinderPanel(
            layer: floating, panelSize: panel, previewSize: CGSize(width: 300, height: 650)
        ))
    }

    @MainActor
    func testSystemHotKeyDefinitionsAndRouting() {
        XCTAssertEqual(FontSizeHotKeyMonitor.shortcuts, [
            FontSizeHotKeyMonitor.Shortcut(
                action: .decrease,
                keyCode: UInt32(kVK_ANSI_Minus),
                modifiers: UInt32(cmdKey),
                identifier: FontSizeHotKeyMonitor.Action.decrease.rawValue
            ),
            FontSizeHotKeyMonitor.Shortcut(
                action: .increase,
                keyCode: UInt32(kVK_ANSI_Equal),
                modifiers: UInt32(cmdKey | shiftKey),
                identifier: FontSizeHotKeyMonitor.Action.increase.rawValue
            ),
            FontSizeHotKeyMonitor.Shortcut(
                action: .increase,
                keyCode: UInt32(kVK_ANSI_Equal),
                modifiers: UInt32(cmdKey),
                identifier: FontSizeHotKeyMonitor.Action.increase.rawValue
            ),
        ])

        var actions: [FontSizeHotKeyMonitor.Action] = []
        let monitor = FontSizeHotKeyMonitor { actions.append($0) }
        XCTAssertFalse(monitor.route(signature: 0, identifier: 1))
        XCTAssertFalse(monitor.route(signature: FontSizeHotKeyMonitor.signature, identifier: 99))
        XCTAssertTrue(monitor.route(
            signature: FontSizeHotKeyMonitor.signature,
            identifier: FontSizeHotKeyMonitor.Action.decrease.rawValue
        ))
        XCTAssertTrue(monitor.route(
            signature: FontSizeHotKeyMonitor.signature,
            identifier: FontSizeHotKeyMonitor.Action.increase.rawValue
        ))
        XCTAssertEqual(FontSizeHotKeyMonitor.findShortcut.keyCode, UInt32(kVK_ANSI_F))
        XCTAssertEqual(FontSizeHotKeyMonitor.findShortcut.modifiers, UInt32(cmdKey))
        XCTAssertTrue(monitor.route(
            signature: FontSizeHotKeyMonitor.signature,
            identifier: FontSizeHotKeyMonitor.findShortcut.identifier
        ))
        XCTAssertEqual(actions, [.decrease, .increase, .find])
    }

    @MainActor
    func testFinderCommandFOpensHighlightedEditorEvenWhenZoomShortcutsAreTaken() async throws {
        let frame = NSRect(x: 0, y: 0, width: 800, height: 480)
        let view = CodePreviewView(frame: frame)
        let host = NSWindow(contentRect: frame, styleMask: [.titled], backing: .buffered, defer: false)
        host.contentView = view
        let target = CodePreviewView.FinderPreviewTarget(windowID: 1, frame: frame)
        var foreground: CodePreviewView.FinderPreviewTarget? = target
        view.finderPreviewTargetProvider = { foreground }
        var registered: [FontSizeHotKeyMonitor.Shortcut] = []
        var releasedFind = false
        let monitor = FontSizeHotKeyMonitor(registerShortcut: { shortcut in
            registered.append(shortcut)
            if shortcut.action == .find {
                return .init(status: noErr, release: { releasedFind = true })
            }
            return .init(status: OSStatus(eventHotKeyExistsErr), release: nil)
        }) { action in
            if action == .find { view.handleFinderSearchShortcut() }
        }
        defer { monitor.stop(); view.endSearch(); host.orderOut(nil); host.contentView = NSView() }
        XCTAssertTrue(monitor.start())
        monitor.refreshZoomShortcuts()
        XCTAssertEqual(monitor.registrationStatuses, [OSStatus](repeating: OSStatus(eventHotKeyExistsErr), count: 3))
        XCTAssertTrue(monitor.setFindEnabled(true))
        XCTAssertEqual(registered.last, FontSizeHotKeyMonitor.findShortcut)
        let signature = FontSizeHotKeyMonitor.signature
        let find = FontSizeHotKeyMonitor.findShortcut.identifier

        XCTAssertTrue(monitor.route(signature: signature, identifier: find))
        foreground = .init(windowID: 2, frame: frame)
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertFalse(NSApp.windows.contains { $0.title == "Find in LightQuickLook" && $0.isVisible },
                       "A queued shortcut must not open over another foreground preview")
        foreground = target
        XCTAssertTrue(monitor.route(signature: signature, identifier: find))
        try await waitForSearch { NSApp.windows.contains { $0.title == "Find in LightQuickLook" && $0.isVisible } }
        let panel = try XCTUnwrap(NSApp.windows.first { $0.title == "Find in LightQuickLook" && $0.isVisible })
        let field = try XCTUnwrap(descendants(of: PreviewFindField.self, in: try XCTUnwrap(panel.contentView)).first)
        XCTAssertEqual(field.stringValue, "", "The first Command-F highlights even an empty editor")
        XCTAssertTrue(field.showsKeyboardFocusOutline)
        XCTAssertFalse(try XCTUnwrap(field.focusDecoration).isHidden)
        let toolbar = try XCTUnwrap(descendants(of: PreviewFindField.self, in: view).first)
        let toolbarDecoration = try XCTUnwrap(toolbar.focusDecoration)
        let toolbarStatus = try XCTUnwrap(descendants(of: NSTextField.self, in: view)
            .first { $0.identifier?.rawValue == "previewSearchStatus" })
        XCTAssertFalse(toolbar.showsKeyboardFocusOutline, "Finder's toolbar is a mirror, not a second key editor")
        XCTAssertFalse(toolbarDecoration.isHidden, "The Finder-visible field must show focus after ⌘F")
        XCTAssertEqual(toolbarStatus.stringValue, "Search active")
        toolbar.updateFocusAppearance()
        XCTAssertFalse(toolbarDecoration.isHidden, "Repainting the host must preserve the mirrored indication")
        view.releaseFinderSearchFocus()
        XCTAssertTrue(toolbarDecoration.isHidden)
        XCTAssertEqual(toolbarStatus.stringValue, "")
        monitor.stop()
        XCTAssertTrue(releasedFind)
    }

    @MainActor
    func testWindowKeyboardMonitorFiltersZoomShortcutForPreviewWindow() throws {
        let view = CodePreviewView(frame: NSRect(x: 0, y: 0, width: 800, height: 500))
        let window = NSWindow(
            contentRect: view.frame,
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )

        XCTAssertFalse(view.isKeyboardMonitorInstalled)
        window.contentView = view
        defer {
            window.orderOut(nil)
            window.contentView = NSView()
        }
        XCTAssertTrue(view.isKeyboardMonitorInstalled)
        XCTAssertFalse(view.isSystemHotKeyMonitorRunning)

        let unrelatedWindow = NSWindow()
        NotificationCenter.default.post(name: NSWindow.didBecomeKeyNotification, object: unrelatedWindow)
        XCTAssertFalse(view.isSystemHotKeyMonitorRunning)

        NotificationCenter.default.post(name: NSWindow.didBecomeKeyNotification, object: window)
        XCTAssertTrue(view.isSystemHotKeyMonitorRunning)

        let commandPlus = try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: [.command, .shift],
            timestamp: 0,
            windowNumber: window.windowNumber,
            context: nil,
            characters: "+",
            charactersIgnoringModifiers: "=",
            isARepeat: false,
            keyCode: 24
        ))
        XCTAssertNil(view.filterMonitoredKeyDown(commandPlus))
        XCTAssertEqual(view.fontSize, CodePreviewView.defaultFontSize + 1)

        let unrelatedCommand = try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: [.command],
            timestamp: 0,
            windowNumber: window.windowNumber,
            context: nil,
            characters: "x",
            charactersIgnoringModifiers: "x",
            isARepeat: false,
            keyCode: 7
        ))
        XCTAssertNotNil(view.filterMonitoredKeyDown(unrelatedCommand))
        XCTAssertEqual(view.fontSize, CodePreviewView.defaultFontSize + 1)

        NotificationCenter.default.post(name: NSWindow.didResignKeyNotification, object: window)
        XCTAssertFalse(view.isSystemHotKeyMonitorRunning)

        window.contentView = NSView()
        XCTAssertFalse(view.isKeyboardMonitorInstalled)
        XCTAssertFalse(view.isSystemHotKeyMonitorRunning)
    }

    func testLiteralPreviewSearchUsesUTF16AndFindsNeighborsWithoutWrapping() throws {
        let source = "🦊 [a.B] café [A.b] CAFE"
        let ns = source as NSString
        let first = try XCTUnwrap(PreviewTextSearch.first(in: source, query: "[a.b]", startingAt: 0))
        let last = try XCTUnwrap(PreviewTextSearch.neighbors(in: source, query: "[a.b]", around: first).next)
        XCTAssertEqual(first.location, 3)
        XCTAssertEqual(ns.substring(with: first), "[a.B]")
        XCTAssertEqual(ns.substring(with: last), "[A.b]")
        XCTAssertNil(try PreviewTextSearch.neighbors(in: source, query: "[a.b]", around: first).previous)
        XCTAssertNil(try PreviewTextSearch.neighbors(in: source, query: "[a.b]", around: last).next)
        XCTAssertEqual(try PreviewTextSearch.neighbors(in: source, query: "[a.b]", around: last).previous, first)
        XCTAssertEqual(try PreviewTextSearch.first(in: source, query: "[a.b]", startingAt: first.location + 1), last)
        XCTAssertEqual(try PreviewTextSearch.first(in: source, query: "[a.b]", startingAt: ns.length), first)
        XCTAssertEqual(try PreviewTextSearch.first(in: "xxMATCH", query: "MATCH", startingAt: 4), NSRange(location: 2, length: 5))
        XCTAssertNil(try PreviewTextSearch.first(in: source, query: "a.*b", startingAt: 0))
        XCTAssertNil(try PreviewTextSearch.first(in: source, query: "", startingAt: 0))
        XCTAssertNil(try PreviewTextSearch.first(in: source, query: String(repeating: "a", count: 1025), startingAt: 0))
    }

    @MainActor
    func testPreviewSearchKeyboardRoutingAndRapidEdits() async throws {
        let rect = NSRect(x: 0, y: 0, width: 800, height: 480)
        let view = CodePreviewView(frame: rect)
        let window = SimulatedKeySearchWindow(contentRect: rect, styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = view
        window.makeKeyAndOrderFront(nil)
        defer { window.orderOut(nil); window.contentView = NSView() }
        let field = try XCTUnwrap(descendants(of: NSSearchField.self, in: view).first)
        let text = try XCTUnwrap(descendants(of: NSTextView.self, in: view).first { $0.identifier?.rawValue == "previewSourceText" })
        let status = try XCTUnwrap(descendants(of: NSTextField.self, in: view).first { $0.identifier?.rawValue == "previewSearchStatus" })
        let source = "Zero Fox FOX"
        view.displayPlainText(source + "\nPreview truncated", requiresSoftWrap: false)
        view.setSearchSource(source, complete: true)
        window.makeFirstResponder(text)
        func key(_ characters: String, _ keyCode: UInt16, _ flags: NSEvent.ModifierFlags = [],
                 windowNumber: Int? = nil) throws -> NSEvent {
            try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
                                          windowNumber: windowNumber ?? window.windowNumber, context: nil,
                                          characters: characters, charactersIgnoringModifiers: characters,
                                          isARepeat: false, keyCode: keyCode))
        }
        let unrelated = NSWindow()
        XCTAssertNotNil(view.filterMonitoredKeyDown(try key("x", 7, windowNumber: unrelated.windowNumber)))
        XCTAssertNotNil(view.filterMonitoredKeyDown(try key(" ", 49)))
        XCTAssertNotNil(view.filterMonitoredKeyDown(try key("\u{f701}", 125)))
        XCTAssertNotNil(view.filterMonitoredKeyDown(try key("c", 8, [.command])))
        XCTAssertNotNil(view.filterMonitoredKeyDown(try key("f", 3)))
        XCTAssertNotNil(view.filterMonitoredKeyDown(try key("f", 3, [.command], windowNumber: unrelated.windowNumber)))
        XCTAssertNil(view.filterMonitoredKeyDown(try key("f", 3, [.command])))
        let editor = try XCTUnwrap(field.currentEditor() as? NSTextView)
        XCTAssertTrue(window.firstResponder === editor)
        XCTAssertEqual(editor.string, "")
        for (char, code): (String, UInt16) in [("f", 3), ("o", 31), ("x", 7)] {
            let event = try key(char, code)
            XCTAssertNotNil(view.filterMonitoredKeyDown(event))
            editor.keyDown(with: event)
        }
        try await waitForSearch { view.searchMatch == NSRange(location: 5, length: 3) }
        let down = try XCTUnwrap(descendants(of: NSButton.self, in: view).first { $0.identifier?.rawValue == "nextSearchMatch" })
        try await waitForSearch { down.isEnabled }
        XCTAssertTrue(view.control(field, textView: editor, doCommandBy: #selector(NSResponder.moveDown(_:))))
        XCTAssertEqual(view.searchMatch, NSRange(location: 9, length: 3))
        XCTAssertTrue(window.firstResponder === editor, "Revealing a result must not steal typing focus")
        editor.setSelectedRange(NSRange(location: 0, length: 3))
        editor.insertText("Preview truncated", replacementRange: NSRange(location: 0, length: 3))
        try await waitForSearch { status.stringValue == "No matches" }
        XCTAssertNil(view.searchMatch, "The synthetic truncation notice is not source")
        XCTAssertTrue(view.control(field, textView: editor, doCommandBy: #selector(NSResponder.cancelOperation(_:))))
        XCTAssertEqual(field.stringValue, "")
        XCTAssertTrue(window.firstResponder === text)
    }

    @MainActor
    func testFinderSearchPanelOwnsTheEditorAndClosesOnDismissal() async throws {
        let rect = NSRect(x: 0, y: 0, width: 800, height: 480)
        let view = CodePreviewView(frame: rect)
        let hostedWindow = NSWindow(contentRect: rect, styleMask: [.titled], backing: .buffered, defer: false)
        hostedWindow.contentView = view
        defer { view.endSearch(); hostedWindow.orderOut(nil); hostedWindow.contentView = NSView() }
        let source = "first Zebra, second ZEBRA"
        view.displayPlainText(source, requiresSoftWrap: false)
        view.setSearchSource(source, complete: true)
        let target = CodePreviewView.FinderPreviewTarget(windowID: 1, frame: CGRect(x: 30, y: 80, width: 800, height: 530))
        view.finderPreviewTargetProvider = { target }
        XCTAssertTrue(view.showFinderSearch(attachedTo: target))
        let panel = try XCTUnwrap(NSApp.windows.first { $0.title == "Find in LightQuickLook" && $0.isVisible })
        XCTAssertTrue(panel.styleMask.contains(.nonactivatingPanel))
        XCTAssertTrue(panel.canBecomeKey)
        let content = try XCTUnwrap(panel.contentView)
        let input = try XCTUnwrap(descendants(of: PreviewFindField.self, in: content).first)
        let hint = try XCTUnwrap(descendants(of: NSTextField.self, in: content)
            .first { $0.identifier?.rawValue == "finderSearchKeyboardHint" })
        let editor = try XCTUnwrap(input.currentEditor() as? NSTextView)
        let inline = try XCTUnwrap(descendants(of: PreviewFindField.self, in: view).first)
        XCTAssertTrue(panel.firstResponder === editor)
        XCTAssertTrue(input.showsKeyboardFocusOutline, "Highlight the editor even before the first character")
        let decoration = try XCTUnwrap(input.focusDecoration)
        XCTAssertFalse(decoration.isHidden)
        let fill = try XCTUnwrap(decoration.layer?.backgroundColor)
        XCTAssertTrue(decoration.superview === input.superview)
        XCTAssertNil(decoration.hitTest(.zero), "The indicator must not intercept clicks on the search field")
        XCTAssertTrue(hint.isHidden, "There are no keyboard matches to navigate without a query")
        XCTAssertFalse(inline.showsKeyboardFocusOutline, "The mirrored toolbar field is not the keyboard editor")
        XCTAssertFalse(try XCTUnwrap(inline.focusDecoration).isHidden, "Finder's field mirrors the actual editor")
        XCTAssertFalse(hostedWindow.firstResponder === editor)
        content.layoutSubtreeIfNeeded()
        let initialFieldFrame = input.frame
        for (char, code): (String, UInt16) in [("z", 6), ("e", 14), ("b", 11), ("r", 15), ("a", 0)] {
            let event = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                                                      timestamp: 0, windowNumber: panel.windowNumber, context: nil,
                                                      characters: char, charactersIgnoringModifiers: char,
                                                      isARepeat: false, keyCode: code))
            panel.sendEvent(event)
        }
        XCTAssertEqual(editor.string, "zebra")
        XCTAssertEqual(inline.stringValue, "zebra")
        XCTAssertEqual(hint.stringValue, "↑ ↓ Matches")
        XCTAssertFalse(hint.isHidden)
        content.layoutSubtreeIfNeeded()
        XCTAssertEqual(input.frame, initialFieldFrame, "Showing the hint must not move or resize the field")
        input.needsDisplay = true
        input.displayIfNeeded()
        try await Task.sleep(for: .milliseconds(250))
        XCTAssertFalse(decoration.isHidden, "AppKit redrawing the field must not remove the indicator")
        XCTAssertEqual(decoration.layer?.backgroundColor, fill)
        let first = NSRange(location: 6, length: 5)
        try await waitForSearch { view.searchMatch == first }
        let next = try XCTUnwrap(descendants(of: NSButton.self, in: content).first { $0.identifier?.rawValue == "editor-nextSearchMatch" })
        let previous = try XCTUnwrap(descendants(of: NSButton.self, in: content).first { $0.identifier?.rawValue == "editor-previousSearchMatch" })
        try await waitForSearch { next.isEnabled }
        next.performClick(nil)
        XCTAssertEqual(view.searchMatch, NSRange(location: 20, length: 5))
        XCTAssertFalse(panel.isVisible, "A mouse navigation step releases the keyboard editor")
        XCTAssertTrue(decoration.isHidden)
        XCTAssertTrue(hint.isHidden)
        XCTAssertTrue(try XCTUnwrap(inline.focusDecoration).isHidden)
        XCTAssertEqual(inline.stringValue, "zebra")
        XCTAssertFalse(view.control(input, textView: editor, doCommandBy: #selector(NSResponder.moveDown(_:))),
                       "The closed editor must not claim a keyboard arrow")
        view.synchronizeFinderSearch(with: target)
        XCTAssertFalse(panel.isVisible, "A matching foreground check must not rearm the editor")
        XCTAssertTrue(view.showFinderSearch(attachedTo: target))
        XCTAssertFalse(decoration.isHidden, "Explicitly reentering the editor restores the focus cue")
        try await waitForSearch { previous.isEnabled && !next.isEnabled }
        func arrow(_ character: String, _ keyCode: Int, modifiers: NSEvent.ModifierFlags = [.function, .numericPad]) throws -> NSEvent {
            try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers,
                                          timestamp: 0, windowNumber: panel.windowNumber, context: nil,
                                          characters: character, charactersIgnoringModifiers: character,
                                          isARepeat: false, keyCode: UInt16(keyCode)))
        }
        panel.sendEvent(try arrow("\u{f700}", kVK_UpArrow))
        XCTAssertEqual(view.searchMatch, first)
        try await waitForSearch { next.isEnabled && !previous.isEnabled }
        panel.sendEvent(try arrow("\u{f700}", kVK_UpArrow))
        XCTAssertEqual(view.searchMatch, first, "Up at the first result must not wrap")
        panel.sendEvent(try arrow("\u{f701}", kVK_DownArrow))
        XCTAssertEqual(view.searchMatch, NSRange(location: 20, length: 5))
        try await waitForSearch { previous.isEnabled && !next.isEnabled }
        panel.sendEvent(try arrow("\u{f701}", kVK_DownArrow))
        XCTAssertEqual(view.searchMatch, NSRange(location: 20, length: 5), "Down at the last result must not wrap")
        let cancel = try XCTUnwrap((input.cell as? NSSearchFieldCell)?.cancelButtonCell)
        let action = try XCTUnwrap(cancel.action)
        XCTAssertTrue(NSApp.sendAction(action, to: cancel.target, from: cancel))
        XCTAssertFalse(panel.isVisible, "Cancel must give the keyboard back to Finder")
        XCTAssertFalse(input.showsKeyboardFocusOutline)
        XCTAssertFalse(inline.showsKeyboardFocusOutline)
        XCTAssertTrue(decoration.isHidden)
        XCTAssertTrue(hint.isHidden)
        XCTAssertEqual(editor.string, "")
        XCTAssertEqual(inline.stringValue, "")
        XCTAssertNil(view.searchMatch)
        XCTAssertFalse(previous.isEnabled)
        XCTAssertFalse(next.isEnabled)
        view.synchronizeFinderSearch(with: target)
        XCTAssertFalse(panel.isVisible, "The same foreground preview must not reopen an editor after clearing")
        XCTAssertTrue(view.showFinderSearch(attachedTo: target))
        XCTAssertTrue(input.showsKeyboardFocusOutline)
        XCTAssertFalse(decoration.isHidden)
        XCTAssertTrue(hint.isHidden)
        let reopened = try XCTUnwrap(input.currentEditor() as? NSTextView)
        reopened.insertText("zebra", replacementRange: NSRange(location: 0, length: 0))
        try await waitForSearch { next.isEnabled }
        XCTAssertEqual(view.searchMatch, first, "Search works again after explicitly reopening the editor")
        panel.resignKey()
        panel.becomeKey()
        XCTAssertTrue(decoration.isHidden, "A passive AppKit key-window transition must not rearm the cue")
        XCTAssertTrue(hint.isHidden)
        try await waitForSearch { !panel.isVisible }
        XCTAssertEqual(inline.stringValue, "zebra", "Passive focus loss does not clear the query")
        view.endSearch()
        XCTAssertFalse(panel.isVisible)
        XCTAssertEqual(inline.stringValue, "")
        XCTAssertNil(view.searchMatch)
    }

    @MainActor
    func testFinderBackspaceToEmptyKeepsFocusAndAcceptsAnotherSearch() async throws {
        let frame = NSRect(x: 0, y: 0, width: 800, height: 480)
        let view = CodePreviewView(frame: frame)
        let host = NSWindow(contentRect: frame, styleMask: [.titled], backing: .buffered, defer: false)
        host.contentView = view
        let target = CodePreviewView.FinderPreviewTarget(windowID: 1, frame: frame)
        view.finderPreviewTargetProvider = { target }
        defer { view.endSearch(); host.orderOut(nil); host.contentView = NSView() }
        let source = "alpha first\nzebra second\nzebra third"
        view.displayPlainText(source, requiresSoftWrap: false)
        view.setSearchSource(source, complete: true)
        view.handleFinderSearchShortcut()
        try await waitForSearch { NSApp.windows.contains { $0.title == "Find in LightQuickLook" && $0.isVisible } }
        let panel = try XCTUnwrap(NSApp.windows.first { $0.title == "Find in LightQuickLook" && $0.isVisible })
        let content = try XCTUnwrap(panel.contentView)
        let field = try XCTUnwrap(descendants(of: PreviewFindField.self, in: content).first)
        let editor = try XCTUnwrap(field.currentEditor() as? NSTextView)
        let toolbar = try XCTUnwrap(descendants(of: PreviewFindField.self, in: view).first)
        let hint = try XCTUnwrap(descendants(of: NSTextField.self, in: content)
            .first { $0.identifier?.rawValue == "finderSearchKeyboardHint" })
        func sendKey(_ character: String, _ keyCode: Int) throws {
            let event = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                                                      timestamp: 0, windowNumber: panel.windowNumber, context: nil,
                                                      characters: character, charactersIgnoringModifiers: character,
                                                      isARepeat: false, keyCode: UInt16(keyCode)))
            panel.sendEvent(event)
        }
        for (character, code) in [("a", kVK_ANSI_A), ("l", kVK_ANSI_L)] {
            try sendKey(character, code)
        }
        try await waitForSearch { view.searchMatch == NSRange(location: 0, length: 2) }
        XCTAssertFalse(hint.isHidden)

        try sendKey("\u{7f}", kVK_Delete)
        try sendKey("\u{7f}", kVK_Delete)
        // A live NSSearchField can send its ordinary action as well as an
        // edit notification. That action is not the cancel button.
        XCTAssertTrue(NSApp.sendAction(try XCTUnwrap(field.action), to: field.target, from: field))
        XCTAssertEqual(editor.string, "")
        XCTAssertEqual(toolbar.stringValue, "")
        XCTAssertNil(view.searchMatch)
        XCTAssertTrue(panel.isVisible, "Deleting the last character must not close Find")
        XCTAssertTrue(panel.firstResponder === editor)
        XCTAssertTrue(field.showsKeyboardFocusOutline)
        XCTAssertFalse(try XCTUnwrap(toolbar.focusDecoration).isHidden)
        XCTAssertTrue(hint.isHidden, "There are no matches to navigate yet")

        for (character, code) in [("z", kVK_ANSI_Z), ("e", kVK_ANSI_E)] {
            try sendKey(character, code)
        }
        XCTAssertEqual(editor.string, "ze")
        XCTAssertEqual(toolbar.stringValue, "ze")
        try await waitForSearch { view.searchMatch == (source as NSString).range(of: "ze") }
        XCTAssertFalse(hint.isHidden)
    }

    @MainActor
    func testFinderSearchReleasesFocusOnWindowSwitchAndMove() async throws {
        let frame = NSRect(x: 0, y: 0, width: 800, height: 480)
        let view = CodePreviewView(frame: frame)
        let host = NSWindow(contentRect: frame, styleMask: [.titled], backing: .buffered, defer: false)
        host.contentView = view
        defer { view.endSearch(); host.orderOut(nil); host.contentView = NSView() }
        let target = CodePreviewView.FinderPreviewTarget(windowID: 1, frame: frame)
        let moved = CodePreviewView.FinderPreviewTarget(windowID: 1, frame: frame.offsetBy(dx: 30, dy: 20))
        let other = CodePreviewView.FinderPreviewTarget(windowID: 2, frame: frame)
        let source = "alpha first\nALPHA next"
        view.displayPlainText(source, requiresSoftWrap: false)
        view.setSearchSource(source, complete: true)
        XCTAssertTrue(view.showFinderSearch(attachedTo: target))
        let panel = try XCTUnwrap(NSApp.windows.first { $0.title == "Find in LightQuickLook" && $0.isVisible })
        let inline = try XCTUnwrap(descendants(of: NSSearchField.self, in: view).first)
        let field = try XCTUnwrap(descendants(of: NSSearchField.self, in: try XCTUnwrap(panel.contentView)).first)
        let editor = try XCTUnwrap(field.currentEditor() as? NSTextView)
        editor.insertText("alpha", replacementRange: NSRange(location: 0, length: 0))
        let next = try XCTUnwrap(descendants(of: NSButton.self, in: view)
            .first { $0.identifier?.rawValue == "nextSearchMatch" })
        try await waitForSearch { next.isEnabled }

        for newTarget in [nil, other, moved] {
            XCTAssertTrue(view.showFinderSearch(attachedTo: target))
            view.synchronizeFinderSearch(with: newTarget)
            XCTAssertFalse(panel.isVisible, "Leaving, switching or moving a preview must dismiss the keyboard editor")
            view.synchronizeFinderSearch(with: target)
            XCTAssertFalse(panel.isVisible, "Returning to the preview must not take the keyboard back")
            XCTAssertEqual(inline.stringValue, "alpha")
        }

        XCTAssertTrue(view.showFinderSearch(attachedTo: target))
        let text = try XCTUnwrap(descendants(of: NSTextView.self, in: view)
            .first { $0.identifier?.rawValue == "previewSourceText" })
        view.releaseFinderSearchFocus() // The native source mouse-down calls the same path.
        host.makeFirstResponder(text)
        let selection = (source as NSString).range(of: "first")
        text.setSelectedRange(selection)
        view.synchronizeFinderSearch(with: target)
        XCTAssertFalse(panel.isVisible)
        XCTAssertEqual(text.selectedRange(), selection)
        XCTAssertTrue(host.firstResponder === text)

        for (characters, code, modifiers): (String, Int, NSEvent.ModifierFlags) in
            [("\u{f701}", kVK_DownArrow, []), ("\u{f700}", kVK_UpArrow, []), ("c", kVK_ANSI_C, [.command])] {
            let event = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers,
                                                       timestamp: 0, windowNumber: host.windowNumber, context: nil,
                                                       characters: characters, charactersIgnoringModifiers: characters,
                                                       isARepeat: false, keyCode: UInt16(code)))
            XCTAssertNotNil(view.filterMonitoredKeyDown(event), "Source selection must not intercept Finder keys")
        }
        next.performClick(nil)
        XCTAssertEqual(view.searchMatch, (source as NSString).range(of: "ALPHA"))
        XCTAssertFalse(panel.isVisible, "The toolbar match buttons navigate without taking keyboard focus")
    }

    @MainActor
    func testToolbarCancelClearsMatchesEvenWithoutAFieldEditor() async throws {
        let view = CodePreviewView(frame: NSRect(x: 0, y: 0, width: 800, height: 480))
        let field = try XCTUnwrap(descendants(of: NSSearchField.self, in: view).first)
        let text = try XCTUnwrap(descendants(of: NSTextView.self, in: view).first { $0.identifier?.rawValue == "previewSourceText" })
        let next = try XCTUnwrap(descendants(of: NSButton.self, in: view).first { $0.identifier?.rawValue == "nextSearchMatch" })
        let source = "alpha ALPHA"
        view.displayPlainText(source, requiresSoftWrap: false)
        view.setSearchSource(source, complete: true)
        field.stringValue = "alpha"
        view.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: field))
        try await waitForSearch { next.isEnabled }
        let cancel = try XCTUnwrap((field.cell as? NSSearchFieldCell)?.cancelButtonCell)
        XCTAssertNil(field.currentEditor())
        XCTAssertTrue(NSApp.sendAction(try XCTUnwrap(cancel.action), to: cancel.target, from: cancel))
        XCTAssertEqual(field.stringValue, "")
        XCTAssertNil(view.searchMatch)
        XCTAssertFalse(next.isEnabled)
        XCTAssertNil(text.textStorage?.attribute(.backgroundColor, at: 0, effectiveRange: nil), "Clear removes the match mark")
        try await Task.sleep(for: .milliseconds(120))
        XCTAssertNil(view.searchMatch, "A completed older search must not restore the mark")
    }

    @MainActor
    func testSearchReevaluatesOnFullLoadAndNavigatesIndexedFile() async throws {
        let rect = NSRect(x: 0, y: 0, width: 800, height: 480)
        let view = CodePreviewView(frame: rect)
        let window = NSWindow(contentRect: rect, styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = view
        window.orderFront(nil)
        defer { window.orderOut(nil); window.contentView = NSView() }
        let field = try XCTUnwrap(descendants(of: NSSearchField.self, in: view).first)
        let status = try XCTUnwrap(descendants(of: NSTextField.self, in: view).first { $0.identifier?.rawValue == "previewSearchStatus" })
        let scroll = try XCTUnwrap(descendants(of: NSScrollView.self, in: view).first)
        let text = try XCTUnwrap(descendants(of: NSTextView.self, in: view).first { $0.identifier?.rawValue == "previewSourceText" })
        let buttons = descendants(of: NSButton.self, in: view)
        let previous = try XCTUnwrap(buttons.first { $0.identifier?.rawValue == "previousSearchMatch" })
        let next = try XCTUnwrap(buttons.first { $0.identifier?.rawValue == "nextSearchMatch" })
        let row = "{\"id\":123,\"name\":\"ordinary preview row\"}\n"
        let prefix = String(repeating: row, count: 350)
        let source = prefix + String(repeating: row, count: 18_000) + "{\"value\":\"needle FIRST\"}\n"
            + String(repeating: row, count: 38_000) + "{\"value\":\"NEEDLE SECOND\"}\n" + String(repeating: row, count: 12_000)
        let first = (source as NSString).range(of: "needle")
        let second = (source as NSString).range(of: "NEEDLE")
        view.displayPlainText(prefix, requiresSoftWrap: false)
        view.setSearchSource(prefix, complete: false)
        field.stringValue = "NeEdLe"
        view.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: field))
        XCTAssertEqual(status.stringValue, "Searching…")
        XCTAssertNil(view.searchMatch)
        let index = try XCTUnwrap(LogicalLineIndex.forIndexedPreview(text: source))
        view.finishLoadingText(source, source: source, wraps: false, index: index, notice: nil, preservingPrefix: true)
        view.setSearchSource(source, complete: true)
        try await waitForSearch { next.isEnabled }
        XCTAssertFalse(previous.isEnabled)
        XCTAssertEqual(view.searchMatch, first)
        XCTAssertGreaterThan(scroll.contentView.bounds.minY, 100_000)
        XCTAssertTrue(text.string.contains("needle FIRST"))
        let local = NSRange(try XCTUnwrap(text.string.range(of: "needle")), in: text.string)
        XCTAssertNotNil(text.textStorage?.attribute(.backgroundColor, at: local.location, effectiveRange: nil))
        next.performClick(nil)
        try await waitForSearch { previous.isEnabled }
        XCTAssertFalse(next.isEnabled)
        XCTAssertEqual(view.searchMatch, second)
        XCTAssertTrue(text.string.contains("NEEDLE SECOND"))
        previous.performClick(nil)
        try await waitForSearch { next.isEnabled }
        XCTAssertEqual(view.searchMatch, first)
        XCTAssertFalse(scroll.documentView === text)
        XCTAssertLessThan(text.string.utf16.count, 15_000)
        view.reset()
        XCTAssertNil(view.searchMatch)
        XCTAssertEqual(field.stringValue, "")
        XCTAssertFalse(next.isEnabled)
    }

    @MainActor
    private func waitForSearch(_ condition: () -> Bool, file: StaticString = #filePath, line: UInt = #line) async throws {
        for _ in 0..<200 {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTFail("Search did not reach expected state", file: file, line: line)
    }

    @MainActor
    func testWrappedSearchCentersAMatchAndKeepsSourceSelection() async throws {
        let rect = NSRect(x: 0, y: 0, width: 800, height: 480)
        let preview = CodePreviewView(frame: rect)
        let window = NSWindow(contentRect: rect, styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = preview
        window.orderFront(nil)
        defer { window.orderOut(nil); window.contentView = NSView() }
        let field = try XCTUnwrap(descendants(of: NSSearchField.self, in: preview).first)
        let scroll = try XCTUnwrap(descendants(of: NSScrollView.self, in: preview).first)
        let sourceTextView = try XCTUnwrap(scroll.documentView as? NSTextView)
        let filler = String(repeating: "{\"value\":\"ordinary preview row\"},", count: 8_000)
        let source = "[" + filler + "{\"value\":\"centered needle\"}," + filler + "{}]"
        preview.displayPlainText(source, requiresSoftWrap: true)
        preview.setSearchSource(source, complete: true)
        let selection = NSRange(location: 1, length: 5)
        sourceTextView.setSelectedRange(selection)
        window.layoutIfNeeded()
        window.displayIfNeeded()
        field.stringValue = "centered needle"
        preview.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: field))
        let match = (source as NSString).range(of: field.stringValue)
        try await waitForSearch { preview.searchMatch == match }
        XCTAssertEqual(sourceTextView.selectedRange(), selection)
        XCTAssertNotNil(sourceTextView.textStorage?.attribute(.backgroundColor, at: match.location, effectiveRange: nil))
        let position = try XCTUnwrap(scroll.verticalScroller?.doubleValue)
        XCTAssertEqual(position, 0.5, accuracy: 0.04)
    }

    @MainActor
    func testTerraformSearchJumpsDisplayMatchAndNeighboringRows() async throws {
        let rect = NSRect(x: 0, y: 0, width: 720, height: 440)
        let view = CodePreviewView(frame: rect)
        let window = NSWindow(contentRect: rect, styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = view
        window.orderFront(nil)
        defer { window.orderOut(nil); window.contentView = NSView() }
        let field = try XCTUnwrap(descendants(of: NSSearchField.self, in: view).first)
        let scroll = try XCTUnwrap(descendants(of: NSScrollView.self, in: view).first)
        let text = try XCTUnwrap(descendants(of: NSTextView.self, in: view).first { $0.identifier?.rawValue == "previewSourceText" })
        let buttons = descendants(of: NSButton.self, in: view)
        let next = try XCTUnwrap(buttons.first { $0.identifier?.rawValue == "nextSearchMatch" })
        let previous = try XCTUnwrap(buttons.first { $0.identifier?.rawValue == "previousSearchMatch" })
        let marker = "    {\"enabled\": false, \"name\": \"match\"},\n"
        let short = "    {\"enabled\": true, \"name\": \"filler\"},\n"
        let long = "    {\"name\": \"" + String(repeating: "wide text for wrap ", count: 1_050) + "\"},\n"

        for indexed in [true, false] {
            view.reset()
            let filler = indexed ? String(repeating: short, count: 9_000)
                                 : String(repeating: long + String(repeating: short, count: 69), count: 45)
            let source = "{\"version\":4,\"resources\":[\n" + marker + filler + marker + filler + marker + "{}\n]}\n"
            let matches = try XCTUnwrap(try PreviewTextSearch.first(in: source, query: "fals", startingAt: 0))
            let middle = try XCTUnwrap(try PreviewTextSearch.neighbors(in: source, query: "fals", around: matches).next)
            let last = try XCTUnwrap(try PreviewTextSearch.neighbors(in: source, query: "fals", around: middle).next)
            let index = try LogicalLineIndex.forIndexedPreview(text: source)
            XCTAssertEqual(index != nil, indexed)
            XCTAssertEqual(TextLayoutPolicy.requiresSoftWrap(source), !indexed)
            view.finishLoadingText(source, source: source, wraps: !indexed, index: index, notice: nil,
                                   preservingPrefix: false)
            XCTAssertEqual(scroll.documentView === text, !indexed)
            view.setSearchSource(source, complete: true)
            let firstBatch = try HighlightPipeline.initialBatch(text: source, language: .json)
            view.startViewportHighlighting(ViewportHighlightSession(text: source, language: .json, initial: firstBatch),
                                           initial: indexed ? nil : firstBatch?.batch)
            window.layoutIfNeeded()
            window.displayIfNeeded()
            let edits = SearchStorageEditRecorder()
            NotificationCenter.default.addObserver(edits, selector: #selector(SearchStorageEditRecorder.didProcessEditing(_:)),
                                                   name: NSTextStorage.didProcessEditingNotification, object: text.textStorage)
            defer { NotificationCenter.default.removeObserver(edits) }

            func checkViewport(_ result: NSRange) throws {
                XCTAssertEqual(view.searchMatch, result)
                let storage = try XCTUnwrap(text.textStorage)
                var marked: NSRange?
                storage.enumerateAttribute(.backgroundColor, in: NSRange(location: 0, length: storage.length)) { value, range, stop in
                    if value != nil { marked = range; stop.pointee = true }
                }
                let local = try XCTUnwrap(marked)
                XCTAssertEqual((storage.string as NSString).substring(with: local), "fals")
                if !indexed { XCTAssertEqual(local, result) }
                let manager = try XCTUnwrap(text.textLayoutManager)
                let content = try XCTUnwrap(manager.textContentManager)
                let location = try XCTUnwrap(content.location(content.documentRange.location, offsetBy: local.location))
                let end = try XCTUnwrap(content.location(location, offsetBy: local.length))
                let range = try XCTUnwrap(NSTextRange(location: location, end: end))
                let viewport = try XCTUnwrap(manager.textViewportLayoutController.viewportRange)
                var matchRect: CGRect?
                manager.enumerateTextSegments(in: range, type: .standard) { _, box, _, _ in
                    matchRect = box.offsetBy(dx: text.textContainerOrigin.x, dy: text.textContainerOrigin.y)
                    return false
                }
                let matchBounds = try XCTUnwrap(matchRect)
                let visible = text.visibleRect
                XCTAssertTrue(visible.intersects(matchBounds), "The matching glyphs must be in the visible area: \(visible) vs \(matchBounds)")
                var coveredHeight: CGFloat = 0
                manager.enumerateTextLayoutFragments(from: viewport.location) { fragment in
                    let frame = fragment.layoutFragmentFrame.offsetBy(dx: text.textContainerOrigin.x, dy: text.textContainerOrigin.y)
                    if frame.minY >= visible.maxY { return false }
                    if fragment.state == .layoutAvailable {
                        coveredHeight += max(0, min(frame.maxY, visible.maxY) - max(frame.minY, visible.minY))
                    }
                    return true
                }
                XCTAssertGreaterThan(coveredHeight, visible.height * 0.75,
                                     "Laid-out rows must cover the visible area, not just the match")
            }

            field.stringValue = "fals"
            view.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: field))
            try await waitForSearch { next.isEnabled }
            try checkViewport(matches)
            for (button, result, opposite) in [(next, middle, previous), (next, last, previous),
                                               (previous, middle, next), (previous, matches, next)] {
                try await waitForSearch { button.isEnabled }
                edits.ranges.removeAll()
                button.performClick(nil)
                if !indexed {
                    XCTAssertFalse(edits.ranges.isEmpty)
                    XCTAssertLessThan(edits.ranges.map(\.length).max() ?? 0, 4_096,
                                      "Moving the search mark must not invalidate the span between distant matches")
                }
                try checkViewport(result)
                try await waitForSearch { opposite.isEnabled }
                window.displayIfNeeded()
                if !indexed { try await Task.sleep(for: .milliseconds(350)) }
                try checkViewport(result)
            }
            if !indexed {
                NotificationCenter.default.post(name: NSScrollView.didLiveScrollNotification, object: scroll)
                let clip = scroll.contentView
                clip.scroll(to: NSPoint(x: 0, y: 0))
                scroll.reflectScrolledClipView(clip)
                try await Task.sleep(for: .milliseconds(350))
                XCTAssertEqual(clip.bounds.minY, 0, accuracy: 1, "A manual scroll must cancel pending search alignment")
            }
        }
    }

    @MainActor
    func testSecondSearchJumpKeepsViewportLaidOutAfterSyntaxRepaint() async throws {
        let frame = NSRect(x: 0, y: 0, width: 900, height: 650)
        let view = CodePreviewView(frame: frame)
        let window = NSWindow(contentRect: frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = view
        window.orderFront(nil)
        defer { window.orderOut(nil); window.contentView = NSView() }
        let field = try XCTUnwrap(descendants(of: NSSearchField.self, in: view).first)
        let next = try XCTUnwrap(descendants(of: NSButton.self, in: view).first { $0.identifier?.rawValue == "nextSearchMatch" })
        let text = try XCTUnwrap(descendants(of: NSTextView.self, in: view).first { $0.identifier?.rawValue == "previewSourceText" })
        let hits: Set<Int> = [31, 82, 234, 235, 237]
        let rows = (1...851).map { row in
            let label = row == 73 ? String(repeating: "w", count: 182) : "sample-\(row)"
            let enabled = hits.contains(row) ? "false" : "true"
            return "  {\"name\":\"\(label)\",\"enabled\":\(enabled)}" + (row == 851 ? "" : ",")
        }
        let source = "[\n" + rows.joined(separator: "\n") + "\n]\n"
        XCTAssertFalse(TextLayoutPolicy.requiresSoftWrap(source))
        XCTAssertNil(try LogicalLineIndex.forIndexedPreview(text: source))
        // Use the ordinary TextKit path, with the same progressive transition
        // and syntax pass exercised by Finder for a modest .tfstate file.
        let prefix = String(decoding: source.utf8.prefix(16_384), as: UTF8.self)
        view.displayPlainText(prefix, requiresSoftWrap: false)
        view.finishLoadingText(source, source: source, wraps: false, index: nil, notice: nil, preservingPrefix: true)
        view.setSearchSource(source, complete: true)
        let initial = try HighlightPipeline.initialBatch(text: source, language: .json)
        view.startViewportHighlighting(ViewportHighlightSession(text: source, language: .json, initial: initial),
                                       initial: initial?.batch)
        window.layoutIfNeeded()
        window.displayIfNeeded()
        field.stringValue = "fals"
        view.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: field))
        var target = try XCTUnwrap(try PreviewTextSearch.first(in: source, query: "fals", startingAt: 0))
        try await waitForSearch { next.isEnabled }
        for _ in 0..<2 {
            target = try XCTUnwrap(try PreviewTextSearch.neighbors(in: source, query: "fals", around: target).next)
            next.performClick(nil)
            try await waitForSearch { next.isEnabled }
            try await Task.sleep(for: .milliseconds(260))
        }
        XCTAssertEqual(view.searchMatch, target)
        let manager = try XCTUnwrap(text.textLayoutManager)
        let viewport = try XCTUnwrap(manager.textViewportLayoutController.viewportRange)
        let visible = text.visibleRect.offsetBy(dx: -text.textContainerOrigin.x, dy: -text.textContainerOrigin.y)
        var end = visible.minY
        var gap = false
        manager.enumerateTextLayoutFragments(from: viewport.location) { fragment in
            guard fragment.rangeInElement.location.compare(viewport.endLocation) != .orderedDescending else { return false }
            guard fragment.state == .layoutAvailable else { return true }
            let rect = fragment.layoutFragmentFrame
            if rect.maxY <= visible.minY { return true }
            if rect.minY > end + 2 { gap = true; return false }
            end = max(end, rect.maxY)
            return end < visible.maxY - 2
        }
        XCTAssertFalse(gap, "No missing band is allowed in the visible text")
        XCTAssertGreaterThanOrEqual(end, visible.maxY - 2, "Deferred syntax paint must leave the entire viewport laid out")
    }

    func testBundleRegistrationDoesNotClaimMarkdown() throws {
        let repositoryRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()

        func propertyList(at relativePath: String) throws -> [String: Any] {
            let data = try Data(contentsOf: repositoryRoot.appendingPathComponent(relativePath))
            return try XCTUnwrap(
                PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
            )
        }

        let host = try propertyList(at: "LightQuickLook/Info.plist")
        XCTAssertNil(host["UTImportedTypeDeclarations"])
        let exportedTypes = try XCTUnwrap(host["UTExportedTypeDeclarations"] as? [[String: Any]])
        let jsonLinesType = try XCTUnwrap(exportedTypes.first {
            $0["UTTypeIdentifier"] as? String == "io.github.uponom.lightquicklook.json-lines"
        })
        XCTAssertEqual(jsonLinesType["UTTypeConformsTo"] as? [String], ["public.json"])
        let jsonLinesTags = try XCTUnwrap(jsonLinesType["UTTypeTagSpecification"] as? [String: Any])
        XCTAssertEqual(jsonLinesTags["public.filename-extension"] as? [String], ["jsonl"])
        let terraformStateType = try XCTUnwrap(exportedTypes.first {
            $0["UTTypeIdentifier"] as? String == "io.github.uponom.lightquicklook.terraform-state"
        })
        XCTAssertEqual(terraformStateType["UTTypeConformsTo"] as? [String], ["public.json"])
        let terraformStateTags = try XCTUnwrap(terraformStateType["UTTypeTagSpecification"] as? [String: Any])
        XCTAssertEqual(terraformStateTags["public.filename-extension"] as? [String], ["tfstate"])
        let exportedIdentifiers = Set(exportedTypes.compactMap { $0["UTTypeIdentifier"] as? String })
        XCTAssertFalse(exportedIdentifiers.contains("public.toml"))
        XCTAssertFalse(exportedIdentifiers.contains("com.microsoft.ini"))

        let preview = try propertyList(at: "LightQuickLookPreview/Info.plist")
        let extensionDictionary = try XCTUnwrap(preview["NSExtension"] as? [String: Any])
        let attributes = try XCTUnwrap(extensionDictionary["NSExtensionAttributes"] as? [String: Any])
        let supportedTypes = try XCTUnwrap(attributes["QLSupportedContentTypes"] as? [String])
        XCTAssertFalse(supportedTypes.contains("net.daringfireball.markdown"))
        XCTAssertEqual(Set(supportedTypes), [
            "public.yaml",
            "public.json",
            "public.toml",
            "com.microsoft.ini",
            "public.shell-script",
            "public.bash-script",
            "io.github.uponom.lightquicklook.powershell-source",
            "io.github.uponom.lightquicklook.hcl-source",
            "io.github.uponom.lightquicklook.json-lines",
            "io.github.uponom.lightquicklook.terraform-state",
        ])
    }

    func testLanguageDetectionUsesExtensionsBeforeGuessing() {
        XCTAssertEqual(LanguageDetector.detect(url: URL(fileURLWithPath: "/tmp/a.yml")), .yaml)
        XCTAssertEqual(LanguageDetector.detect(url: URL(fileURLWithPath: "/tmp/a.jsonl")), .json)
        XCTAssertEqual(LanguageDetector.detect(url: URL(fileURLWithPath: "/tmp/terraform.tfstate")), .json)
        XCTAssertEqual(LanguageDetector.detect(url: URL(fileURLWithPath: "/tmp/a.toml")), .toml)
        XCTAssertEqual(LanguageDetector.detect(url: URL(fileURLWithPath: "/tmp/a.ini")), .ini)
        XCTAssertEqual(LanguageDetector.detect(url: URL(fileURLWithPath: "/tmp/a.psd1")), .powerShell)
        XCTAssertEqual(LanguageDetector.detect(url: URL(fileURLWithPath: "/tmp/a.tfvars")), .terraform)
        XCTAssertEqual(LanguageDetector.detect(url: URL(fileURLWithPath: "/tmp/tool"), prefix: "#!/usr/bin/env bash\n"), .bash)
        XCTAssertEqual(LanguageDetector.detect(url: URL(fileURLWithPath: "/tmp/tool"), prefix: "plain"), .plain)
    }

    func testLongLinePolicyOnlyWrapsPathologicalLines() {
        XCTAssertFalse(TextLayoutPolicy.requiresSoftWrap("short\nlines\n", threshold: 8))
        XCTAssertTrue(TextLayoutPolicy.requiresSoftWrap("123456789", threshold: 8))
        XCTAssertFalse(TextLayoutPolicy.requiresSoftWrap("1234\n1234", threshold: 8))
    }

    private func contrastRatio(_ foreground: ThemeRGBColor, _ background: ThemeRGBColor) -> Double {
        func luminance(_ color: ThemeRGBColor) -> Double {
            func linear(_ component: UInt8) -> Double {
                let value = Double(component) / 255
                return value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
            }
            return 0.2126 * linear(color.red) + 0.7152 * linear(color.green) + 0.0722 * linear(color.blue)
        }

        let first = luminance(foreground)
        let second = luminance(background)
        return (max(first, second) + 0.05) / (min(first, second) + 0.05)
    }

    private func nsColorHex(_ color: NSColor) -> UInt32? {
        guard let converted = color.usingColorSpace(.sRGB) else { return nil }
        func component(_ value: CGFloat) -> UInt32 {
            UInt32((value * 255).rounded())
        }
        return component(converted.redComponent) << 16 |
            component(converted.greenComponent) << 8 |
            component(converted.blueComponent)
    }

    @MainActor
    private func descendants<T: NSView>(of type: T.Type, in root: NSView) -> [T] {
        root.subviews.flatMap { child -> [T] in
            var matches = (child as? T).map { [$0] } ?? []
            matches.append(contentsOf: descendants(of: type, in: child))
            return matches
        }
    }

    @MainActor
    func testProgressiveIndexedPreviewScrollsAndHighlightsWithoutMaterializingDocument() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".jsonl")
        defer { try? FileManager.default.removeItem(at: url) }
        let source = (1...24_000).map { "{\"row\":\($0),\"enabled\":true,\"name\":\"test row\"}\n" }.joined()
        try Data(source.utf8).write(to: url)
        let preview = PreviewViewController()
        let view = try XCTUnwrap(preview.view as? CodePreviewView)
        view.setThemePreference(.light, persist: false)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 480),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = view
        window.orderFront(nil)
        defer { window.orderOut(nil); window.contentView = NSView() }
        let scroll = try XCTUnwrap(descendants(of: NSScrollView.self, in: view).first)
        let text = try XCTUnwrap(descendants(of: NSTextView.self, in: view).first { $0.identifier?.rawValue == "previewSourceText" })
        var callbacks = 0
        try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, Error>) in
            preview.preparePreviewOfFile(at: url) { error in
                callbacks += 1
                guard callbacks == 1 else { XCTFail("Quick Look completion sent twice"); return }
                XCTAssertEqual(text.string.utf8.count, PreviewPolicy.firstScreenBytes)
                XCTAssertEqual(view.highlightedTokenCount, 0, "First text must not wait for the lexer")
                window.layoutIfNeeded()
                window.displayIfNeeded()
                let clip = scroll.contentView
                clip.scroll(to: NSPoint(x: 0, y: 80))
                scroll.reflectScrolledClipView(clip)
                XCTAssertGreaterThan(clip.bounds.minY, 0, "The prefix must already be scrollable")
                if let error { done.resume(throwing: error) } else { done.resume() }
            }
        }
        for _ in 0..<160 where scroll.documentView === text {
            try await Task.sleep(for: .milliseconds(10))
        }
        let surface = try XCTUnwrap(scroll.documentView)
        XCTAssertFalse(surface === text)
        XCTAssertGreaterThan(surface.frame.height, 240_000)
        let clip = scroll.contentView
        XCTAssertEqual(clip.bounds.minY, 80, accuracy: 2, "Installing the index must keep the initial scroll position")
        let lines = try XCTUnwrap(descendants(of: NSButton.self, in: view).first { $0.identifier?.rawValue == "lineNumbers" })
        lines.performClick(nil)
        let expectedColor = VSCode2026Theme.light.color(for: .property).hex
        let desired = 17_000
        let rowHeight = (surface.frame.height - 2 * text.textContainerInset.height) / 24_001
        let scroller = try XCTUnwrap(scroll.verticalScroller)
        for row in [4_000, desired] {
            let y = CGFloat(row - 1) * rowHeight
            clip.scroll(to: NSPoint(x: clip.bounds.minX, y: y))
            scroll.reflectScrolledClipView(clip)
            window.layoutIfNeeded()
            window.displayIfNeeded()
            XCTAssertEqual(scroller.doubleValue, y / (surface.frame.height - clip.bounds.height), accuracy: 0.01)
        }
        let visibleKey = try XCTUnwrap(text.string.range(of: "\"row\":\(desired),"))
        let range = NSRange(visibleKey, in: text.string)
        for _ in 0..<200 where !view.visibleLineNumbers.contains(desired)
            || nsColorHex(view.foregroundColor(atUTF16Offset: range.location + 1)) != expectedColor {
            window.layoutIfNeeded()
            window.displayIfNeeded()
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertTrue(view.visibleLineNumbers.contains(desired), "The gutter should show global source line numbers")
        XCTAssertEqual(nsColorHex(view.foregroundColor(atUTF16Offset: range.location + 1)), expectedColor)
        XCTAssertLessThan(text.string.utf16.count, 12_000, "TextKit should still lay out only a small window")
        XCTAssertNotNil(text.textLayoutManager)
        view.adjustFontSize(by: 1)
        window.layoutIfNeeded()
        XCTAssertTrue(text.string.contains("\"row\":\(desired),"), "Zoom must keep the source position")
        text.selectAll(nil)
        XCTAssertTrue(scroll.documentView === text, "Native whole-document commands must see the entire file")
        XCTAssertEqual(text.selectedRange().length, source.utf16.count)
        XCTAssertEqual(text.string, source)
        XCTAssertEqual(callbacks, 1)
    }

    @MainActor
    func testWrappedPreviewCompletesWithoutReopeningAndStaleLoadDoesNotReplaceNextFile() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let largeURL = dir.appendingPathComponent("large.json")
        let smallURL = dir.appendingPathComponent("small.json")
        let source = "[" + String(repeating: "12345,", count: 20_000) + "false]"
        let small = #"{"new":true}"#
        try Data(source.utf8).write(to: largeURL)
        try Data(small.utf8).write(to: smallURL)
        let preview = PreviewViewController()
        let view = try XCTUnwrap(preview.view as? CodePreviewView)
        let text = try XCTUnwrap(descendants(of: NSTextView.self, in: view).first)
        var largeCallbacks = 0
        func beginLarge() async throws {
            try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, Error>) in
                var sent = false
                preview.preparePreviewOfFile(at: largeURL) { error in
                    largeCallbacks += 1
                    guard !sent else { XCTFail("Duplicate completion"); return }
                    sent = true
                    XCTAssertEqual(text.string.utf8.count, PreviewPolicy.firstScreenBytes)
                    XCTAssertTrue(view.isSoftWrappingEnabled)
                    text.setSelectedRange(NSRange(location: 1, length: 5))
                    if let error { done.resume(throwing: error) } else { done.resume() }
                }
            }
        }
        try await beginLarge()
        for _ in 0..<160 where text.string != source { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(text.string, source)
        XCTAssertEqual(text.selectedRange(), NSRange(location: 1, length: 5))
        try await beginLarge()
        try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, Error>) in
            preview.preparePreviewOfFile(at: smallURL) { error in
                if let error { done.resume(throwing: error) } else { done.resume() }
            }
        }
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertEqual(text.string, small)
        XCTAssertEqual(largeCallbacks, 2)
    }

    func testPrefixBoundariesAndEncodingFallback() throws {
        let prefixCount = PreviewPolicy.firstScreenBytes
        let ascii = String(repeating: "a", count: prefixCount - 1)
        let full = ascii + "😀 end"
        XCTAssertEqual(TextDecoder.decodePrefix(Data(full.utf8.prefix(prefixCount))), ascii)
        XCTAssertNil(TextDecoder.decodePrefix(Data([0x00, 0x01, 0x02])))
        XCTAssertNil(TextDecoder.decodePrefix(Data([0x61, 0xE9, 0x62])))
        let exact = "😀 text"
        for (bom, encoding) in [(Data([0xFF, 0xFE]), String.Encoding.utf16LittleEndian),
                                (Data([0xFE, 0xFF]), String.Encoding.utf16BigEndian)] {
            let bytes = bom + ("a" + exact).data(using: encoding)!
            XCTAssertEqual(TextDecoder.decodePrefix(Data(bytes.prefix(7))), "a")
        }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".json")
        defer { try? FileManager.default.removeItem(at: url) }
        try Data(full.utf8).write(to: url)
        var snapshots: [String] = []
        let document = try PreviewFileLoader.load(url: url) { snapshots.append($0.text) }
        XCTAssertEqual(snapshots, [ascii])
        XCTAssertEqual(document.text, full)
        try (Data(("é" + ascii).utf8) + Data([0xE9])).write(to: url)
        snapshots.removeAll()
        let fallback = try PreviewFileLoader.load(url: url) { snapshots.append($0.text) }
        XCTAssertEqual(fallback.encoding, .windows1252)
        XCTAssertFalse(fallback.text.hasPrefix(try XCTUnwrap(snapshots.first)))
    }

    func testIndexedLayoutEligibilityAndInverseLineOffsets() throws {
        let source = "a\r\n😀\nb\r"
        let index = try LogicalLineIndex(text: source)
        XCTAssertEqual((1...5).map(index.offset(ofLine:)), [0, 3, 6, 8, 8])
        let manyLines = String(repeating: "name = \"example short ascii row\"\r\n", count: 19_000)
        XCTAssertEqual(try LogicalLineIndex.forIndexedPreview(text: manyLines)?.count, 19_001)
        XCTAssertNil(try LogicalLineIndex.forIndexedPreview(text: "é\n" + manyLines))
        XCTAssertNil(try LogicalLineIndex.forIndexedPreview(text: String(repeating: "a", count: 600_000)))
        XCTAssertNil(try LogicalLineIndex.forIndexedPreview(text: "short\n"))
    }

    func testDecoderHandlesUnicodeAndBOMs() throws {
        let source = "Русский äöü 😀"
        XCTAssertEqual(try TextDecoder.decode(Data(source.utf8)).text, source)
        XCTAssertEqual(try TextDecoder.decode(Data([0xEF, 0xBB, 0xBF]) + Data(source.utf8)).text, source)
        let little = Data([0xFF, 0xFE]) + source.data(using: .utf16LittleEndian)!
        let big = Data([0xFE, 0xFF]) + source.data(using: .utf16BigEndian)!
        XCTAssertEqual(try TextDecoder.decode(little).text, source)
        XCTAssertEqual(try TextDecoder.decode(big).text, source)
    }

    func testDecoderRejectsBinaryButNotUTF16() throws {
        XCTAssertThrowsError(try TextDecoder.decode(Data([0, 1, 2, 3, 0])))
        let utf16 = Data([0xFF, 0xFE]) + "hello".data(using: .utf16LittleEndian)!
        XCTAssertEqual(try TextDecoder.decode(utf16).text, "hello")
    }

    func testPreviewLoaderRejectsSymbolicLinks() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let target = directory.appendingPathComponent("source.json")
        let link = directory.appendingPathComponent("link.json")
        try Data("{}".utf8).write(to: target)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)
        XCTAssertThrowsError(try PreviewFileLoader.load(url: link))
    }

    func testPreviewLoaderRejectsNonFileURLsAndDirectories() throws {
        XCTAssertThrowsError(try PreviewFileLoader.load(url: URL(string: "https://example.test/source.json")!))

        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        XCTAssertThrowsError(try PreviewFileLoader.load(url: directory))
    }

    func testPreviewLoaderCapsLargeFiles() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".json")
        defer { try? FileManager.default.removeItem(at: url) }
        let size = PreviewPolicy.maximumPreviewBytes + 4_096
        try Data(repeating: 0x20, count: size).write(to: url)
        let document = try PreviewFileLoader.load(url: url)
        XCTAssertTrue(document.isTruncated)
        XCTAssertEqual(document.text.utf8.count, PreviewPolicy.maximumPreviewBytes)
        XCTAssertEqual(document.fileSize, UInt64(size))
    }
}
