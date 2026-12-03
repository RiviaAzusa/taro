//
//  SettingsModel.swift
//  md-preview
//
//  The Settings model. Every value here is one the app already persists — this
//  only gives the existing preferences a home outside the menus and panels.
//
//  State goes through `SettingsModel` rather than `@AppStorage` because these
//  preferences have side effects, including updating the appearance and
//  reloading open previews.

import SwiftUI

// MARK: - Model

@Observable
@MainActor
final class SettingsModel {
    static let shared = SettingsModel()

    var appLanguage: String {
        didSet {
            guard !isRestoringExternalValues, appLanguage != oldValue else { return }
            AppLanguageSetting.save(appLanguage)
            // Saved either way; the restart offer is only for a selection that
            // loads a different language than this process is showing.
            guard AppLanguageSetting.relaunchChangesLanguage(selection: appLanguage,
                                                             loadedLanguage: loadedLanguage) else { return }
            appDelegate?.offerRelaunchForLanguageChange()
        }
    }

    /// The language this process launched in. The picker compares against
    /// it, not the saved selection: choosing Later keeps the saved value
    /// ahead of the running UI until the next launch.
    private let loadedLanguage = AppLanguageSetting.loadedLanguage()

    var appearance: AppearanceMode {
        didSet {
            guard !isRestoringExternalValues, appearance != oldValue else { return }
            appDelegate?.applyAppearanceSetting(appearance)
        }
    }

    var isAppearanceLocked: Bool {
        appliedPreset.requiredAppearance != nil
    }

    var documentFont: DocumentFontSetting {
        didSet {
            guard !isRestoringExternalValues, documentFont != oldValue else { return }
            appDelegate?.applyDocumentFontSetting(documentFont)
        }
    }

    var textAlignment: TextAlignmentSetting {
        didSet {
            guard !isRestoringExternalValues, textAlignment != oldValue else { return }
            appDelegate?.applyTextAlignmentSetting(textAlignment)
        }
    }

    var readerLayout: ReaderLayoutSetting {
        didSet {
            guard !isRestoringExternalValues, readerLayout != oldValue else { return }
            appDelegate?.applyReaderLayoutSetting(readerLayout)
        }
    }

    var contentWidth: ContentWidthSetting {
        didSet {
            guard !isRestoringExternalValues, contentWidth != oldValue else { return }
            appDelegate?.applyContentWidthSetting(contentWidth)
        }
    }

    var showSourceLineNumbers: Bool {
        didSet {
            guard !isRestoringExternalValues, showSourceLineNumbers != oldValue else { return }
            appDelegate?.applySourceLineNumberSetting(showSourceLineNumbers)
        }
    }

    var autoSaveIntervalMinutes: Int {
        didSet {
            let normalized = AutoSaveSetting.clampedMinutes(autoSaveIntervalMinutes)
            guard normalized == autoSaveIntervalMinutes else {
                autoSaveIntervalMinutes = normalized
                return
            }
            guard !isRestoringExternalValues,
                  autoSaveIntervalMinutes != oldValue else { return }
            appDelegate?.applyAutoSaveIntervalSetting(autoSaveIntervalMinutes)
        }
    }

    /// Optional because ⌘+ / ⌘− can leave the stored zoom between the named
    /// stops; the picker then shows nothing selected rather than lying.
    var textSize: TextSizeSetting? {
        didSet {
            guard !isRestoringExternalValues, textSize != oldValue, let textSize else { return }
            appDelegate?.applyTextSizeSetting(textSize)
        }
    }

    var isAlwaysOnTop: Bool {
        didSet {
            guard !isRestoringExternalValues, isAlwaysOnTop != oldValue else { return }
            appDelegate?.applyAlwaysOnTopSetting(isAlwaysOnTop)
        }
    }

    /// A plain stored default with nothing to apply: it is read the next time
    /// a document opens, so unlike the settings above it has no fan-out.
    var opensDocumentsInTabs: Bool {
        didSet {
            guard !isRestoringExternalValues, opensDocumentsInTabs != oldValue else { return }
            TabOpeningPolicy.isEnabled = opensDocumentsInTabs
        }
    }

    var opensMarkdownLinksInNewWindows: Bool {
        didSet {
            guard !isRestoringExternalValues else { return }
            UserDefaults.standard.set(opensMarkdownLinksInNewWindows,
                                      forKey: "MarkdownPreview.opensMarkdownLinksInNewWindows")
        }
    }

    var themeColors: ThemeColorsSetting {
        didSet {
            guard !isRestoringExternalValues, themeColors != oldValue else { return }
            ThemeColorsSetting.current = themeColors
            appDelegate?.applyThemeColorsSetting()
        }
    }

