#if canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#elseif canImport(Darwin)
import Darwin
#endif
import BacktraceCore
import Foundation

/// ANSI styling, switched off when output is not a terminal or NO_COLOR is set.
enum Style {
    static let enabled = isatty(STDOUT_FILENO) == 1
        && ProcessInfo.processInfo.environment["NO_COLOR"] == nil
        && ProcessInfo.processInfo.environment["TERM"] != "dumb"

    static func bold(_ text: String) -> String { wrap(text, "1") }
    static func dim(_ text: String) -> String { wrap(text, "2") }
    static func selected(_ text: String) -> String { wrap(text, "7") }

    static func assistant(_ kind: AssistantKind, _ text: String) -> String {
        switch kind {
        case .codex: wrap(text, "32")
        case .claude: wrap(text, "38;5;208")
        case .grok: wrap(text, "34")
        case .openCode: wrap(text, "35")
        }
    }

    static func role(_ role: TranscriptRole, _ text: String) -> String {
        switch role {
        case .user: wrap(text, "1;36")
        case .assistant: wrap(text, "1;33")
        case .tool: wrap(text, "2")
        case .system: wrap(text, "2")
        }
    }

    private static func wrap(_ text: String, _ code: String) -> String {
        // Re-apply the style after any reset inside the text, so a selected
        // row stays highlighted across its coloured columns.
        guard enabled else { return text }
        let reapplied = text.replacingOccurrences(of: "\u{1B}[0m", with: "\u{1B}[0m\u{1B}[\(code)m")
        return "\u{1B}[\(code)m\(reapplied)\u{1B}[0m"
    }
}

enum Output {
    /// "claude", or "claude·work" for a session from a non-default profile.
    static func assistantLabel(_ session: AssistantSession) -> String {
        let base = session.assistant.executableName
        guard let directory = session.configDirectory, !directory.isDefault else { return base }
        return "\(base)·\(directory.name)"
    }

    static func table(_ sessions: [AssistantSession]) -> String {
        let width = Style.enabled ? Terminal.size.columns : 200
        let idWidth = 8
        let timeWidth = 10
        let assistantWidth = max(9, min(16, sessions.map { assistantLabel($0).count }.max() ?? 8))
        let projectWidth = min(24, max(7, sessions.map(\.projectName.count).max() ?? 7))
        let titleWidth = max(20, width - idWidth - timeWidth - assistantWidth - projectWidth - 4)

        var lines = [Style.dim(
            "ID".fitted(to: idWidth) + " "
                + "UPDATED".fitted(to: timeWidth) + " "
                + "ASSISTANT".fitted(to: assistantWidth) + " "
                + "PROJECT".fitted(to: projectWidth) + " "
                + "TITLE"
        )]
        for session in sessions {
            lines.append(
                String(session.sessionID.prefix(idWidth)).fitted(to: idWidth) + " "
                    + DatePresentation.relative(session.updatedAt).fitted(to: timeWidth) + " "
                    + Style.assistant(session.assistant, assistantLabel(session).fitted(to: assistantWidth)) + " "
                    + session.projectName.terminalSafe.fitted(to: projectWidth) + " "
                    + session.title.terminalSafe.compactWhitespace.clipped(to: titleWidth)
            )
        }
        return lines.joined(separator: "\n")
    }

    static func json(_ sessions: [AssistantSession]) throws -> String {
        let iso = Date.ISO8601FormatStyle()
        let values: [[String: Any]] = sessions.map { session in
            [
                "id": session.id,
                "assistant": session.assistant.rawValue,
                "sessionID": session.sessionID,
                "title": session.title,
                "summary": session.summary ?? NSNull(),
                "projectPath": session.projectPath ?? NSNull(),
                "gitBranch": session.gitBranch ?? NSNull(),
                "model": session.model ?? NSNull(),
                "createdAt": session.createdAt.map { iso.format($0) } ?? NSNull(),
                "updatedAt": iso.format(session.updatedAt),
                "archived": session.isArchived,
                "configDirectory": session.configDirectory?.url.path ?? NSNull(),
                "sourcePath": session.sourceURL.path,
                "resumeCommand": session.resumeCommand
            ]
        }
        let data = try JSONSerialization.data(withJSONObject: values, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        return String(decoding: data, as: UTF8.self)
    }

    static func details(_ session: AssistantSession) -> String {
        var rows: [(String, String)] = [
            ("Title", session.title),
            ("Assistant", session.assistant.displayName + (session.configDirectory.map { $0.isDefault ? "" : " (\($0.name))" } ?? "")),
            ("Session", session.sessionID),
            ("Project", session.projectPath ?? "Unknown")
        ]
        if let branch = session.gitBranch { rows.append(("Branch", branch)) }
        if let model = session.model { rows.append(("Model", model)) }
        if let created = session.createdAt { rows.append(("Started", DatePresentation.dateTime(created))) }
        rows.append(("Updated", "\(DatePresentation.dateTime(session.updatedAt)) (\(DatePresentation.relative(session.updatedAt)))"))
        if session.isArchived { rows.append(("Archived", "yes")) }
        rows.append(("Resume", session.resumeCommand))
        return rows.map { Style.dim($0.0.fitted(to: 10)) + " " + $0.1.terminalSafe }.joined(separator: "\n")
    }

    static func transcriptLines(_ preview: TranscriptPreview, width: Int, styled: Bool) -> [String] {
        guard !preview.entries.isEmpty else {
            return ["No conversation messages could be read from this session."]
        }
        var lines: [String] = []
        for entry in preview.entries {
            var label: String
            switch entry.role {
            case .user: label = "You"
            case .assistant: label = "Assistant"
            case .tool: label = "Tool"
            case .system: label = "System"
            }
            if let timestamp = entry.timestamp {
                label += " · " + DatePresentation.dateTime(timestamp)
            }
            lines.append(styled ? Style.role(entry.role, label) : label)
            lines.append(contentsOf: entry.text.wrapped(to: width - 2).map { "  " + $0 })
            lines.append("")
        }
        if preview.isTruncated {
            lines.append("… preview ends here; resume the session to see the rest.")
        }
        return lines
    }
}
