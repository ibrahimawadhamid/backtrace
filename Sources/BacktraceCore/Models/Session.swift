import Foundation

package enum SessionSourceFormat: String, Codable, Hashable, Sendable {
    case codexJSONL
    case claudeJSONL
    case grokJSON
    case openCodeLegacy
    case openCodeCLI
}

package struct AssistantSession: Identifiable, Hashable, Sendable {
    package let assistant: AssistantKind
    package let sessionID: String
    package let title: String
    package let summary: String?
    package let projectPath: String?
    package let gitBranch: String?
    package let model: String?
    package let createdAt: Date?
    package let updatedAt: Date
    package let messageCount: Int?
    package let fileSize: Int64
    package let sourceURL: URL
    package let sourceFormat: SessionSourceFormat
    package let isArchived: Bool
    /// Claude Code sessions remember which config directory they came from, so
    /// the resume command can point Claude Code back at the same one.
    package var configDirectory: ClaudeConfigDirectory? = nil

    package var id: String {
        let base = "\(assistant.rawValue):\(sessionID)"
        // Preserve IDs for the default profile so existing favorites and tags
        // survive, while keeping copied sessions in other profiles distinct.
        guard assistant == .claude,
              let configDirectory,
              !configDirectory.isDefault else { return base }
        return "\(base):\(configDirectory.id)"
    }

    package var projectName: String {
        guard let projectPath, !projectPath.isEmpty else { return "Unknown project" }
        return URL(fileURLWithPath: projectPath).lastPathComponent
    }

    package var resumeCommand: String {
        let launch: String
        switch assistant {
        case .codex:
            if isArchived {
                launch = "codex unarchive \(sessionID.shellQuoted) && codex resume \(sessionID.shellQuoted)"
            } else {
                launch = "codex resume \(sessionID.shellQuoted)"
            }
        case .claude:
            // Claude Code reads one config directory at a time, so a session
            // from a non-default profile only resumes with the variable set.
            let scope = configDirectory.flatMap { directory in
                directory.isDefault ? nil : "CLAUDE_CONFIG_DIR=\(directory.url.path.shellQuoted) "
            } ?? ""
            launch = "\(scope)claude --resume \(sessionID.shellQuoted)"
        case .grok:
            launch = "grok --resume \(sessionID.shellQuoted)"
        case .openCode:
            launch = "opencode --session \(sessionID.shellQuoted)"
        }

        guard let projectPath, !projectPath.isEmpty else { return launch }
        return "cd \(projectPath.shellQuoted) && \(launch)"
    }

    package var searchableText: String {
        [
            title,
            summary,
            projectPath,
            gitBranch,
            model,
            sessionID,
            assistant.displayName,
            configDirectory.map(\.name)
        ]
        .compactMap { $0 }
        .joined(separator: " ")
        .foldedForSearch
    }
}

package enum TranscriptRole: String, Hashable, Sendable {
    case user
    case assistant
    case tool
    case system
}

package struct TranscriptEntry: Identifiable, Hashable, Sendable {
    package let id: String
    package let role: TranscriptRole
    package let text: String
    package let timestamp: Date?
}

package struct TranscriptPreview: Sendable {
    package let entries: [TranscriptEntry]
    package let isTruncated: Bool

    package static let empty = TranscriptPreview(entries: [], isTruncated: false)
}

package struct ScanResult: Sendable {
    package let installations: [AssistantInstallation]
    package let sessions: [AssistantSession]
    package let claudeConfigDirectories: [ClaudeConfigDirectory]
    package let warnings: [String]
}
