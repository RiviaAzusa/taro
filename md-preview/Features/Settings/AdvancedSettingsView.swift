//
//  AdvancedSettingsView.swift
//  md-preview
//
//  Command line tools and app link approvals.
//

import SwiftUI

struct AdvancedSettingsView: View {
    var body: some View {
        Form {
            if appDelegate?.canInstallCommandLineTools == true {
                LabeledContent(columnLabel("Command line tools")) {
                    VStack(alignment: .leading, spacing: 6) {
                        Button(L("Install…")) {
                            appDelegate?.installCommandLineToolsFromSettings()
                        }
                        SettingsCaption(L("Adds mdp, md-preview, and markdown-preview to your PATH. Run it again after updating the app to refresh the commands."))
                    }
                }
                .settingsGroupGap()
            }

            LabeledContent(columnLabel("App links")) {
                VStack(alignment: .leading, spacing: 6) {
                    Button(L("Reset App Link Approvals")) {
                        ExternalLinkPolicy.reset(defaults: AppearanceMode.defaults)
                    }
                    SettingsCaption(L("Ask again before opening custom app links. Approvals are saved per URL scheme."))
                }
            }
        }
        .formStyle(.columns)
    }
}
