import Foundation
import XCTest
@testable import MarkdownHelpers

/// The settings store is the one place a preference can change. These tests
/// pin the two halves of that contract: every commit writes the same defaults
/// key (and default value) the app used before, and every commit publishes
/// exactly once — a theme change does not repaint five times.
final class SettingsModelTests: XCTestCase {

    // MARK: - Harness

    @MainActor
    private final class Harness {
        let suite: String
        let defaults: UserDefaults
        let model: SettingsModel
        let observer = ChangeObserver()

        init() {
            suite = "dev.azusa.taro.settings.\(UUID().uuidString)"
            defaults = UserDefaults(suiteName: suite) ?? .standard
            defaults.removePersistentDomain(forName: suite)
            model = SettingsModel(defaults: defaults, languageDomain: suite)
            model.observer = observer
        }

        /// A second store over the same defaults: the Settings window being
        /// closed and reopened.
        func reopenedModel() -> SettingsModel {
            SettingsModel(defaults: defaults, languageDomain: suite)
        }

        func cleanup() {
            defaults.removePersistentDomain(forName: suite)
        }
    }

    @MainActor
    private final class ChangeObserver: SettingsModelObserver {
        private(set) var changes: [SettingsChange] = []

        func settingsDidCommit(_ change: SettingsChange, from model: SettingsModel) {
            changes.append(change)
        }

        func reset() {
            changes.removeAll()
        }
    }

    @MainActor
    private func makeHarness() -> Harness {
        Harness()
    }

    @MainActor
    func testTaroGalleryTogglePersistsAndRestoresOriginalOnlyWhenNeeded() throws {
        let harness = makeHarness()
        defer { harness.cleanup() }
        let model = harness.model
        XCTAssertEqual(model.visiblePresets.map(\.design),
                       [.original, .paper, .editorial, .graphite, .frost, .smoke])
        let paper = try XCTUnwrap(model.visiblePresets.first { $0.design == .paper })
        model.applyThemePreset(paper)
        model.toggleTaroTheme()
        XCTAssertEqual(model.appliedPreset, paper)
        let reopened = harness.reopenedModel()
        XCTAssertEqual(reopened.visiblePresets.count, 7)
        let taro = try XCTUnwrap(reopened.visiblePresets.last)
        XCTAssertEqual(taro.design, .taro)
        reopened.toggleTaroTheme()
        XCTAssertEqual(reopened.appliedPreset, paper)
        reopened.toggleTaroTheme()
        reopened.applyThemePreset(taro)
        reopened.documentFont = .georgia
        reopened.toggleTaroTheme()
        XCTAssertTrue(model.refreshFromExternalChanges())
        XCTAssertEqual(model.visiblePresets.count, 6)
        XCTAssertEqual(model.appliedPreset, .defaultPreset)
        model.toggleTaroTheme()
        model.applyThemePreset(taro)
        XCTAssertEqual(model.documentFont, .georgia)
    }

    @MainActor
    func testQuickLookUsesSavedReadingPreferences() {
        let harness = makeHarness()
        defer { harness.cleanup() }
        let model = harness.model
        model.setAppearance(.dark)
        model.contentWidth = .fullWidth
        model.wrapsCodeBlocksByDefault = true
        TextSizeSetting.storeZoom(1.25, in: harness.defaults)
        model.adoptDocumentZoom()
        let snapshot = model.previewSettings
        XCTAssertEqual(snapshot.appearance, "dark")
        XCTAssertEqual(snapshot.zoom, 1.25)
        XCTAssertTrue(snapshot.wrapCode)
        XCTAssertEqual(snapshot.theme, model.themeColors.editorOverrideCSS)
        XCTAssertEqual(snapshot.layout, model.readerLayout.editorCSS(
            font: model.documentFont, alignment: model.textAlignment, fullWidth: true
        ))
    }

    private func preset(_ name: String) -> ThemePreset {
        guard let preset = ThemePreset.builtIn.first(where: { $0.name == name }) else {
            fatalError("missing built-in theme \(name)")
        }
        return preset
    }

    // MARK: - Fresh state

