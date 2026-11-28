#if canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#elseif canImport(Darwin)
import Darwin
#endif
import BacktraceCore
import Foundation

struct CLIError: Error {
    let message: String
    var status: Int32 = 1
}

struct Options {
    var assistant: AssistantKind?
    var project: String?
    var search: [String] = []
    var limit: Int?
    var json = false
    var includeAll = false
    var positionals: [String] = []
}

@main
struct BacktraceCLI {
    static let version = "0.2.0"

    /// `$HOME` when set, like other command-line tools, so a different home
    /// can be scanned. Foundation on Linux ignores it.
    static let home: URL = {
        if let path = ProcessInfo.processInfo.environment["HOME"], path.hasPrefix("/") {
            return URL(fileURLWithPath: path, isDirectory: true)
        }
        return FileManager.default.homeDirectoryForCurrentUser
    }()

    static let usage = """
    backtrace: browse and resume Codex, Claude Code, Grok Build and OpenCode sessions.

    Usage:
      backtrace [options] [search…]   Open the interactive picker (in a terminal)
      backtrace list [options] [search…]
                                      Print sessions, newest first
      backtrace show <session>        Print a session's details and transcript
      backtrace resume <session>      Resume a session in this terminal
      backtrace command <session>     Print the command that resumes a session

    Options:
      -a, --assistant <name>   codex, claude, grok or opencode
      -p, --project <path>     Only sessions in this folder or below it (. for here)
      -n, --limit <count>      Show at most this many sessions (list default: 30)
          --all                List every matching session
          --json               Print machine-readable JSON (list, show)
      -h, --help               Show this help
      -V, --version            Show the version

    <session> is a session ID or the first few characters of one, as shown by
    `backtrace list`. Sessions are read straight from each assistant's history
    folder; nothing is uploaded.
    """

    static func main() async {
        // A terminal already has the shell environment, so skip the
        // interactive zsh lookup the macOS app needs.
        setenv("BACKTRACE_NO_LOGIN_SHELL", "1", 1)
        do {
            try await run(Array(CommandLine.arguments.dropFirst()))
        } catch let error as CLIError {
            FileHandle.standardError.write(Data("backtrace: \(error.message)\n".utf8))
            exit(error.status)
        } catch {
            FileHandle.standardError.write(Data("backtrace: \(error.localizedDescription)\n".utf8))
            exit(1)
        }
    }

    static func run(_ arguments: [String]) async throws {
        let options = try parse(arguments)
        var positionals = options.positionals
        let commands = ["list", "ls", "show", "view", "resume", "command", "cmd", "pick", "help"]
        let command = positionals.first.flatMap { commands.contains($0) ? $0 : nil }
        if command != nil { positionals.removeFirst() }

        switch command {
        case "help":
            print(usage)
        case "list", "ls":
            let sessions = try await scan(options, search: options.search + positionals)
            let limit = options.includeAll ? sessions.count : (options.limit ?? 30)
            let shown = Array(sessions.prefix(limit))
            if options.json {
                print(try Output.json(shown))
            } else if shown.isEmpty {
                printError("No sessions found.")
            } else {
                print(Output.table(shown))
                if shown.count < sessions.count {
                    printError("Showing \(shown.count) of \(sessions.count). Use --all or --limit for more.")
                }
            }
        case "show", "view":
            let session = try await resolve(positionals, options)
            if options.json {
                print(try Output.json([session]))
                return
            }
            print(Output.details(session))
            print("")
            let installations = InstallationDetector(home: home).detectAll()
            let preview = await TranscriptLoader(installations: installations).load(session)
            let width = Style.enabled ? Terminal.size.columns : 100
            print(Output.transcriptLines(preview, width: width, styled: Style.enabled).joined(separator: "\n"))
        case "resume":
            resume(try await resolve(positionals, options))
        case "command", "cmd":
            print(try await resolve(positionals, options).resumeCommand)
        default:
            guard Terminal.isInteractive else {
                // Not a terminal: behave like `list` so pipes still work.
                try await run(["list"] + arguments)
                return
            }
            try await pick(options, query: (options.search + positionals).joined(separator: " "))
        }
    }

    // MARK: - Commands

    static func pick(_ options: Options, query: String) async throws {
        var filters = options
        filters.assistant = nil
        let (sessions, installations) = try await scanWithInstallations(filters, search: [])
        guard !sessions.isEmpty else {
            throw CLIError(message: "No sessions found for any installed assistant.")
        }
        let picker = Picker(sessions: sessions, installations: installations, query: query, assistant: options.assistant)
        switch await picker.run() {
        case .resume(let session):
            resume(session)
        case .printCommand(let session):
            print(session.resumeCommand)
        case .quit:
            break
        }
    }

    /// Replaces this process with the assistant, so it owns the terminal.
    static func resume(_ session: AssistantSession) -> Never {
        let command = session.resumeCommand
        printError(Style.dim("→ \(command)"))
        if let projectPath = session.projectPath, !FileManager.default.fileExists(atPath: projectPath) {
            printError("The project folder \(projectPath) does not exist on this machine.")
            exit(1)
        }
        let arguments = ["/bin/sh", "-c", command]
        var pointers = arguments.map { strdup($0) } + [nil]
        execv("/bin/sh", &pointers)
        printError("Could not start /bin/sh: \(String(cString: strerror(errno)))")
        exit(1)
    }