    func setThemeColor(_ color: NSColor,
                       slot: ThemeColorSlot,
                       scheme: ThemeColorScheme) {
        var colors = themeColors
        colors.setColor(color, slot, scheme)
        themeColors = colors
    }

    /// Explicit reset, unlike selecting Original, discards its saved colors.
    func resetThemeColors() {
        applyPreset(.defaultPreset)
        applyReadingLook(themeColors: ThemePreset.defaultPreset.setting,
                         documentFont: ThemePreset.defaultPreset.font,
                         readerLayout: ReaderLayoutSetting(), appearance: .automatic)
    }

    /// The theme the reader last applied from a gallery. Remembered so Reset
    /// puts *that* theme back — hand-edited colors, a swapped face or moved
    /// sliders undo to the theme they were built on, rather than dropping the
    /// reader onto the default one.
    private(set) var appliedPreset = ThemePreset.applied()

    /// Everything a theme reset or the Customize Theme sheet changes at once.
    struct ReadingLook: Equatable {
        var readerLayout: ReaderLayoutSetting
        var documentFont: DocumentFontSetting
        var themeColors: ThemeColorsSetting
        var appearance: AppearanceMode
    }

    var readingLook: ReadingLook {
        ReadingLook(readerLayout: readerLayout, documentFont: documentFont,
                    themeColors: themeColors, appearance: appearance)
    }

    /// The applied theme's own look: what Reset Theme in the Customize
    /// Theme sheet returns to.
    var appliedPresetLook: ReadingLook {
        ReadingLook(readerLayout: ReaderLayoutSetting(boldText: appliedPreset.boldText),
                    documentFont: appliedPreset.font,
                    themeColors: appliedPreset.setting,
                    appearance: appliedPreset.requiredAppearance ?? .automatic)
    }

    func applyReadingLook(_ look: ReadingLook) {
        applyReadingLook(themeColors: look.themeColors, documentFont: look.documentFont,
                         readerLayout: look.readerLayout, appearance: look.appearance)
    }

    /// Applies a whole reading look at once — what the Customize Theme sheet
    /// hands over when the reader saves. Coalesced, so the open documents
    /// update once rather than once per dimension.
    func applyReadingLook(themeColors newColors: ThemeColorsSetting,
                          documentFont newFont: DocumentFontSetting,
                          readerLayout newLayout: ReaderLayoutSetting,
                          appearance newAppearance: AppearanceMode? = nil) {
        let apply = {
            self.themeColors = newColors
            self.documentFont = newFont
            self.readerLayout = newLayout
            if let newAppearance { self.appearance = newAppearance }
        }
        guard let appDelegate else { return apply() }
        appDelegate.withCoalescedEditorAppearanceUpdates(apply)
    }

    /// Customizing a theme retains its identity, even if its colors match another.
    var selectedPreset: ThemePreset? {
        appliedPreset
    }

    /// Saves the outgoing look and restores the selected theme's own settings.
    func applyPreset(_ preset: ThemePreset) {
        guard let appDelegate else { return applyPresetValues(preset) }
        // One re-render for the whole look rather than one per dimension.
        appDelegate.withCoalescedEditorAppearanceUpdates { applyPresetValues(preset) }
    }

    private func applyPresetValues(_ preset: ThemePreset) {
        // Store the current look under its active preset before switching.
        ThemePreset.applied().save(.init(colors: ThemeColorsSetting.current,
                                        font: DocumentFontSetting.current,
                                        layout: ReaderLayoutSetting.current,
                                        appearance: AppearanceMode.current))
        let look = preset.restoredLook()
        preset.recordApplied()
        appliedPreset = preset
        themeColors = look.colors
        appearance = look.appearance
        documentFont = look.font
        readerLayout = look.layout
    }

    /// Selected entry in the "Open documents in" picker, as an `OpenTargetChoice.id`.
    var openTargetID: String {
        didSet {
            guard !isRestoringOpenTarget,
                  openTargetID != oldValue,
                  let choice = openTargets.first(where: { $0.id == openTargetID }) else { return }
            switch choice.selection {
            case .editor(let candidate): OpenTargetCatalog.setDefaultEditor(candidate)
            case .llm(let candidate): OpenTargetCatalog.setDefaultLLM(candidate)
            }
            appDelegate?.refreshOpenTargetsInOpenDocuments()
        }
    }

    private(set) var openTargets: [OpenTargetChoice] = []

    /// Set while `reloadOpenTargets` mirrors the persisted default into the
    /// picker. Without it, merely opening the pane would write back a default
    /// the user never chose — and `resolveDefaultOpenAction` behaves
    /// differently once a kind is persisted.
    private var isRestoringOpenTarget = false
    private var isRestoringExternalValues = false

    /// True once `shared` exists. Launch code consults it so a comparison
    /// against the model never forces its creation.
    nonisolated(unsafe) private(set) static var hasLoadedShared = false

