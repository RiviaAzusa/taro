//
//  SettingsModel.swift
//  md-preview
//
//  The one in-memory source of truth for the preferences the Settings window,
//  the toolbar popover, and the menus all edit.
//
//  Every change goes through one of the explicit commit methods below. A commit
//  writes the existing defaults key (same key, same default as before), updates
//  the observable state, and publishes exactly one `SettingsChange`; the app
//  delegate turns that notification into window updates. Views bind to the
//  model, menus call the same methods, and nothing copies `UserDefaults` back
//  into the model after an in-app edit.
//

import Foundation
import Observation

/// What one commit changed. The app delegate maps each case to the surfaces
/// that must be repainted, so a multi-field change such as applying a theme
/// repaints once rather than once per field.
enum SettingsChange: Equatable {
    case appLanguage
    case appearance
    case documentFont
    case textAlignment
    case readerLayout
    case contentWidth
    case sourceLineNumbers
    case codeWrap
    case slashCommands
    case autoSaveInterval
    case textSize
    case alwaysOnTop
    case openingMode
    case opensDocumentsInTabs
    case opensMarkdownLinksInNewWindows
    case themeColors
    case themeSurface
    /// Theme colors, surface material, reading face, layout, and appearance in one transaction.
    case readingLook
    /// Values another writer persisted behind this process (a second instance,
    /// or a document window's zoom). See `ExternalSettingsChange`.
    case externalReload(ExternalSettingsChange)
}

/// Which surfaces one external adoption changed. The observer replays exactly
/// the ones that have live window state behind them, so a preference changed in
/// another instance cannot leave this instance's windows on the old value.
struct ExternalSettingsChange: Equatable {
    /// Appearance, theme colors, font, layout, alignment, source line numbers.
    var readingLook = false
    var codeWrap = false
    var slashCommands = false
    var appLanguage = false
    var contentWidth = false
    var autoSaveInterval = false
    var textSize = false
    var alwaysOnTop = false
}

/// Receives the store's change notifications. The app delegate owns the windows
/// a change reaches, so it is the one observer.
@MainActor
protocol SettingsModelObserver: AnyObject {
    func settingsDidCommit(_ change: SettingsChange, from model: SettingsModel)
}

/// Every preference the store owns, loaded from and written to `UserDefaults`.
struct SettingsState: Equatable {
    var appLanguage: String
    var appearance: AppearanceMode
    var documentFont: DocumentFontSetting
    var textAlignment: TextAlignmentSetting
    var readerLayout: ReaderLayoutSetting
    var contentWidth: ContentWidthSetting
    var showSourceLineNumbers: Bool
    var wrapsCodeBlocksByDefault: Bool
    var slashCommands: SlashCommandsSetting
    var autoSaveIntervalMinutes: Int
    var newWindowZoom: CGFloat
    var textSize: TextSizeSetting?
    var isAlwaysOnTop: Bool
    var defaultOpeningMode: EditorMode
    var favoriteFolderOpeningModes: [String: EditorMode]
    var opensDocumentsInTabs: Bool
    var opensMarkdownLinksInNewWindows: Bool
    var themeColors: ThemeColorsSetting
    var themeSurface: ThemeSurfaceSetting
    var appliedPreset: ThemePreset

    static func load(from defaults: UserDefaults, languageDomain: String?) -> Self {
        Self(appLanguage: AppLanguageSetting.selection(defaults: defaults, domain: languageDomain),
             appearance: AppearanceMode.read(from: defaults),
             documentFont: DocumentFontSetting.read(from: defaults),
             textAlignment: TextAlignmentSetting.read(from: defaults),
             readerLayout: ReaderLayoutSetting.read(from: defaults),
             contentWidth: ContentWidthSetting.read(from: defaults),
             showSourceLineNumbers: SourceLineNumberSetting.read(from: defaults),
             wrapsCodeBlocksByDefault: CodeWrapSetting.read(from: defaults),
             slashCommands: SlashCommandsSetting.read(from: defaults),
             autoSaveIntervalMinutes: AutoSaveSetting.currentMinutes(from: defaults),
             newWindowZoom: TextSizeSetting.currentZoom(from: defaults),
             textSize: TextSizeSetting.read(from: defaults),
             isAlwaysOnTop: AlwaysOnTopPolicy.read(from: defaults),
             defaultOpeningMode: OpeningModeSetting.read(from: defaults),
             favoriteFolderOpeningModes: OpeningModeSetting.readFavoriteModes(from: defaults),
             opensDocumentsInTabs: TabOpeningPolicy.read(from: defaults),
             opensMarkdownLinksInNewWindows: defaults.bool(forKey: SettingsModel.opensMarkdownLinksInNewWindowsKey),
             themeColors: ThemeColorsSetting.read(from: defaults),
             themeSurface: ThemeSurfaceSetting.read(from: defaults),
             appliedPreset: ThemePreset.applied(in: defaults))
    }
}