    // MARK: - Scanning and lookup

    static func scan(_ options: Options, search: [String]) async throws -> [AssistantSession] {
        try await scanWithInstallations(options, search: search).0
    }

    static func scanWithInstallations(
        _ options: Options,
        search: [String]
    ) async throws -> ([AssistantSession], [AssistantInstallation]) {
        if Terminal.isInteractive {
            FileHandle.standardError.write(Data(Style.dim("Scanning sessions…").utf8))
        }
        let result = await SessionScanner(home: home).scan()
        if Terminal.isInteractive {
            FileHandle.standardError.write(Data("\r\u{1B}[K".utf8))
        }
        for warning in result.warnings {
            printError("warning: \(warning)")
        }
        if result.installations.isEmpty {
            throw CLIError(message: "No supported assistant (codex, claude, grok, opencode) was found on PATH.")
        }

        let project = options.project.map(normalizedProject)
        let terms = search.joined(separator: " ").foldedForSearch.split(separator: " ").map(String.init)
        let sessions = result.sessions.filter { session in
            if let assistant = options.assistant, session.assistant != assistant { return false }
            if let project {
                guard let path = session.projectPath, path == project || path.hasPrefix(project + "/") else {
                    return false
                }
            }
            guard !terms.isEmpty else { return true }
            let text = session.searchableText
            return terms.allSatisfy { text.contains($0) }
        }
        return (sessions, result.installations)
    }

    static func resolve(_ positionals: [String], _ options: Options) async throws -> AssistantSession {
        guard let query = positionals.first else {
            throw CLIError(message: "Name a session, for example: backtrace resume 3f2a9c1e", status: 2)
        }
        let sessions = try await scan(options, search: [])
        if let exact = sessions.first(where: { $0.id == query }) { return exact }
        var matches = sessions.filter { $0.sessionID == query }
        if matches.isEmpty {
            matches = sessions.filter { $0.sessionID.lowercased().hasPrefix(query.lowercased()) }
        }
        switch matches.count {
        case 0:
            throw CLIError(message: "No session matches “\(query)”.")
        case 1:
            return matches[0]
        default:
            let list = matches.prefix(8).map { "  \($0.sessionID)  \(Output.assistantLabel($0))  \($0.title.clipped(to: 60))" }
            throw CLIError(message: "“\(query)” matches \(matches.count) sessions:\n" + list.joined(separator: "\n"))
        }
    }

    static func normalizedProject(_ input: String) -> String {
        let homePath = Self.home.path
        var path = input
        if path == "~" { path = homePath } else if path.hasPrefix("~/") { path = homePath + path.dropFirst() }
        if !path.hasPrefix("/") {
            path = FileManager.default.currentDirectoryPath + "/" + path
        }
        let standardized = URL(fileURLWithPath: path).standardizedFileURL.path
        return standardized.count > 1 && standardized.hasSuffix("/") ? String(standardized.dropLast()) : standardized
    }

    // MARK: - Arguments

    static func parse(_ arguments: [String]) throws -> Options {
        var options = Options()
        var index = 0

        func value(for flag: String) throws -> String {
            index += 1
            guard index < arguments.count else {
                throw CLIError(message: "\(flag) needs a value.", status: 2)
            }
            return arguments[index]
        }

        while index < arguments.count {
            let argument = arguments[index]
            switch argument {
            case "-h", "--help":
                print(usage)
                exit(0)
            case "-V", "--version":
                print("backtrace \(version)")
                exit(0)
            case "-a", "--assistant":
                options.assistant = try assistant(named: value(for: argument))
            case "-p", "--project":
                options.project = try value(for: argument)
            case "-n", "--limit":
                let raw = try value(for: argument)
                guard let limit = Int(raw), limit > 0 else {
                    throw CLIError(message: "--limit needs a positive number, not “\(raw)”.", status: 2)
                }
                options.limit = limit
            case "--all":
                options.includeAll = true
            case "--json":
                options.json = true
            case "--":
                options.positionals += arguments[(index + 1)...]
                index = arguments.count
            default:
                if argument.hasPrefix("-"), argument.count > 1 {
                    throw CLIError(message: "Unknown option \(argument). Run backtrace --help.", status: 2)
                }
                options.positionals.append(argument)
            }
            index += 1
        }
        return options
    }

    static func assistant(named name: String) throws -> AssistantKind {
        switch name.lowercased() {
        case "codex": return .codex
        case "claude", "claude-code", "claudecode": return .claude
        case "grok", "grok-build": return .grok
        case "opencode", "open-code": return .openCode
        default:
            throw CLIError(message: "Unknown assistant “\(name)”. Use codex, claude, grok or opencode.", status: 2)
        }
    }

    static func printError(_ text: String) {
        fflush(nil)
        FileHandle.standardError.write(Data((text + "\n").utf8))
    }
}
