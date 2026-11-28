import Foundation

package enum AssistantKind: String, CaseIterable, Codable, Hashable, Identifiable, Sendable {
    case codex
    case claude
    case grok
    case openCode

    package var id: String { rawValue }

    package var displayName: String {
        switch self {
        case .codex: "Codex"
        case .claude: "Claude Code"
        case .grok: "Grok Build"
        case .openCode: "OpenCode"
        }
    }

    package var executableName: String {
        switch self {
        case .codex: "codex"
        case .claude: "claude"
        case .grok: "grok"
        case .openCode: "opencode"
        }
    }

    package var symbolName: String {
        switch self {
        case .codex: "sparkles"
        case .claude: "sun.max.fill"
        case .grok: "bolt.fill"
        case .openCode: "terminal.fill"
        }
    }

    package var iconAssetName: String {
        switch self {
        case .codex: "codex"
        case .claude: "claude"
        case .grok: "grok"
        case .openCode: "opencode"
        }
    }

    package var colorToken: String {
        switch self {
        case .codex: "codex"
        case .claude: "claude"
        case .grok: "grok"
        case .openCode: "opencode"
        }
    }

    package func defaultHistoryRoots(home: URL) -> [URL] {
        switch self {
        case .codex:
            let codexHome = LoginShellEnvironment.value(for: "CODEX_HOME")
                .map { URL(fileURLWithPath: $0, isDirectory: true) }
                ?? home.appendingPathComponent(".codex", isDirectory: true)
            return [
                codexHome.appendingPathComponent("sessions", isDirectory: true),
                codexHome.appendingPathComponent("archived_sessions", isDirectory: true)
            ]
        case .claude:
            return ClaudeConfigDirectories.resolve(home: home).map(\.projectsRoot)
        case .grok:
            return [home.appendingPathComponent(".grok/sessions", isDirectory: true)]
        case .openCode:
            return [home.appendingPathComponent(".local/share/opencode", isDirectory: true)]
        }
    }
}

package struct AssistantInstallation: Identifiable, Hashable, Sendable {
    package let kind: AssistantKind
    package let executableURL: URL
    package let version: String?

    package var id: AssistantKind { kind }
}
