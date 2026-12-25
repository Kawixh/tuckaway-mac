import SwiftUI

enum SettingsPane: CaseIterable {
    case folders, skipRules, ai, general, about

    static let groups: [[SettingsPane]] = [[.folders, .skipRules, .ai], [.general, .about]]

    var title: String {
        switch self {
        case .folders: "Folders"
        case .skipRules: "Skip Rules"
        case .ai: "AI Sorting"
        case .general: "General"
        case .about: "About"
        }
    }

    var symbol: String {
        switch self {
        case .folders: "folder.fill"
        case .skipRules: "hand.raised.fill"
        case .ai: "sparkles"
        case .general: "gear"
        case .about: "info.circle"
        }
    }

    /// Top and bottom of the icon's tile. Fixed values, because a sidebar blends system colors into its background and selection.
    var colors: [Color] {
        switch self {
        case .folders: [Color(red: 0, green: 0.58, blue: 1), Color(red: 0, green: 0.53, blue: 0.98)]
        case .skipRules: [Color(red: 1, green: 0.29, blue: 0.29), Color(red: 0.96, green: 0.24, blue: 0.25)]
        case .ai: [Color(red: 0.45, green: 0.42, blue: 1), Color(red: 0.40, green: 0.37, blue: 0.95)]
        case .general, .about: [Color(red: 0.64, green: 0.64, blue: 0.66), Color(red: 0.56, green: 0.56, blue: 0.58)]
        }
    }

    /// What the pane holds, so searching for a setting finds it.
    private var contents: String {
        switch self {
        case .folders: "Watch Add Sort Subfolders Preview Stop Watching"
        case .skipRules: "Ignore Leave Alone New Rule Import Built In"
        case .ai: "Apple Intelligence OpenRouter API Key Model Provider Reasoning"
        case .general: "Open at Login Software Updates Logs"
        case .about: "Version Source Code GitHub"
        }
    }

    func matches(_ search: String) -> Bool {
        let search = search.trimmingCharacters(in: .whitespaces)
        return search.isEmpty || "\(title) \(contents)".localizedCaseInsensitiveContains(search)
    }
}

/// A white symbol on a colored tile, as in System Settings.
struct SettingsIcon: View {
    let pane: SettingsPane
    let size: CGFloat

    var body: some View {
        Image(systemName: pane.symbol)
            .font(.system(size: size * 0.535))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background {
                RoundedRectangle(cornerRadius: size * 0.26)
                    .fill(LinearGradient(colors: pane.colors, startPoint: .top, endPoint: .bottom))
                    .shadow(color: .black.opacity(0.25), radius: 0.5, y: 0.5)
            }
            .accessibilityHidden(true)
    }
}

/// The card that says what a pane is for, at its top.
struct SettingsHeader: View {
    let pane: SettingsPane
    let text: String

    var body: some View {
        Section {
            HStack(alignment: .top, spacing: 10) {
                SettingsIcon(pane: pane, size: 48)
                    .padding(6)
                VStack(alignment: .leading, spacing: 2) {
                    Text(pane.title)
                    Text(text)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .accessibilityElement(children: .combine)
        }
    }
}