// MARK: - Model

@Observable
@MainActor
final class SettingsModel {
    static let shared = SettingsModel()

    /// Written with `set` even when off, unlike the settings that clear their
    /// key at the default value. Kept as-is so existing installs read the same.
    nonisolated static let opensMarkdownLinksInNewWindowsKey = "MarkdownPreview.opensMarkdownLinksInNewWindows"

    private let defaults: UserDefaults
    private let languageDomain: String?
    private(set) var state: SettingsState
    weak var observer: (any SettingsModelObserver)?

    init(defaults: UserDefaults = .standard,
         languageDomain: String? = Bundle.main.bundleIdentifier) {
        self.defaults = defaults
        self.languageDomain = languageDomain
        ThemePreset.migrate(in: defaults)
        state = SettingsState.load(from: defaults, languageDomain: languageDomain)
    }

    // MARK: - General

    var appLanguage: String {
        get { state.appLanguage }
        set { setAppLanguage(newValue) }
    }

    func setAppLanguage(_ language: String) {
        commit(language, to: \.appLanguage, change: .appLanguage, persist: AppLanguageSetting.save)
    }

    var defaultOpeningMode: EditorMode {
        get { state.defaultOpeningMode }
        set {
            commit(newValue, to: \.defaultOpeningMode, change: .openingMode, persist: OpeningModeSetting.write)
        }
    }

    func favoriteOpeningMode(for folder: URL) -> EditorMode? {
        state.favoriteFolderOpeningModes[folder.persistedPath]
    }

    func setFavoriteOpeningMode(_ mode: EditorMode?, for folder: URL) {
        var modes = state.favoriteFolderOpeningModes
        modes[folder.persistedPath] = mode
        commit(.openingMode,
               persist: { OpeningModeSetting.writeFavoriteModes(modes, to: defaults) },
               mutate: { $0.favoriteFolderOpeningModes = modes })
    }

    func openingMode(for file: URL?) -> EditorMode {
        OpeningModeResolver.mode(for: file, overrides: state.favoriteFolderOpeningModes, default: defaultOpeningMode)
    }

    func refreshFavoriteOpeningModes() {
        state.favoriteFolderOpeningModes = OpeningModeSetting.readFavoriteModes(from: defaults)
    }

    var opensDocumentsInTabs: Bool {
        get { state.opensDocumentsInTabs }
        set { setOpensDocumentsInTabs(newValue) }
    }

    func setOpensDocumentsInTabs(_ isEnabled: Bool) {
        commit(isEnabled, to: \.opensDocumentsInTabs, change: .opensDocumentsInTabs, persist: TabOpeningPolicy.write)
    }

    var opensMarkdownLinksInNewWindows: Bool {
        get { state.opensMarkdownLinksInNewWindows }
        set { setOpensMarkdownLinksInNewWindows(newValue) }
    }

    func setOpensMarkdownLinksInNewWindows(_ isEnabled: Bool) {
        commit(.opensMarkdownLinksInNewWindows,
               persist: { self.defaults.set(isEnabled, forKey: Self.opensMarkdownLinksInNewWindowsKey) },
               mutate: { $0.opensMarkdownLinksInNewWindows = isEnabled })
    }

    var isAlwaysOnTop: Bool {
        get { state.isAlwaysOnTop }
        set { setAlwaysOnTop(newValue) }
    }

    func setAlwaysOnTop(_ isEnabled: Bool) {
        commit(isEnabled, to: \.isAlwaysOnTop, change: .alwaysOnTop, persist: AlwaysOnTopPolicy.write)
    }

    var autoSaveIntervalMinutes: Int {
        get { state.autoSaveIntervalMinutes }
        set { setAutoSaveInterval(minutes: newValue) }
    }

