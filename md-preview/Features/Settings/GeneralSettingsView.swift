//
//  GeneralSettingsView.swift
//  md-preview
//

import SwiftUI

// MARK: - General

struct GeneralSettingsView: View {
    @Bindable private var model = SettingsModel.shared

    var body: some View {
        Form {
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
                        Toggle(L("Open documents in tabs"), isOn: $model.opensDocumentsInTabs)
                        Toggle(L("Open Markdown links in new windows"), isOn: $model.opensMarkdownLinksInNewWindows)
                    }
                }
                .settingsGroupGap()

                LabeledContent(columnLabel("Windows")) {
                    Toggle(L("Always on Top"), isOn: $model.isAlwaysOnTop)
                }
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
                if model.openTargets.isEmpty {
                    LabeledContent(columnLabel("Open documents in")) {
                        Text(L("No apps available")).foregroundStyle(.secondary)
                    }
                } else {
                    Picker(columnLabel("Open documents in"), selection: $model.openTargetID) {
                        aiAppItems
                        editorItems
                    }
                    .fixedSize()
                }
            }
        }
        .formStyle(.columns)
        .onAppear {
            model.refreshFromExternalSources()
            model.reloadOpenTargets()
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
        let apps = model.openTargets.filter(\.isAIApp)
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
        let editors = model.openTargets.filter { !$0.isAIApp }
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
