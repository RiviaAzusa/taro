//
//  GeneralSettingsView.swift
//  md-preview
//

import SwiftUI

// MARK: - General

struct GeneralSettingsView: View {
    @Bindable private var model = SettingsModel.shared
    @Bindable private var openTargets = OpenTargetsModel.shared
    @State private var favorites = FavoriteFolders.all
    @AppStorage(DefaultHandlerPrompt.eligibleKey) private var eligibleForDefaultHint = false
    @AppStorage(DefaultHandlerPrompt.didAskKey) private var showedDefaultHint = false
    @State private var markdownHandler = DefaultHandlerPrompt.Status.current

    var body: some View {
        Form {
            if let controller = SoftwareUpdates.controller {
                Section {
                    LabeledContent(columnLabel("Software Update")) {
                        SoftwareUpdateSettings(controller: controller)
                    }
                    .settingsGroupGap()
                }
            }
            Section {
                Picker(columnLabel("Language"), selection: $model.appLanguage) {
                    Text(L("System Default")).tag(AppLanguageSetting.systemDefault)
                    ForEach(AppLanguageSetting.availableLanguages(), id: \.self) { language in
                        Text(verbatim: AppLanguageSetting.displayName(for: language)).tag(language)
                    }
                }
                .fixedSize()
                SettingsCaption(L("Takes effect after you reopen Taro."))
                    .settingsGroupGap()
            }

            Section {
                LabeledContent(columnLabel("Opening files")) {
                    VStack(alignment: .leading, spacing: 6) {
                        Picker(L("Default opening mode"), selection: $model.defaultOpeningMode) {
                            ForEach(openingModes, id: \.self) { mode in
                                Text(openingModeTitle(mode)).tag(mode)
                            }
                        }
                        Toggle(L("Open documents in tabs"), isOn: $model.opensDocumentsInTabs)
                        Toggle(L("Open Markdown links in new windows"), isOn: $model.opensMarkdownLinksInNewWindows)
                    }
                }
                .settingsGroupGap()

                if !favorites.isEmpty {
                    LabeledContent(columnLabel("Favorite folder modes")) {
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(favorites, id: \.self) { folder in
                                Picker(selection: Binding(
                                    get: { model.favoriteOpeningMode(for: folder) },
                                    set: { model.setFavoriteOpeningMode($0, for: folder) }
                                )) {
                                    Text(verbatim: inheritanceTitle(for: folder)).tag(nil as EditorMode?)
                                    ForEach(openingModes, id: \.self) { mode in
                                        Text(openingModeTitle(mode)).tag(Optional(mode))
                                    }
                                } label: {
                                    Text(verbatim: OpeningModeResolver.displayPath(for: folder, among: favorites))
                                        .foregroundStyle(folder.isExistingDirectory ? .primary : .secondary)
                                }
                                .help(folder.path)
                            }
                        }
                    }
                    .settingsGroupGap()
                }

                LabeledContent(columnLabel("Windows")) {
                    Toggle(L("Always on Top"), isOn: $model.isAlwaysOnTop)
                }
                .settingsGroupGap()
            }

            Section {
                FileTreeSettingsView().settingsGroupGap()

                defaultMarkdownAppRow

                LabeledContent(columnLabel("Quick Look")) {
                    Button(L("Manage Quick Look Extensions…")) {
                        let pane = "x-apple.systempreferences:com.apple.LoginItems-Settings.extension"
                        let url = URL(string: pane + "?extensionPointIdentifier=com.apple.quicklook.preview")!
                        NSWorkspace.shared.open(url)
                    }
                }
                SettingsCaption(L("Press Space in Finder to preview Markdown. If another app provides the preview, enable Taro and turn off competing Markdown extensions."))
                    .settingsGroupGap()
            }

            Section {
                Picker(columnLabel("Automatic saving"), selection: $model.autoSaveIntervalMinutes) {
                    ForEach(AutoSaveSetting.menuValues, id: \.self) { minutes in
                        Text(AutoSaveSetting.title(for: minutes)).tag(minutes)
                    }
                }
                .fixedSize()
                SettingsCaption(autoSaveCaption)
                    .settingsGroupGap()
            }

            Section {
                if openTargets.choices.isEmpty {
                    LabeledContent(columnLabel("Open documents in")) {
                        Text(L("No apps available")).foregroundStyle(.secondary)
                    }
                } else {
                    Picker(columnLabel("Open documents in"), selection: $openTargets.openTargetID) {
                        aiAppItems
                        editorItems
                    }
                    .fixedSize()
                }
            }
        }
        .formStyle(.columns)
        .onAppear {
            model.refreshFromExternalChanges()
            openTargets.reload()
            markdownHandler = .current
            favorites = FavoriteFolders.all
        }
        .onReceive(NotificationCenter.default.publisher(for: FavoriteFolders.didChangeNotification)) { _ in
            favorites = FavoriteFolders.all
        }
    }

    private func inheritanceTitle(for folder: URL) -> String {
        let parent = OpeningModeResolver.inheritedMode(for: folder, overrides: model.state.favoriteFolderOpeningModes)
        let origin = parent.map { OpeningModeResolver.displayPath(for: $0.folder, among: favorites) }
            ?? NSLocalizedString("Global Default", comment: "Opening mode source")
        return String(format: NSLocalizedString("Inherit %@ · %@", comment: "Inherited favorite mode"),
                      origin, openingModeTitle(parent?.mode ?? model.defaultOpeningMode))
    }

    private let openingModes: [EditorMode] = [.readonly, .wysiwyg, .source]

    private func openingModeTitle(_ mode: EditorMode) -> String {
        switch mode {
        case .readonly: L("Read-Only")
        case .wysiwyg: L("WYSIWYG")
        case .source: L("Source")
        }
    }

    /// The system's default `.md` app and a button to make it Taro. The
    /// status comes from Launch Services, not from the once-only prompt flag,
    /// so it stays true whatever the reader answered there or in Finder.
    @ViewBuilder
    private var defaultMarkdownAppRow: some View {
        LabeledContent(columnLabel("Markdown files")) {
            HStack {
                Text(defaultMarkdownAppStatus)
                    .foregroundStyle(.secondary)
                Spacer()
                Button(L("Set as Default")) { setTaroAsDefaultMarkdownApp() }
                    .disabled(markdownHandler.isDefault)
            }
        }
        if eligibleForDefaultHint && !showedDefaultHint && !markdownHandler.isDefault {
            SettingsCaption(NSLocalizedString("Set Taro as the default app for Markdown files?",
                                              comment: "Default handler question"))
                .onDisappear { showedDefaultHint = true }
        }
        SettingsCaption(L("Taro will open .md files when you double-click them in Finder. You can change this later in Finder."))
    }

    private var defaultMarkdownAppStatus: String {
        if markdownHandler.isDefault { return L("Taro is the default app") }
        if let appName = markdownHandler.otherAppName {
            return String(format: L("Currently opened with %@"), appName)
        }
        return L("No default app is set")
    }

    private func setTaroAsDefaultMarkdownApp() {
        Task {
            try? await DefaultHandlerPrompt.setAsDefault()
            markdownHandler = .current
        }
    }

    private var autoSaveCaption: String {
        switch model.autoSaveIntervalMinutes {
        case AutoSaveSetting.disabledMinutes:
            return L("Press ⌘S to save your changes to the file.")
        case AutoSaveSetting.instant:
            return L("Taro saves changes to the file 2 seconds after you stop typing.")
        default:
            return String(format: L("Taro saves changes to the file %@ after you stop typing."),
                          AutoSaveSetting.title(for: model.autoSaveIntervalMinutes))
        }
    }

    @ViewBuilder
    private var aiAppItems: some View {
        let apps = openTargets.choices.filter(\.isAIApp)
        if !apps.isEmpty {
            Section(L("AI apps")) {
                ForEach(apps) { choice in
                    openTargetRow(choice)
                }
            }
        }
    }

    @ViewBuilder
    private var editorItems: some View {
        let editors = openTargets.choices.filter { !$0.isAIApp }
        if !editors.isEmpty {
            Section(L("Editors")) {
                ForEach(editors) { choice in
                    openTargetRow(choice)
                }
            }
        }
    }

    private func openTargetRow(_ choice: OpenTargetChoice) -> some View {
        HStack {
            Image(nsImage: choice.icon)
            Text(choice.title)
        }
        .tag(choice.id)
    }
}