    func setAutoSaveInterval(minutes: Int) {
        let normalized = AutoSaveSetting.clampedMinutes(minutes)
        commit(normalized, to: \.autoSaveIntervalMinutes, change: .autoSaveInterval, persist: AutoSaveSetting.store)
    }

    // MARK: - Reading

    var appearance: AppearanceMode {
        get { state.appearance }
        set { setAppearance(newValue) }
    }

    /// A fixed-appearance theme outranks the reader's choice.
    func setAppearance(_ mode: AppearanceMode) {
        let resolved = state.appliedPreset.requiredAppearance ?? mode
        commit(resolved, to: \.appearance, change: .appearance, persist: AppearanceMode.write)
    }

    var isAppearanceLocked: Bool {
        state.appliedPreset.requiredAppearance != nil
    }

    var wrapsCodeBlocksByDefault: Bool {
        get { state.wrapsCodeBlocksByDefault }
        set {
            commit(newValue, to: \.wrapsCodeBlocksByDefault, change: .codeWrap, persist: CodeWrapSetting.write)
        }
    }

    var slashCommands: SlashCommandsSetting { state.slashCommands }
    var slashDateFormat: String { state.slashCommands.dateFormat }
    var slashTimeFormat: String { state.slashCommands.timeFormat }
    var slashSnippets: [SlashSnippetSetting] { state.slashCommands.snippets }

    func setSlashDateFormat(_ value: String) {
        var next = state.slashCommands
        next.dateFormat = value
        commitSlashCommands(next)
    }

    func setSlashTimeFormat(_ value: String) {
        var next = state.slashCommands
        next.timeFormat = value
        commitSlashCommands(next)
    }

    func addSlashSnippet() {
        var next = state.slashCommands
        next.snippets.append(SlashSnippetSetting())
        commitSlashCommands(next)
    }

    func updateSlashSnippet(_ id: UUID, name: String? = nil, text: String? = nil) {
        var next = state.slashCommands
        guard let index = next.snippets.firstIndex(where: { $0.id == id }) else { return }
        if let name { next.snippets[index].name = name }
        if let text { next.snippets[index].text = text }
        commitSlashCommands(next)
    }

    func removeSlashSnippet(_ id: UUID) {
        var next = state.slashCommands
        next.snippets.removeAll { $0.id == id }
        commitSlashCommands(next)
    }

    private func commitSlashCommands(_ next: SlashCommandsSetting) {
        commit(.slashCommands,
               persist: { SlashCommandsSetting.write(next, to: self.defaults) },
               mutate: { $0.slashCommands = next })
    }

    var previewSettings: PreviewSettings {
        let layout = readerLayout.editorCSS(font: documentFont, alignment: textAlignment,
                                            fullWidth: contentWidth == .fullWidth)
        let theme = appliedPreset.editorCSS(colors: themeColors, surface: themeSurface, font: documentFont, reduceTransparency: true)
        return PreviewSettings(theme: theme, layout: layout,
                               appearance: appearance.rawValue, zoom: state.newWindowZoom,
                               wrapCode: wrapsCodeBlocksByDefault, language: AppLanguageSetting.loadedLanguage())
    }

    var documentFont: DocumentFontSetting {
        get { state.documentFont }
        set { setDocumentFont(newValue) }
    }

    func setDocumentFont(_ setting: DocumentFontSetting) {
        commit(setting, to: \.documentFont, change: .documentFont, persist: DocumentFontSetting.write)
    }

    var textAlignment: TextAlignmentSetting {
        get { state.textAlignment }
        set { setTextAlignment(newValue) }
    }

    func setTextAlignment(_ setting: TextAlignmentSetting) {
        commit(setting, to: \.textAlignment, change: .textAlignment, persist: TextAlignmentSetting.write)
    }

    var readerLayout: ReaderLayoutSetting {
        get { state.readerLayout }
        set { setReaderLayout(newValue) }
    }

    func setReaderLayout(_ layout: ReaderLayoutSetting) {
        commit(layout, to: \.readerLayout, change: .readerLayout, persist: ReaderLayoutSetting.write)
    }

    var contentWidth: ContentWidthSetting {
        get { state.contentWidth }
        set { setContentWidth(newValue) }
    }

