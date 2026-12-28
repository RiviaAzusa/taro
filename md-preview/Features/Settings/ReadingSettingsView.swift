// Reading preferences shared with the existing menu and preview settings.
// Moving these controls does not change their persistence or rendering scope.

import SwiftUI

struct ReadingSettingsView: View {
    @Bindable private var model = SettingsModel.shared

    var body: some View {
        Form {
            LabeledContent(columnLabel("Text size")) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        TextSizePicker(selection: $model.textSize)
                        Text(String(format: NSLocalizedString("New windows %d%%", comment: "Default zoom"),
                                    Int((model.state.newWindowZoom * 100).rounded())))
                            .monospacedDigit()
                    }
                    SettingsCaption(NSLocalizedString("Changes here apply to all windows.", comment: "Text size scope"))
                }
            }

            Picker(columnLabel("Content Width"), selection: $model.contentWidth) {
                ForEach(ContentWidthSetting.allCases, id: \.self) { setting in
                    Text(setting.title).tag(setting)
                }
            }
            .fixedSize()

            Picker(columnLabel("Text alignment"), selection: $model.textAlignment) {
                ForEach(TextAlignmentSetting.allCases, id: \.self) { setting in
                    Text(setting.title).tag(setting)
                }
            }
            .fixedSize()
            Picker(columnLabel("File link hover preview"), selection: $model.fileLinkHover) {
                ForEach(FileLinkHover.allCases, id: \.self) { setting in
                    Text(setting.title).tag(setting)
                }
            }
            .fixedSize()
            Toggle(columnLabel("Show Line Numbers in Source Mode"), isOn: $model.showSourceLineNumbers)
            Toggle(columnLabel("Wrap Code Blocks by Default"), isOn: $model.wrapsCodeBlocksByDefault)
            SettingsCaption(L("Zooming a document window with ⌘+ and ⌘− changes the text size. Fonts and reading layout live in the toolbar's Themes (aA) popover."))
                .settingsGroupGap()
        }
        .formStyle(.columns)
        .onAppear {
            model.refreshFromExternalChanges()
        }
    }
}
