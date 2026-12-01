//
//  AdvancedSettingsView.swift
//  md-preview
//
//  App link approvals.
//

import SwiftUI

struct AdvancedSettingsView: View {
    var body: some View {
        Form {
            LabeledContent(columnLabel("App links")) {
                VStack(alignment: .leading, spacing: 6) {
                    Button(L("Reset App Link Approvals")) {
                        ExternalLinkPolicy.reset(defaults: .standard)
                    }
                    SettingsCaption(L("Ask again before opening custom app links. Approvals are saved per URL scheme."))
                }
            }
        }
        .formStyle(.columns)
    }
}
