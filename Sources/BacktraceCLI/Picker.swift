import BacktraceCore
import Foundation

/// Full-screen session picker: type to filter, arrows to move, Enter to resume.
final class Picker {
    enum Outcome {
        case resume(AssistantSession)
        case printCommand(AssistantSession)
        case quit
    }

    private let sessions: [AssistantSession]
    private let installations: [AssistantInstallation]
    private let terminal = Terminal()
    private var query: String
    private var assistant: AssistantKind?
    private var filtered: [AssistantSession] = []
    private var cursor = 0
    private var top = 0
    private var message: String?

    init(
        sessions: [AssistantSession],
        installations: [AssistantInstallation],
        query: String = "",
        assistant: AssistantKind? = nil
    ) {
        self.sessions = sessions
        self.installations = installations
        self.query = query
        self.assistant = assistant
        applyFilter()
    }

    func run() async -> Outcome {
        terminal.enter()
        defer { terminal.leave() }

        var lastSize = (rows: 0, columns: 0)
        var needsDraw = true
        while true {
            let size = Terminal.size
            if needsDraw || size != lastSize {
                draw(size)
                lastSize = size
                needsDraw = false
            }

            let key = terminal.readKey()
            if key == .none { continue }
            needsDraw = true
            message = nil

            switch key {
            case .up, .control("p"):
                move(by: -1)
            case .down, .control("n"):
                move(by: 1)
            case .pageUp:
                move(by: -max(1, listHeight(size.rows) - 1))
            case .pageDown:
                move(by: max(1, listHeight(size.rows) - 1))
            case .home:
                move(by: -cursor)
            case .end:
                move(by: filtered.count)
            case .tab:
                cycleAssistant(forward: true)
            case .shiftTab:
                cycleAssistant(forward: false)
            case .backspace:
                if !query.isEmpty {
                    query.removeLast()
                    applyFilter()
                }
            case .control("u"):
                query = ""
                applyFilter()
            case .text(let text):
                query += text
                applyFilter()
            case .enter:
                if let session = selected { return .resume(session) }
            case .right, .control("o"), .control("v"):
                if let session = selected, await showTranscript(session) {
                    return .resume(session)
                }
            case .control("y"):
                if let session = selected { return .printCommand(session) }
            case .escape, .control("c"), .control("d"):
                return .quit
            default:
                needsDraw = false
            }
        }
    }

    // MARK: - State

    private var selected: AssistantSession? {
        filtered.indices.contains(cursor) ? filtered[cursor] : nil
    }

    private func applyFilter() {
        let terms = query.foldedForSearch.split(separator: " ").map(String.init)
        filtered = sessions.filter { session in
            if let assistant, session.assistant != assistant { return false }
            guard !terms.isEmpty else { return true }
            let text = session.searchableText
            return terms.allSatisfy { text.contains($0) }
        }
        cursor = 0
        top = 0
    }

    private func move(by delta: Int) {
        guard !filtered.isEmpty else { return }
        cursor = min(max(0, cursor + delta), filtered.count - 1)
    }

    private func cycleAssistant(forward: Bool) {
        let present = AssistantKind.allCases.filter { kind in sessions.contains { $0.assistant == kind } }
        let options: [AssistantKind?] = [nil] + present.map(Optional.some)
        let index = options.firstIndex(where: { $0 == assistant }) ?? 0
        let next = (index + (forward ? 1 : options.count - 1)) % options.count
        assistant = options[next]
        applyFilter()
    }

    private func listHeight(_ rows: Int) -> Int {
        max(1, rows - 5)
    }

    // MARK: - Drawing

