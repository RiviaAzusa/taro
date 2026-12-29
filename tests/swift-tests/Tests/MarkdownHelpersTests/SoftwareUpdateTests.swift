import AppKit
import XCTest
@testable import MarkdownHelpers

@MainActor
final class SoftwareUpdateTests: XCTestCase {
    private final class ActiveWindow: NSWindow {
        override var isKeyWindow: Bool { true }
    }

    func testReadyBadgeAndToastAcrossWindows() throws {
        _ = NSApplication.shared
        let coordinator = SoftwareUpdateCoordinator()
        let window = ActiveWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 600),
                                  styleMask: .borderless, backing: .buffered, defer: false)
        let host = try XCTUnwrap(window.contentView)
        let badge = SoftwareUpdateBadge(coordinator: coordinator)
        badge.attach(to: host)
        let other = SoftwareUpdateBadge(coordinator: coordinator)
        XCTAssertTrue(badge.isHidden)
        XCTAssertFalse(coordinator.isReady)
        var installs = 0
        coordinator.ready(version: "1.9.0", releaseNotesURL: nil) {}
        XCTAssertFalse(other.isHidden)
        host.layoutSubtreeIfNeeded()
        let title = try XCTUnwrap(toastLabel(in: badge))
        XCTAssertGreaterThanOrEqual(title.frame.width, title.intrinsicContentSize.width - 1)
        badge.dismissToast()
        badge.offerToast()
        XCTAssertNil(badge.toast)
        XCTAssertFalse(badge.isHidden)
        for width in [800, 500] {
            host.setFrameSize(NSSize(width: width, height: 600))
            host.layoutSubtreeIfNeeded()
            XCTAssertEqual(badge.frame, NSRect(x: 12, y: 12, width: 28, height: 28))
        }
        coordinator.reset()
        XCTAssertTrue(badge.isHidden)
        XCTAssertTrue(other.isHidden)
        coordinator.ready(version: "1.9.0", releaseNotesURL: nil) {}
        XCTAssertNil(badge.toast)
        coordinator.ready(version: "1.9.1", releaseNotesURL: nil) { installs += 1 }
        let toast = try XCTUnwrap(badge.toast)
        let restart = try XCTUnwrap(restartButton(in: toast))
        restart.performClick(nil)
        XCTAssertEqual(installs, 1)
        XCTAssertNil(badge.toast)
        XCTAssertFalse(badge.isHidden)
    }

    func testToastTracksSidebarWidth() throws {
        _ = NSApplication.shared
        let window = ActiveWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 600),
                                  styleMask: .borderless, backing: .buffered, defer: false)
        let host = try XCTUnwrap(window.contentView)
        let split = NSSplitView(frame: host.bounds)
        split.isVertical = true
        host.addSubview(split)
        split.addArrangedSubview(NSView())
        split.addArrangedSubview(NSView())
        let coordinator = SoftwareUpdateCoordinator()
        let badge = SoftwareUpdateBadge(coordinator: coordinator)
        badge.attach(to: host, split: split)
        coordinator.ready(version: "1.9.0", releaseNotesURL: nil) {}
        for width: CGFloat in [230, 400, 250] {
            split.setPosition(width, ofDividerAt: 0)
            host.layoutSubtreeIfNeeded()
            XCTAssertEqual(badge.frame.maxX, width - 12, accuracy: 1)
            let toast = try XCTUnwrap(badge.toast)
            let label = try XCTUnwrap(toastLabel(in: toast))
            XCTAssertGreaterThanOrEqual(label.frame.width, label.intrinsicContentSize.width - 1)
            XCTAssertEqual(toast.frame.maxX, badge.bounds.maxX, accuracy: 1)
            XCTAssertFalse(try XCTUnwrap(restartButton(in: toast)).isHiddenOrHasHiddenAncestor)
        }
        badge.dismissToast()
        host.layoutSubtreeIfNeeded()
        XCTAssertEqual(badge.frame.width, 28)
    }

    private func toastLabel(in view: NSView) -> NSTextField? {
        if let label = view as? NSTextField { return label }
        return view.subviews.lazy.compactMap { self.toastLabel(in: $0) }.first
    }

    private func restartButton(in view: NSView) -> NSButton? {
        if let button = view as? NSButton, !button.title.isEmpty { return button }
        for child in view.subviews {
            if let button = restartButton(in: child) { return button }
        }
        return nil
    }

    func testPopoverLayoutWithAndWithoutNotes() throws {
        _ = NSApplication.shared
        let badge = SoftwareUpdateBadge(coordinator: SoftwareUpdateCoordinator())
        for url in [nil, URL(string: "https://github.com/RiviaAzusa/taro/releases")] {
            let update = SoftwareUpdateCoordinator.Update(version: "1.9.0", releaseNotesURL: url, installNow: {})
            let card = badge.popoverContent(for: update)
            let window = NSWindow(contentRect: NSRect(origin: .zero, size: card.fittingSize),
                                  styleMask: .borderless, backing: .buffered, defer: false)
            window.contentView = card
            card.layoutSubtreeIfNeeded()
            XCTAssertGreaterThanOrEqual(card.bounds.width, 232)
            XCTAssertEqual(card.arrangedSubviews.count, url == nil ? 2 : 3)
            XCTAssertEqual(card.alignment, .leading)
            let buttons = try XCTUnwrap(card.arrangedSubviews.last as? NSStackView)
            let restart = try XCTUnwrap(buttons.arrangedSubviews.last as? NSButton)
            XCTAssertEqual(buttons.frame.maxX, card.bounds.width - 16, accuracy: 1)
            XCTAssertEqual(restart.frame.maxX, buttons.bounds.maxX, accuracy: 4)
            XCTAssertEqual(restart.keyEquivalent, "\r")
        }
    }

    func testSparklePreferenceDefaults() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../../..")
        let info = try NSDictionary(contentsOf: root.appendingPathComponent("Info.plist"), error: ())
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        for key in ["SUEnableAutomaticChecks", "SUAutomaticallyUpdate"] {
            let fallback = try XCTUnwrap(info[key] as? Bool)
            XCTAssertTrue(fallback)
            defaults.set(false, forKey: key)
            XCTAssertFalse(defaults.object(forKey: key) as? Bool ?? fallback)
        }
    }
}