    func setContentWidth(_ setting: ContentWidthSetting) {
        commit(setting, to: \.contentWidth, change: .contentWidth, persist: ContentWidthSetting.write)
    }

    var showSourceLineNumbers: Bool {
        get { state.showSourceLineNumbers }
        set { setShowSourceLineNumbers(newValue) }
    }

    func setShowSourceLineNumbers(_ isVisible: Bool) {
        commit(isVisible, to: \.showSourceLineNumbers, change: .sourceLineNumbers, persist: SourceLineNumberSetting.write)
    }

    /// Optional because ⌘+ / ⌘− can leave the stored zoom between the named
    /// stops; the picker then shows nothing selected rather than lying.
    var textSize: TextSizeSetting? {
        get { state.textSize }
        set { setTextSize(newValue) }
    }

    func setTextSize(_ setting: TextSizeSetting?) {
        guard let setting else { return }
        commit(.textSize,
               persist: { TextSizeSetting.store(setting, in: self.defaults) },
               mutate: {
                   $0.textSize = setting
                   $0.newWindowZoom = setting.zoom
               })
    }

    // MARK: - Theme colors

    var themeColors: ThemeColorsSetting {
        get { state.themeColors }
        set { setThemeColors(newValue) }
    }

    func setThemeColors(_ colors: ThemeColorsSetting) {
        commit(colors, to: \.themeColors, change: .themeColors, persist: ThemeColorsSetting.write)
    }

    var themeSurface: ThemeSurfaceSetting {
        get { state.themeSurface }
        set { setThemeSurface(newValue) }
    }

    func setThemeSurface(_ surface: ThemeSurfaceSetting) {
        commit(surface, to: \.themeSurface, change: .themeSurface, persist: ThemeSurfaceSetting.write)
    }

    /// Everything a theme reset or the Customize Theme sheet changes at once.
    struct ReadingLook: Equatable {
        var readerLayout: ReaderLayoutSetting
        var documentFont: DocumentFontSetting
        var themeColors: ThemeColorsSetting
        var appearance: AppearanceMode
        var themeSurface: ThemeSurfaceSetting = ThemeSurfaceSetting()
    }

    var readingLook: ReadingLook {
        ReadingLook(readerLayout: state.readerLayout, documentFont: state.documentFont,
                    themeColors: state.themeColors, appearance: state.appearance,
                    themeSurface: state.themeSurface)
    }

    /// The applied theme's own look: what Reset Theme in the Customize Theme
    /// sheet returns to.
    var appliedPresetLook: ReadingLook {
        let preset = state.appliedPreset
        return ReadingLook(readerLayout: preset.layout,
                           documentFont: preset.font,
                           themeColors: preset.setting,
                           appearance: preset.requiredAppearance ?? .automatic,
                           themeSurface: preset.surface)
    }

    /// Applies a whole reading look in one commit — what the Customize Theme
    /// sheet hands over when the reader saves. Open documents restyle once.
    func applyReadingLook(_ look: ReadingLook) {
        commit(.readingLook,
               persist: {
                   ThemeColorsSetting.write(look.themeColors, to: self.defaults)
                   ThemeSurfaceSetting.write(look.themeSurface, to: self.defaults)
                   DocumentFontSetting.write(look.documentFont, to: self.defaults)
                   ReaderLayoutSetting.write(look.readerLayout, to: self.defaults)
                   AppearanceMode.write(look.appearance, to: self.defaults)
               },
               mutate: {
                   $0.themeColors = look.themeColors
                   $0.themeSurface = look.themeSurface
                   $0.documentFont = look.documentFont
                   $0.readerLayout = look.readerLayout
                   $0.appearance = look.appearance
               })
    }

    /// The theme the reader last applied from a gallery. Remembered so Reset
    /// puts *that* theme back — hand-edited colors, a swapped face or moved
    /// sliders undo to the theme they were built on, rather than dropping the
    /// reader onto the default one.
    var appliedPreset: ThemePreset {
        state.appliedPreset
    }

    /// Gallery selection. Customizing a theme retains its identity, even if
    /// its colors match another.
    var selectedPreset: ThemePreset? {
        state.appliedPreset
    }

