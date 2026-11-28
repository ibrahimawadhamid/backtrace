import Foundation

extension String {
    package var shellQuoted: String {
        "'" + replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    package var foldedForSearch: String {
        folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
            .lowercased()
    }

    package var compactWhitespace: String {
        split(whereSeparator: \Character.isWhitespace).joined(separator: " ")
    }

    package func clipped(to length: Int) -> String {
        guard count > length else { return self }
        return String(prefix(max(0, length - 1))) + "…"
    }

    package var isUsefulPrompt: Bool {
        let value = trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return false }
        let ignoredPrefixes = [
            "<environment_context>",
            "<system-reminder>",
            "<permissions instructions>",
            "# AGENTS.md instructions"
        ]
        return !ignoredPrefixes.contains { value.hasPrefix($0) }
    }
}