    @MainActor
    func testFreshModelMatchesTheExistingDefaultsAndCommitsNothing() {
        let harness = makeHarness()
        defer { harness.cleanup() }
        let model = harness.model

        XCTAssertEqual(model.appLanguage, AppLanguageSetting.systemDefault)
        XCTAssertEqual(model.appearance, .automatic)
        XCTAssertEqual(model.documentFont, .system)
        XCTAssertEqual(model.textAlignment, .automatic)
        XCTAssertEqual(model.readerLayout, ReaderLayoutSetting())
        XCTAssertEqual(model.contentWidth, .normal)
        XCTAssertTrue(model.showSourceLineNumbers)
        XCTAssertEqual(model.autoSaveIntervalMinutes, AutoSaveSetting.defaultMinutes)
        XCTAssertEqual(model.textSize, .medium)
        XCTAssertFalse(model.isAlwaysOnTop)
        XCTAssertFalse(model.opensDocumentsInTabs)
        XCTAssertEqual(model.fileLinkHover, .direct)
        XCTAssertFalse(model.themeColors.isCustomized)
        XCTAssertEqual(model.appliedPreset, .defaultPreset)
        XCTAssertTrue(harness.observer.changes.isEmpty)
    }

    @MainActor
    func testOpeningModeUsesTheNearestExplicitFavoriteRule() {
        let harness = makeHarness()
        defer { harness.cleanup() }
        let model = harness.model
        let outer = URL(fileURLWithPath: "/workspace")
        let inner = outer.appending(path: "notes")
        let file = inner.appending(path: "note.md")

        XCTAssertEqual(model.openingMode(for: file), .readonly)
        model.defaultOpeningMode = .source
        XCTAssertEqual(model.openingMode(for: file), .source)
        model.setFavoriteOpeningMode(.wysiwyg, for: outer)
        let parent = OpeningModeResolver.inheritedMode(for: inner, overrides: model.state.favoriteFolderOpeningModes)
        XCTAssertEqual(parent?.folder.path, outer.path)
        XCTAssertEqual(parent?.mode, .wysiwyg)
        let other = URL(fileURLWithPath: "/other/notes")
        XCTAssertEqual(OpeningModeResolver.displayPath(for: inner, among: [other, inner]), "workspace/notes")
        XCTAssertEqual(model.openingMode(for: file), .wysiwyg)
        model.setFavoriteOpeningMode(.readonly, for: inner)
        XCTAssertEqual(harness.reopenedModel().openingMode(for: file), .readonly)
        XCTAssertEqual(model.openingMode(for: URL(fileURLWithPath: "/workspace-other/note.md")), .source)
        XCTAssertEqual(model.openingMode(for: nil), .wysiwyg)
        model.defaultOpeningMode = .readonly
        XCTAssertNil(harness.defaults.object(forKey: OpeningModeSetting.defaultsKey))
    }

    @MainActor
    func testRemovingFavoriteCleansItsOpeningMode() throws {
        let harness = makeHarness()
        defer { harness.cleanup() }
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appending(path: "notes")
        let alias = root.appending(path: "alias")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: folder)
        harness.defaults.set([alias.path, "/elsewhere", folder.path], forKey: "ProjectNavigator.PinnedFolders")
        harness.model.setFavoriteOpeningMode(.source, for: folder)
        let file = folder.appending(path: "file.md")
        XCTAssertEqual(harness.model.openingMode(for: file), .source)

