import SwiftUI

struct InsertSettingsView: View {
    @Bindable private var model = SettingsModel.shared

    var body: some View {
        Form {
            Section {
                LabeledContent(columnLabel("Date format")) {
                    TextField("", text: Binding(
                        get: { model.slashDateFormat },
                        set: { model.setSlashDateFormat($0) }
                    ))
                    .frame(width: 220)
                }
                LabeledContent(columnLabel("Time format")) {
                    TextField("", text: Binding(
                        get: { model.slashTimeFormat },
                        set: { model.setSlashTimeFormat($0) }
                    ))
                    .frame(width: 220)
                }
                SettingsCaption(L("Type /date, /time, /table, /code or /math and press Return to insert. Date and time accept yyyy-MM-dd HH:mm:ss tokens; type /time:HH:mm or /date:yyyy/MM/dd to override the format inline."))
                    .settingsGroupGap()
            }

            Section {
                LabeledContent(columnLabel("Custom snippets")) {
                    ScrollViewReader { proxy in
                        VStack(alignment: .leading, spacing: 8) {
                            ScrollView {
                                VStack(spacing: 8) {
                                    ForEach(model.slashSnippets) { snippet in
                                        snippetRow(snippet).id(snippet.id)
                                    }
                                }
                                .padding(4)
                            }
                            .frame(width: 380, height: 128)
                            .background(.background, in: RoundedRectangle(cornerRadius: 6))
                            .onChange(of: model.slashSnippets.count) { old, new in
                                if new > old, let last = model.slashSnippets.last {
                                    proxy.scrollTo(last.id, anchor: .bottom)
                                    editingName = last.id
                                }
                            }
                            Button(L("Add Snippet")) { model.addSlashSnippet() }
                        }
                    }
                }
                SettingsCaption(L("Type a custom command name and press Return to insert its text. Built-in commands keep priority."))
                    .settingsGroupGap()
            }
        }
        .formStyle(.columns)
        .onAppear {
            model.refreshFromExternalChanges()
        }
    }

    @FocusState private var editingName: UUID?

    private func snippetRow(_ snippet: SlashSnippetSetting) -> some View {
        HStack(spacing: 8) {
            Text("/")
            TextField(L("Command"), text: Binding(
                get: { model.slashSnippets.first(where: { $0.id == snippet.id })?.name ?? "" },
                set: { model.updateSlashSnippet(snippet.id, name: $0) }
            ))
            .frame(width: 100)
            .focused($editingName, equals: snippet.id)
            TextField(L("Text"), text: Binding(
                get: { model.slashSnippets.first(where: { $0.id == snippet.id })?.text ?? "" },
                set: { model.updateSlashSnippet(snippet.id, text: $0) }
            ))
            Button {
                model.removeSlashSnippet(snippet.id)
            } label: {
                Image(systemName: "minus.circle")
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(L("Remove Snippet"))
        }
    }
}
