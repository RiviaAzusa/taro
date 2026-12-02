import AppKit
import XCTest
@testable import MarkdownHelpers

/// The chrome stack sizes the page top, so the row that hosts the formatting
/// bar must hold its height whether or not the bar is mounted. Otherwise every
/// switch into read or source mode pulls the document up by the bar's height.
@MainActor
final class FormattingBarSlotTests: XCTestCase {
    /// Mirrors EditorViewController's top chrome: a vertical stack above the
    /// web view, with the formatting row as one arranged subview.
    private struct Chrome {
        let container: NSView
        let webView: NSView
        let slot: FormattingBarSlot
    }

    private func makeChrome() -> Chrome {
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
        let chrome = NSStackView()
        chrome.orientation = .vertical
        chrome.alignment = .width
        chrome.spacing = 0
        chrome.translatesAutoresizingMaskIntoConstraints = false

        let slot = FormattingBarSlot()
        let webView = NSView()
        webView.translatesAutoresizingMaskIntoConstraints = false

        container.addSubview(chrome)
        container.addSubview(webView)
        chrome.addArrangedSubview(slot)
        NSLayoutConstraint.activate([
            chrome.topAnchor.constraint(equalTo: container.topAnchor),
            chrome.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            chrome.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            webView.topAnchor.constraint(equalTo: chrome.bottomAnchor),
            webView.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            webView.bottomAnchor.constraint(equalTo: container.bottomAnchor),
        ])
        container.layoutSubtreeIfNeeded()
        return Chrome(container: container, webView: webView, slot: slot)
    }

    /// Distance from the window's top edge to the page's top edge.
    private func pageTop(_ chrome: Chrome) -> CGFloat {
        chrome.container.bounds.maxY - chrome.webView.convert(chrome.webView.bounds, to: chrome.container).maxY
    }

    func testEmptySlotStillReservesTheBarRow() {
        let chrome = makeChrome()
        XCTAssertTrue(chrome.slot.subviews.isEmpty)
        XCTAssertEqual(chrome.slot.frame.height, FormattingBarMetrics.slotHeight, accuracy: 0.5)
        XCTAssertEqual(pageTop(chrome), FormattingBarMetrics.slotHeight, accuracy: 0.5)
    }

    func testPageTopIsIdenticalWithAndWithoutTheBar() {
        let chrome = makeChrome()
        let readModeTop = pageTop(chrome)

        let bar = NSView()
        chrome.slot.host(bar)
        chrome.container.layoutSubtreeIfNeeded()
        XCTAssertIdentical(chrome.slot.bar, bar)
        XCTAssertEqual(bar.frame.height, FormattingBarMetrics.slotHeight, accuracy: 0.5)
        XCTAssertEqual(pageTop(chrome), readModeTop, accuracy: 0.5)

        chrome.slot.host(nil)
        chrome.container.layoutSubtreeIfNeeded()
        XCTAssertNil(chrome.slot.bar)
        XCTAssertEqual(pageTop(chrome), readModeTop, accuracy: 0.5)
    }

    func testEmptySlotLeavesClicksToTheDocument() {
        let chrome = makeChrome()
        let center = NSPoint(x: chrome.slot.frame.midX, y: chrome.slot.frame.midY)
        XCTAssertNil(chrome.slot.hitTest(center))

        let bar = NSView()
        chrome.slot.host(bar)
        chrome.container.layoutSubtreeIfNeeded()
        XCTAssertIdentical(chrome.slot.hitTest(center), bar)
    }

    func testReservedHeightMatchesTheFloatingGlassRow() {
        // One 28pt control row plus the 8pt inset the glass groups keep above
        // themselves: the exact height a mounted bar occupies.
        XCTAssertEqual(FormattingBarMetrics.controlHeight, 28)
        XCTAssertEqual(FormattingBarMetrics.floatingTopInset, 8)
        XCTAssertEqual(FormattingBarMetrics.slotHeight, 36)
    }
}
