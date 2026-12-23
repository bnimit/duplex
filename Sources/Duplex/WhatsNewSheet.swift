import SwiftUI
import DuplexKit

/// Where the rebuild that some Duplex versions bring to existing instances stands.
enum InstanceUpdateStatus: Equatable {
    case updating
    case waitingToQuit([String])
    case failed
    case done
}

/// What changed in this version of Duplex, and what happens to the user's instances. Opens by
/// itself once after an update, and from the app menu.
struct WhatsNewSheet: View {
    let notes: ReleaseNotes
    /// nil when this version leaves instances alone, or there are none.
    let status: InstanceUpdateStatus?
    let hasClaudeInstance: Bool
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 12) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable().frame(width: 44, height: 44)
                    .accessibilityHidden(true)
                Text("What\u{2019}s new in Duplex \(notes.version)")
                    .font(.system(size: 17, weight: .semibold))
                    .accessibilityAddTraits(.isHeader)
            }
            VStack(alignment: .leading, spacing: 12) {
                ForEach(notes.highlights, id: \.title) { highlight in
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Circle().fill(DuplexTheme.indigo).frame(width: 6, height: 6)
                            .alignmentGuide(.firstTextBaseline) { $0[.bottom] + 2 }
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(highlight.title).font(.system(size: 13, weight: .medium))
                            Text(highlight.detail).font(.callout).foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            if let status { instanceUpdate(status) }
            HStack {
                Button("All release notes") { NSWorkspace.shared.open(DuplexConfig.releaseNotesURL) }
                    .buttonStyle(.link)
                    .font(.callout)
                Spacer()
                Button("Continue") { dismiss() }
                    .modifier(ProminentActionStyle())
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 460)
    }

    private func instanceUpdate(_ status: InstanceUpdateStatus) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Your instances").font(.system(size: 13, weight: .semibold))
            Group {
                switch status {
                case .updating:
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.small)
                        Text("Updating them to this version\u{2026}")
                    }
                case .waitingToQuit(let names):
                    Text("Quit \(WhatsNew.list(names)), then come back to Duplex so it can update \(names.count == 1 ? "it" : "them").")
                case .failed:
                    Text("Some could not be updated. They still open as before.")
                case .done:
                    Text("They are all up to date.")
                }
                if hasClaudeInstance {
                    Text("If a Claude instance asks for your Mac login password to read \u{201C}Claude Safe Storage\u{201D}, choose **Always Allow**.")
                }
            }
            .font(.callout)
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
            .fill(Color.primary.opacity(0.05)))
    }
}
