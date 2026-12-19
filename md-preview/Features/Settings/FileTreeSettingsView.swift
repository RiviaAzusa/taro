import SwiftUI

struct FileTreeSettingsView: View {
    @State private var settings = FileTreeSettings.load()
    @State private var showingRules = false

    var body: some View {
        LabeledContent(columnLabel("File Tree")) {
            HStack {
                Picker(L("Show files"), selection: $settings.mode) {
                    Text(L("Documents Only")).tag(FileTreeSettings.Mode.documents)
                    Text(L("Documents and Attachments")).tag(FileTreeSettings.Mode.attachments)
                    Text(L("All Files")).tag(FileTreeSettings.Mode.all)
                }
                .labelsHidden()
                .fixedSize()
                Button(L("Customize Display Rules…")) { showingRules = true }
            }
        }
        .onChange(of: settings) { _, value in value.save() }
        .sheet(isPresented: $showingRules) {
            FileTreeRulesView(draft: settings) { settings = $0 }
        }
    }
}

private struct FileTreeRulesView: View {
    @Environment(\.dismiss) private var dismiss
    @FocusState private var focusedRule: UUID?
    @State var draft: FileTreeSettings
    let apply: (FileTreeSettings) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(L("File Display Rules")).font(.headline)
            GroupBox(L("Attachment Types")) {
                LazyVGrid(columns: [GridItem(.flexible(), alignment: .leading),
                                    GridItem(.flexible(), alignment: .leading)], spacing: 8) {
                    attachment(.images, "Images")
                    attachment(.pdf, "PDF")
                    attachment(.media, "Audio and Video")
                    attachment(.office, "Office and iWork")
                }
                .padding(8)
            }
            VStack(alignment: .leading, spacing: 6) {
                Text(L("Hide Files and Folders"))
                rules
                Text(L("Paths start at the file tree root. Use * within a name and ** across folders. All Files ignores these rules."))
                    .font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Button(L("Restore Defaults")) {
                    draft = FileTreeSettings(mode: draft.mode)
                }
                Spacer()
                Button(L("Cancel")) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(L("Done")) {
                    for i in draft.rules.indices {
                        draft.rules[i].pattern = draft.rules[i].pattern.trimmingCharacters(in: .whitespacesAndNewlines)
                    }
                    draft.rules.removeAll { $0.pattern.isEmpty }
                    apply(draft)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(22)
        .frame(width: 464)
    }

    private func attachment(_ type: FileTreeSettings.Attachment, _ title: String) -> some View {
        Toggle(L(title), isOn: Binding(
            get: { draft.attachments.contains(type) },
            set: { enabled in
                if enabled { draft.attachments.insert(type) }
                else { draft.attachments.remove(type) }
            }
        ))
    }

    private var rules: some View {
        VStack(alignment: .leading, spacing: 0) {
            ScrollViewReader { scroll in
                ScrollView {
                    VStack(spacing: 8) {
                        ForEach($draft.rules) { $rule in
                            HStack {
                                Toggle(L("Enable Rule"), isOn: $rule.enabled).labelsHidden()
                                TextField("**/*.tmp", text: $rule.pattern)
                                    .font(.system(.body, design: .monospaced))
                                    .focused($focusedRule, equals: rule.id)
                                Button {
                                    let id = rule.id
                                    draft.rules.removeAll { $0.id == id }
                                } label: {
                                    Image(systemName: "minus.circle")
                                }
                                .buttonStyle(.borderless)
                                .accessibilityLabel(L("Remove Rule"))
                            }
                            .id(rule.id)
                        }
                    }
                    .padding(8)
                }
                .frame(height: 140)
                .onChange(of: focusedRule) { _, id in
                    if let id { scroll.scrollTo(id) }
                }
            }
            Divider()
            Button {
                let rule = FileTreeSettings.Rule(pattern: "")
                draft.rules.append(rule)
                focusedRule = rule.id
            } label: {
                Label(L("Add Rule"), systemImage: "plus")
            }
            .buttonStyle(.borderless)
            .padding(8)
        }
        .background(.background)
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(.separator))
    }
}