    private init() {
        appLanguage = AppLanguageSetting.selection()
        appearance = AppearanceMode.current
        contentWidth = ContentWidthSetting.current
        showSourceLineNumbers = SourceLineNumberSetting.current
        autoSaveIntervalMinutes = AutoSaveSetting.currentMinutes
        textSize = TextSizeSetting.current
        documentFont = DocumentFontSetting.current
        readerLayout = ReaderLayoutSetting.current
        textAlignment = TextAlignmentSetting.current
        isAlwaysOnTop = AlwaysOnTopPolicy.isEnabled
        opensDocumentsInTabs = TabOpeningPolicy.isEnabled
        opensMarkdownLinksInNewWindows = UserDefaults.standard.bool(forKey: "MarkdownPreview.opensMarkdownLinksInNewWindows")
        themeColors = ThemeColorsSetting.current
        openTargetID = ""
        Self.hasLoadedShared = true
        // The picker's app list is loaded when General Settings appears
        // (and by showSettingsWindow); discovering every editor and reading
        // its Info.plist here would put ~70 ms on the launch path.
    }

    /// Mirrors a File menu choice into the Settings picker.
    func refreshAutoSaveInterval() {
        let minutes = AutoSaveSetting.currentMinutes
        guard autoSaveIntervalMinutes != minutes else { return }
        isRestoringExternalValues = true
        defer { isRestoringExternalValues = false }
        autoSaveIntervalMinutes = minutes
    }

    /// Re-reads preferences changed through other app controls.
    func refreshFromExternalSources() {
        isRestoringExternalValues = true
        defer { isRestoringExternalValues = false }

        appliedPreset = ThemePreset.applied()
        appLanguage = AppLanguageSetting.selection()
        appearance = AppearanceMode.current
        contentWidth = ContentWidthSetting.current
        showSourceLineNumbers = SourceLineNumberSetting.current
        autoSaveIntervalMinutes = AutoSaveSetting.currentMinutes
        textSize = TextSizeSetting.current
        documentFont = DocumentFontSetting.current
        readerLayout = ReaderLayoutSetting.current
        textAlignment = TextAlignmentSetting.current
        isAlwaysOnTop = AlwaysOnTopPolicy.isEnabled
        opensDocumentsInTabs = TabOpeningPolicy.isEnabled
        opensMarkdownLinksInNewWindows = UserDefaults.standard.bool(forKey: "MarkdownPreview.opensMarkdownLinksInNewWindows")
        themeColors = ThemeColorsSetting.current
    }

    /// Re-reads installed apps and the persisted default. Called when the
    /// General pane appears so newly installed editors show up without a
    /// relaunch.
    func reloadOpenTargets() {
        let llmApps = OpenTargetCatalog.llmCandidates()
        let editors = OpenTargetCatalog.markdownEditorCandidates()

        openTargets =
            llmApps.map { OpenTargetChoice(llm: $0) }
            + editors.map { OpenTargetChoice(editor: $0) }

        let current = OpenTargetCatalog.resolveDefaultOpenAction(
            editors: editors,
            defaultEditor: OpenTargetCatalog.resolveDefaultEditor(among: editors),
            llmApps: llmApps,
            defaultLLM: OpenTargetCatalog.resolveDefaultLLM(among: llmApps)
        )
        guard let current else { return }

        let match = openTargets.first { choice in
            switch (choice.selection, current) {
            case let (.llm(lhs), .llm(rhs)): return lhs.target.id == rhs.target.id
            case let (.editor(lhs), .editor(rhs)): return OpenTargetCatalog.sameEditor(lhs, rhs)
            default: return false
            }
        }
        guard let match, match.id != openTargetID else { return }
        isRestoringOpenTarget = true
        openTargetID = match.id
        isRestoringOpenTarget = false
    }
}

struct OpenTargetChoice: Identifiable {
    let id: String
    let title: String
    let icon: NSImage
    let isAIApp: Bool
    let selection: OpenActionSelection

    @MainActor
    init(llm candidate: LLMCandidate) {
        id = "llm:\(candidate.target.id)"
        title = candidate.target.title
        icon = OpenTargetCatalog.icon(for: candidate.appURL, size: 16)
        isAIApp = true
        selection = .llm(candidate)
    }

    @MainActor
    init(editor candidate: EditorCandidate) {
        let canonicalPath = OpenTargetCatalog.canonicalAppURL(candidate.url).path
        id = "editor:\(candidate.bundleID ?? "unknown"):\(canonicalPath)"
        title = OpenTargetCatalog.displayName(for: candidate.url)
        icon = OpenTargetCatalog.icon(for: candidate.url, size: 16)
        isAIApp = false
        selection = .editor(candidate)
    }
}
