import SwiftUI

struct AboutSettingsView: View {
    var body: some View {
        Form {
            LabeledContent(columnLabel("Version")) {
                Text(versionNumber)
                    .textSelection(.enabled)
            }
        }
        .formStyle(.columns)
    }

    private var versionNumber: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "—"
        let build = info?["CFBundleVersion"] as? String ?? "—"
        return "\(version) (\(build))"
    }
}