        FavoriteFolders.toggle(alias, defaults: harness.defaults)
        harness.model.refreshFavoriteOpeningModes()
        XCTAssertEqual(harness.defaults.stringArray(forKey: "ProjectNavigator.PinnedFolders"), ["/elsewhere"])
        XCTAssertNil(harness.defaults.object(forKey: OpeningModeSetting.favoriteModesKey))
        XCTAssertNil(harness.model.favoriteOpeningMode(for: folder))
        XCTAssertEqual(harness.model.openingMode(for: file), .readonly)
    }

    @MainActor
    func testSidebarVisibilityUsesItsOwnPreference() {
        let harness = makeHarness()
        defer { harness.cleanup() }
        XCTAssertTrue(SidebarVisibility.read(from: harness.defaults))
        SidebarVisibility.write(false, to: harness.defaults)
        XCTAssertFalse(SidebarVisibility.read(from: harness.defaults))
        SidebarVisibility.write(true, to: harness.defaults)
        XCTAssertNil(harness.defaults.object(forKey: SidebarVisibility.key))
        XCTAssertTrue(harness.observer.changes.isEmpty)
    }

    @MainActor
    func testSlashCommandsPersistFormatsAndSnippetsForReopenAndBridge() throws {
        let harness = makeHarness()
        defer { harness.cleanup() }
        let model = harness.model
        XCTAssertEqual(model.slashDateFormat, "yyyy-MM-dd")
        XCTAssertEqual(model.slashTimeFormat, "HH:mm")
        XCTAssertTrue(model.slashSnippets.isEmpty)

        model.setSlashDateFormat("yyyy/MM/dd")
        model.setSlashTimeFormat("HH:mm:ss")
        model.addSlashSnippet()
        let snippet = try XCTUnwrap(model.slashSnippets.first)
        model.updateSlashSnippet(snippet.id, name: "sig", text: "— Azusa")

        XCTAssertEqual(harness.observer.changes.count, 4)
        XCTAssertEqual(harness.observer.changes.last, .slashCommands)
        let reopened = harness.reopenedModel()
        XCTAssertEqual(reopened.slashDateFormat, "yyyy/MM/dd")
        XCTAssertEqual(reopened.slashTimeFormat, "HH:mm:ss")
        XCTAssertEqual(reopened.slashSnippets.map { [$0.name, $0.text] }, [["sig", "— Azusa"]])
        let bridge = model.slashCommands.bridgeValue
        XCTAssertEqual(bridge["dateFormat"] as? String, "yyyy/MM/dd")
        XCTAssertEqual(bridge["timeFormat"] as? String, "HH:mm:ss")
        let snippets = try XCTUnwrap(bridge["snippets"] as? [[String: String]])
        XCTAssertEqual(snippets, [["name": "sig", "text": "— Azusa"]])

        model.removeSlashSnippet(snippet.id)
        XCTAssertTrue(model.slashSnippets.isEmpty)
        XCTAssertTrue(harness.observer.changes.last == .slashCommands)
    }

    @MainActor
    func testCodeWrapDefaultUsesSparsePreferenceAndBroadcasts() {
        let harness = makeHarness()
        defer { harness.cleanup() }
        let model = harness.model
        XCTAssertFalse(model.wrapsCodeBlocksByDefault)
        model.wrapsCodeBlocksByDefault = true
        XCTAssertTrue(harness.reopenedModel().wrapsCodeBlocksByDefault)
        XCTAssertEqual(harness.observer.changes, [.codeWrap])
        model.wrapsCodeBlocksByDefault = false
        XCTAssertNil(harness.defaults.object(forKey: CodeWrapSetting.defaultsKey))
        harness.defaults.set(true, forKey: CodeWrapSetting.defaultsKey)
        XCTAssertTrue(model.refreshFromExternalChanges())
        XCTAssertEqual(harness.observer.changes.last, .externalReload(ExternalSettingsChange(codeWrap: true)))
    }

    // MARK: - Scalar commits

    @MainActor
    func testAppearanceCommitWritesTheExistingKeyAndPublishesOnce() {
        let harness = makeHarness()
        defer { harness.cleanup() }

        harness.model.setAppearance(.dark)

        XCTAssertEqual(harness.defaults.string(forKey: AppearanceMode.defaultsKey), "dark")
        XCTAssertEqual(AppearanceMode.read(from: harness.defaults), .dark)
        XCTAssertEqual(harness.model.appearance, .dark)
        XCTAssertEqual(harness.observer.changes, [.appearance])
    }

    @MainActor
    func testContentWidthPersistsAndClearsItsKeyAtTheDefault() {
        let harness = makeHarness()
        defer { harness.cleanup() }

        harness.model.setContentWidth(.fullWidth)
        XCTAssertEqual(harness.defaults.string(forKey: ContentWidthSetting.defaultsKey), "fullWidth")
        XCTAssertEqual(harness.observer.changes, [.contentWidth])

        harness.model.setContentWidth(.normal)
        XCTAssertNil(harness.defaults.object(forKey: ContentWidthSetting.defaultsKey))
    }

    // The source-line-number preference keeps its historical shape: on is the
    // default and leaves no stored value, only the off switch is written.
    @MainActor
    func testLineNumbersKeepTheirDefaultAndStoreOnlyTheOffSwitch() {
        let harness = makeHarness()
        defer { harness.cleanup() }

        XCTAssertEqual(SourceLineNumberSetting.defaultsKey, "MarkdownPreview.showSourceLineNumbers")
        XCTAssertTrue(harness.model.showSourceLineNumbers)

        harness.model.setShowSourceLineNumbers(false)
        XCTAssertEqual(harness.defaults.object(forKey: SourceLineNumberSetting.defaultsKey) as? Bool, false)
        XCTAssertFalse(harness.model.showSourceLineNumbers)

        harness.model.setShowSourceLineNumbers(true)
        XCTAssertNil(harness.defaults.object(forKey: SourceLineNumberSetting.defaultsKey))
        XCTAssertEqual(harness.observer.changes, [.sourceLineNumbers, .sourceLineNumbers])
    }

    @MainActor
    func testFontAlignmentAndReaderLayoutUseTheirExistingWriters() {
        let harness = makeHarness()
        defer { harness.cleanup() }

        harness.model.setDocumentFont(.charter)
        XCTAssertEqual(harness.defaults.string(forKey: DocumentFontSetting.defaultsKey), "charter")
        XCTAssertEqual(DocumentFontSetting.read(from: harness.defaults), .charter)

        harness.model.setTextAlignment(.justified)
        XCTAssertEqual(TextAlignmentSetting.read(from: harness.defaults), .justified)

        var layout = ReaderLayoutSetting()
        layout.isCustomized = true
        layout.lineSpacing = 1.8
        layout.marginsPercent = 25
        harness.model.setReaderLayout(layout)
        XCTAssertEqual(ReaderLayoutSetting.read(from: harness.defaults), layout)

        harness.model.setDocumentFont(.system)
        XCTAssertNil(harness.defaults.object(forKey: DocumentFontSetting.defaultsKey))
    }

    @MainActor
    func testAutoSaveClampsBeforePersisting() {
        let harness = makeHarness()
        defer { harness.cleanup() }

        harness.model.setAutoSaveInterval(minutes: 999)
        XCTAssertEqual(harness.model.autoSaveIntervalMinutes, AutoSaveSetting.maximumMinutes)
        XCTAssertEqual(AutoSaveSetting.currentMinutes(from: harness.defaults), AutoSaveSetting.maximumMinutes)

        harness.model.setAutoSaveInterval(minutes: AutoSaveSetting.instant)
        XCTAssertEqual(harness.defaults.integer(forKey: AutoSaveSetting.defaultsKey), AutoSaveSetting.instant)
    }

    @MainActor
    func testTextSizeStoresTheZoomOfItsStop() {
        let harness = makeHarness()
        defer { harness.cleanup() }

        harness.model.setTextSize(.large)
        XCTAssertEqual(harness.defaults.double(forKey: TextSizeSetting.defaultsKey), 1.25, accuracy: 0.001)
        XCTAssertEqual(TextSizeSetting.read(from: harness.defaults), .large)

        // A nil selection only means the picker has nothing highlighted; it
        // must not erase the zoom the document windows are using.
        harness.model.setTextSize(nil)
        XCTAssertEqual(TextSizeSetting.read(from: harness.defaults), .large)

        harness.model.setTextSize(.medium)
        XCTAssertNil(harness.defaults.object(forKey: TextSizeSetting.defaultsKey))
    }

    @MainActor
    func testBooleansClearTheirKeysWhenOffAndLinksKeepAnExplicitFalse() {
        let harness = makeHarness()
        defer { harness.cleanup() }

        harness.model.setAlwaysOnTop(true)
        XCTAssertEqual(AlwaysOnTopPolicy.read(from: harness.defaults), true)
        harness.model.setAlwaysOnTop(false)
        XCTAssertNil(harness.defaults.object(forKey: AlwaysOnTopPolicy.defaultsKey))

        harness.model.setOpensDocumentsInTabs(true)
        XCTAssertEqual(TabOpeningPolicy.read(from: harness.defaults), true)
        harness.model.setOpensDocumentsInTabs(false)
        XCTAssertNil(harness.defaults.object(forKey: TabOpeningPolicy.defaultsKey))

        harness.model.fileLinkHover = .off
        XCTAssertEqual(FileLinkHover.read(from: harness.defaults), .off)
    }

    @MainActor
    func testThemeColorsPersistPerSchemeAndSlot() {
        let harness = makeHarness()
        defer { harness.cleanup() }

        var colors = ThemeColorsSetting()
        colors.setHex("#123456", .linkColor, .light)
        harness.model.setThemeColors(colors)

        XCTAssertEqual(harness.defaults.string(forKey: ThemeColorsSetting.defaultsKey(.light, .linkColor)),
                       "#123456")
        XCTAssertEqual(ThemeColorsSetting.read(from: harness.defaults), colors)
        XCTAssertEqual(harness.observer.changes, [.themeColors])
    }

    @MainActor
    func testEqualValueIsNotACommit() {
        let harness = makeHarness()
        defer { harness.cleanup() }

        harness.model.setContentWidth(.normal)
        harness.model.setShowSourceLineNumbers(true)
        harness.model.setAppearance(.automatic)

        XCTAssertTrue(harness.observer.changes.isEmpty)
    }

    // MARK: - Theme transactions

    @MainActor
    func testThemePresetIsOneCommitAndOneNotification() {
        let harness = makeHarness()
        defer { harness.cleanup() }
        let graphite = preset("Graphite")
        let originalLook = harness.model.readingLook

        harness.model.applyThemePreset(graphite)

        XCTAssertEqual(harness.observer.changes, [.readingLook])
        XCTAssertEqual(harness.model.appliedPreset, graphite)
        XCTAssertEqual(ThemePreset.applied(in: harness.defaults), graphite)
        XCTAssertEqual(harness.model.appearance, .dark)
        XCTAssertEqual(AppearanceMode.read(from: harness.defaults), .dark)
        XCTAssertEqual(ThemeColorsSetting.read(from: harness.defaults), graphite.setting)
        XCTAssertEqual(DocumentFontSetting.read(from: harness.defaults), graphite.font)
        XCTAssertEqual(ReaderLayoutSetting.read(from: harness.defaults),
                       graphite.layout)

        // The outgoing look is retained under the theme it was edited in.
        XCTAssertEqual(ThemePreset.defaultPreset.restoredLook(in: harness.defaults),
                       ThemePreset.SavedLook(colors: originalLook.themeColors,
                                             font: originalLook.documentFont,
                                             layout: originalLook.readerLayout,
                                             appearance: originalLook.appearance))
    }

    @MainActor
    func testCustomizedLookComesBackWhenItsThemeIsReapplied() {
        let harness = makeHarness()
        defer { harness.cleanup() }

        var customized = harness.model.readingLook
        customized.documentFont = .georgia
        customized.readerLayout.boldText = true
        harness.model.applyReadingLook(customized)

        harness.model.applyThemePreset(preset("Paper"))
        XCTAssertEqual(harness.model.documentFont, .charter)

        harness.model.applyThemePreset(.defaultPreset)
        XCTAssertEqual(harness.model.documentFont, .georgia)
        XCTAssertTrue(harness.model.readerLayout.boldText)
    }

    // Clicking the card that is already applied changes nothing, so it must
    // not republish and repaint the whole app.
    @MainActor
    func testReapplyingTheSelectedPresetPublishesNothing() {
        let harness = makeHarness()
        defer { harness.cleanup() }
        harness.model.applyThemePreset(preset("Graphite"))
        let afterFirstApply = harness.model.state
        harness.observer.reset()

        harness.model.applyThemePreset(preset("Graphite"))

        XCTAssertEqual(harness.model.state, afterFirstApply)
        XCTAssertTrue(harness.observer.changes.isEmpty)
    }

    // Re-selecting the applied card after customizing it restores the theme's
    // own look rather than saving the customized one over itself.
    @MainActor
    func testReapplyingTheSelectedPresetRestoresItsOwnLook() {
        let harness = makeHarness()
        defer { harness.cleanup() }
        let graphite = preset("Graphite")
        harness.model.applyThemePreset(graphite)

        var customized = harness.model.readingLook
        customized.documentFont = .georgia
        customized.themeColors = ThemeColorsSetting()
        harness.model.applyReadingLook(customized)
        harness.observer.reset()

        harness.model.applyThemePreset(graphite)

        XCTAssertEqual(harness.observer.changes, [.readingLook])
        XCTAssertEqual(harness.model.documentFont, graphite.font)
        XCTAssertEqual(harness.model.themeColors, graphite.setting)
    }

    @MainActor
    func testFixedAppearanceThemeOutranksTheRequestedAppearance() {
        let harness = makeHarness()
        defer { harness.cleanup() }

        harness.model.applyThemePreset(preset("Graphite"))
        harness.observer.reset()

        harness.model.setAppearance(.light)

        XCTAssertEqual(harness.model.appearance, .dark)
        XCTAssertEqual(AppearanceMode.read(from: harness.defaults), .dark)
        XCTAssertTrue(harness.observer.changes.isEmpty)
    }

    @MainActor
    func testReadingLookCommitWritesEveryDimensionOnce() {
        let harness = makeHarness()
        defer { harness.cleanup() }

        var colors = ThemeColorsSetting()
        colors.setHex("#010203", .textColor, .light)
        var look = harness.model.readingLook
        look.documentFont = .palatino
        look.appearance = .light
        look.themeColors = colors
        look.readerLayout.isCustomized = true
        look.readerLayout.lineSpacing = 1.7
        look.readerLayout.boldText = true

        harness.model.applyReadingLook(look)

        XCTAssertEqual(harness.observer.changes, [.readingLook])
        XCTAssertEqual(harness.model.readingLook, look)
        XCTAssertEqual(DocumentFontSetting.read(from: harness.defaults), .palatino)
        XCTAssertEqual(AppearanceMode.read(from: harness.defaults), .light)
        XCTAssertEqual(ThemeColorsSetting.read(from: harness.defaults), colors)
        XCTAssertEqual(ReaderLayoutSetting.read(from: harness.defaults), look.readerLayout)
    }

    // MARK: - No restore round-trip

    // A menu action used to write defaults and then copy every persisted field
    // back into the model. Now the model is the thing the menu changed: its
    // observable value is already right, and refreshing from disk — what a
    // reopened window does — has nothing left to adopt.
    @MainActor
    func testMenuDrivenChangeIsAlreadyInTheModelWithoutRestoring() {
        let harness = makeHarness()
        defer { harness.cleanup() }

        harness.model.setContentWidth(.fullWidth)
        harness.model.setShowSourceLineNumbers(false)
        harness.model.setAppearance(.light)

        XCTAssertEqual(harness.model.contentWidth, .fullWidth)
        XCTAssertFalse(harness.model.showSourceLineNumbers)
        XCTAssertEqual(harness.model.appearance, .light)

        let commits = harness.observer.changes
        XCTAssertFalse(harness.model.refreshFromExternalChanges())
        XCTAssertEqual(harness.observer.changes, commits)
    }

    // MARK: - Reopening

    @MainActor
    func testReopenedSettingsModelReadsTheLiveState() {
        let harness = makeHarness()
        defer { harness.cleanup() }

        harness.model.setContentWidth(.fullWidth)
        harness.model.setShowSourceLineNumbers(false)
        harness.model.setDocumentFont(.iowan)
        harness.model.setTextAlignment(.center)
        harness.model.setAutoSaveInterval(minutes: 5)
        var colors = ThemeColorsSetting()
        colors.setHex("#AABBCC", .windowBackground, .dark)
        harness.model.setThemeColors(colors)
        harness.model.applyThemePreset(preset("Paper"))

        let reopened = harness.reopenedModel()
        XCTAssertEqual(reopened.state, harness.model.state)
        XCTAssertEqual(reopened.contentWidth, .fullWidth)
        XCTAssertFalse(reopened.showSourceLineNumbers)
        XCTAssertEqual(reopened.documentFont, preset("Paper").font)
        XCTAssertEqual(reopened.textAlignment, .center)
        XCTAssertEqual(reopened.autoSaveIntervalMinutes, 5)
        XCTAssertEqual(reopened.appliedPreset, preset("Paper"))
        XCTAssertEqual(reopened.themeColors, ThemeColorsSetting.read(from: harness.defaults))
    }

    // MARK: - Another writer

    @MainActor
    func testExternalReadingLookChangeIsAdoptedInOneNotification() {
        let harness = makeHarness()
        defer { harness.cleanup() }
        let graphite = preset("Graphite")

        AppearanceMode.write(.dark, to: harness.defaults)
        ThemeColorsSetting.write(graphite.setting, to: harness.defaults)

        XCTAssertTrue(harness.model.refreshFromExternalChanges())
        XCTAssertEqual(harness.model.appearance, .dark)
        XCTAssertEqual(harness.model.themeColors, graphite.setting)
        XCTAssertEqual(harness.observer.changes,
                       [.externalReload(ExternalSettingsChange(readingLook: true))])

        // Nothing new on disk: a second refresh stays silent.
        XCTAssertFalse(harness.model.refreshFromExternalChanges())
        XCTAssertEqual(harness.observer.changes.count, 1)
    }

    // Each of these has live window state behind it, so adoption must say
    // which surfaces the app delegate has to replay.
    @MainActor
    func testExternalWindowPreferencesAreReportedPerSurface() {
        let harness = makeHarness()
        defer { harness.cleanup() }

        ContentWidthSetting.write(.fullWidth, to: harness.defaults)
        AlwaysOnTopPolicy.write(true, to: harness.defaults)
        AutoSaveSetting.store(minutes: 5, in: harness.defaults)
        TextSizeSetting.store(.large, in: harness.defaults)

        XCTAssertTrue(harness.model.refreshFromExternalChanges())
        XCTAssertEqual(harness.model.contentWidth, .fullWidth)
        XCTAssertTrue(harness.model.isAlwaysOnTop)
        XCTAssertEqual(harness.model.autoSaveIntervalMinutes, 5)
        XCTAssertEqual(harness.model.textSize, .large)
        XCTAssertEqual(harness.observer.changes,
                       [.externalReload(ExternalSettingsChange(contentWidth: true,
                                                               autoSaveInterval: true,
                                                               textSize: true,
                                                               alwaysOnTop: true))])
        XCTAssertEqual(harness.observer.changes.count, 1)
    }

    @MainActor
    func testLanguageOnlyExternalChangeLeavesTheReadingLookAlone() throws {
        let harness = makeHarness()
        defer { harness.cleanup() }
        let language = try XCTUnwrap(AppLanguageSetting.availableLanguages().first)

        AppLanguageSetting.save(language, defaults: harness.defaults)

        XCTAssertTrue(harness.model.refreshFromExternalChanges())
        XCTAssertEqual(harness.model.appLanguage, language)
        XCTAssertEqual(harness.observer.changes,
                       [.externalReload(ExternalSettingsChange(appLanguage: true))])
    }

    // The zoom a document window persists is mirrored into the store for the
    // Reading pane, but must not be pushed back to the other windows.
    @MainActor
    func testDocumentZoomIsMirroredWithoutPushingToWindows() {
        let harness = makeHarness()
        defer { harness.cleanup() }

        TextSizeSetting.storeZoom(1.25, in: harness.defaults)
        harness.model.adoptDocumentZoom()

        XCTAssertEqual(harness.model.state.newWindowZoom, 1.25)
        for zoom in [CGFloat(1.5), 1.75] {
            TextSizeSetting.storeZoom(zoom, in: harness.defaults)
            harness.model.adoptDocumentZoom()
            XCTAssertNil(harness.model.textSize)
            XCTAssertEqual(harness.model.state.newWindowZoom, zoom)
        }
        TextSizeSetting.storeZoom(1.25, in: harness.defaults)
        harness.model.adoptDocumentZoom()
        XCTAssertEqual(harness.model.textSize, .large)
        XCTAssertTrue(harness.observer.changes.isEmpty)
        XCTAssertFalse(harness.model.refreshFromExternalChanges())
    }

    @MainActor
    func testLanguageCommitPersistsTheOverrideAndOffersARelaunch() throws {
        let harness = makeHarness()
        defer { harness.cleanup() }
        let language = try XCTUnwrap(AppLanguageSetting.availableLanguages().first)

        harness.model.setAppLanguage(language)
        XCTAssertEqual(harness.model.appLanguage, language)
        XCTAssertEqual(harness.defaults.persistentDomain(forName: harness.suite)?[AppLanguageSetting.defaultsKey]
                        as? [String],
                       [language])
        XCTAssertEqual(harness.observer.changes, [.appLanguage])

        harness.model.setAppLanguage(AppLanguageSetting.systemDefault)
        XCTAssertNil(harness.defaults.persistentDomain(forName: harness.suite)?[AppLanguageSetting.defaultsKey])
    }
}