    private func draw(_ size: (rows: Int, columns: Int)) {
        let width = size.columns
        let height = listHeight(size.rows)
        if cursor < top { top = cursor }
        if cursor >= top + height { top = cursor - height + 1 }

        var lines: [String] = []
        let scope = assistant?.displayName ?? "All assistants"
        let header = " Backtrace  \(filtered.count) of \(sessions.count) sessions  ·  \(scope)"
        lines.append(Style.bold(header.fitted(to: width)))
        lines.append(" › " + query.terminalSafe + Style.dim("▏"))

        let timeWidth = 10
        let assistantWidth = 12
        let projectWidth = min(22, max(10, width / 6))
        let titleWidth = max(10, width - timeWidth - assistantWidth - projectWidth - 6)

        for row in 0..<height {
            let index = top + row
            guard filtered.indices.contains(index) else {
                if filtered.isEmpty && row == 0 {
                    lines.append(Style.dim("   No sessions match."))
                } else {
                    lines.append("")
                }
                continue
            }
            let session = filtered[index]
            let time = DatePresentation.relative(session.updatedAt)
            let line = "  "
                + time.fitted(to: timeWidth) + " "
                + Style.assistant(session.assistant, Output.assistantLabel(session).fitted(to: assistantWidth)) + " "
                + Style.dim(session.projectName.terminalSafe.fitted(to: projectWidth)) + " "
                + session.title.terminalSafe.compactWhitespace.fitted(to: titleWidth)
            lines.append(index == cursor ? Style.selected(line) : line)
        }

        if let session = selected {
            var details = [session.projectPath ?? "Unknown project"]
            if let branch = session.gitBranch { details.append(branch) }
            if let model = session.model { details.append(model) }
            details.append(session.sessionID)
            lines.append(Style.dim((" " + details.joined(separator: "  ·  ")).terminalSafe.fitted(to: width)))
        } else {
            lines.append("")
        }
        let help = message ?? " ↑↓ move  type to filter  Tab assistant  Enter resume  → transcript  ^Y print command  Esc quit"
        lines.append(Style.dim(help.fitted(to: width)))

        terminal.write("\u{1B}[H" + lines.map { $0 + "\u{1B}[K" }.joined(separator: "\r\n") + "\u{1B}[J")
    }

    // MARK: - Transcript

    /// Shows the transcript preview. Returns true when the person pressed
    /// Enter to resume the session from there.
    private func showTranscript(_ session: AssistantSession) async -> Bool {
        terminal.write("\u{1B}[H\u{1B}[2J" + Style.dim(" Loading transcript…"))
        let preview = await TranscriptLoader(installations: installations).load(session)

        var offset = 0
        var lastSize = (rows: 0, columns: 0)
        var lines: [String] = []
        var needsDraw = true
        while true {
            let size = Terminal.size
            if size != lastSize {
                lines = Output.transcriptLines(preview, width: size.columns - 2, styled: true)
                lastSize = size
                needsDraw = true
            }
            let height = max(1, size.rows - 2)
            let maxOffset = max(0, lines.count - height)
            offset = min(max(0, offset), maxOffset)

            if needsDraw {
                var screen = [Style.bold((" " + session.title.terminalSafe.compactWhitespace).fitted(to: size.columns))]
                for row in 0..<height {
                    let index = offset + row
                    screen.append(lines.indices.contains(index) ? " " + lines[index] : "")
                }
                let position = lines.isEmpty ? "empty" : "\(min(lines.count, offset + height)) / \(lines.count) lines"
                screen.append(Style.dim(" ↑↓ scroll  Space/PgDn page  Enter resume  Esc back  ·  \(position)".fitted(to: size.columns)))
                terminal.write("\u{1B}[H" + screen.map { $0 + "\u{1B}[K" }.joined(separator: "\r\n") + "\u{1B}[J")
                needsDraw = false
            }

            let key = terminal.readKey()
            needsDraw = key != .none
            switch key {
            case .up, .text("k"): offset -= 1
            case .down, .text("j"): offset += 1
            case .pageUp, .text("b"): offset -= height - 1
            case .pageDown, .text(" "): offset += height - 1
            case .home, .text("g"): offset = 0
            case .end, .text("G"): offset = maxOffset
            case .enter: return true
            case .escape, .left, .text("q"), .control("c"): return false
            default: break
            }
        }
    }
}