    /// Saves the outgoing look under its own theme and restores the selected
    /// theme's look — one commit, one repaint.
    func applyThemePreset(_ preset: ThemePreset) {
        let current = state
        // Read the target's look before writing anything: re-selecting the
        // applied theme restores its own look instead of re-saving the
        // customized one over it.
        let look = preset.restoredLook(in: defaults)

        var next = current
        next.appliedPreset = preset
        next.themeColors = look.colors
        next.themeSurface = look.surface
        next.documentFont = look.font
        next.readerLayout = look.layout
        next.appearance = look.appearance

        commit(.readingLook,
               persist: {
                   // The look the reader leaves behind stays with the theme it
                   // was edited in, so returning to that theme brings it back.
                   if preset != current.appliedPreset {
                       current.appliedPreset.save(.init(colors: current.themeColors,
                                                        font: current.documentFont,
                                                        layout: current.readerLayout,
                                                        appearance: current.appearance,
                                                        surface: current.themeSurface),
                                                  in: self.defaults)
                   }
                   preset.recordApplied(in: self.defaults)
                   ThemeColorsSetting.write(next.themeColors, to: self.defaults)
                   ThemeSurfaceSetting.write(next.themeSurface, to: self.defaults)
                   DocumentFontSetting.write(next.documentFont, to: self.defaults)
                   ReaderLayoutSetting.write(next.readerLayout, to: self.defaults)
                   AppearanceMode.write(next.appearance, to: self.defaults)
               },
               making: next)
    }

    // MARK: - External writers

    /// Adopts values another writer persisted: a second app instance, or a
    /// document window's zoom. One atomic snapshot swap, so there is no
    /// restoring flag and no per-field copy list. Returns whether anything
    /// changed; publishes once with the surfaces the observer must replay.
    @discardableResult
    func refreshFromExternalChanges() -> Bool {
        let persisted = SettingsState.load(from: defaults, languageDomain: languageDomain)
        guard persisted != state else { return false }
        let change = ExternalSettingsChange(
            readingLook: persisted.appliedPreset != state.appliedPreset
                || persisted.appearance != state.appearance
                || persisted.themeColors != state.themeColors
                || persisted.themeSurface != state.themeSurface
                || persisted.documentFont != state.documentFont
                || persisted.readerLayout != state.readerLayout
                || persisted.textAlignment != state.textAlignment
                || persisted.showSourceLineNumbers != state.showSourceLineNumbers,
            codeWrap: persisted.wrapsCodeBlocksByDefault != state.wrapsCodeBlocksByDefault,
            slashCommands: persisted.slashCommands != state.slashCommands,
            appLanguage: persisted.appLanguage != state.appLanguage,
            contentWidth: persisted.contentWidth != state.contentWidth,
            autoSaveInterval: persisted.autoSaveIntervalMinutes != state.autoSaveIntervalMinutes,
            textSize: persisted.newWindowZoom != state.newWindowZoom,
            alwaysOnTop: persisted.isAlwaysOnTop != state.isAlwaysOnTop)
        state = persisted
        observer?.settingsDidCommit(.externalReload(change), from: self)
        return true
    }

    /// Mirrors a zoom a document window already persisted. Silent on purpose:
    /// that window applied it itself, and the other windows keep their own
    /// zoom until the reader sets a text size in Settings.
    func adoptDocumentZoom() {
        let zoom = TextSizeSetting.currentZoom(from: defaults)
        guard zoom != state.newWindowZoom else { return }
        state.newWindowZoom = zoom
        state.textSize = TextSizeSetting.read(from: defaults)
    }

    // MARK: - Commit

    private func commit<Value>(_ value: Value,
                               to keyPath: WritableKeyPath<SettingsState, Value>,
                               change: SettingsChange,
                               persist: (Value, UserDefaults) -> Void) {
        commit(change,
               persist: { persist(value, defaults) },
               mutate: { $0[keyPath: keyPath] = value })
    }

    /// The single write path. Persists first, then publishes: every reader of
    /// the static preference types sees the new value by the time windows are
    /// asked to repaint, and one commit yields one notification.
    private func commit(_ change: SettingsChange,
                        persist: () -> Void,
                        mutate: (inout SettingsState) -> Void) {
        var next = state
        mutate(&next)
        commit(change, persist: persist, making: next)
    }

    private func commit(_ change: SettingsChange,
                        persist: () -> Void,
                        making next: SettingsState) {
        guard next != state else { return }
        state = next
        persist()
        observer?.settingsDidCommit(change, from: self)
    }
}
