#if canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#elseif canImport(Darwin)
import Darwin
#endif
import Foundation

/// One key press, decoded from the bytes a terminal sends in raw mode.
enum Key: Equatable {
    case up, down, left, right, pageUp, pageDown, home, end
    case enter, escape, backspace, tab, shiftTab
    case control(Character)
    case text(String)
    case none

    static func parse(_ bytes: [UInt8]) -> Key {
        guard let first = bytes.first else { return .none }
        if first == 0x1B {
            if bytes.count == 1 { return .escape }
            let rest = Array(bytes.dropFirst())
            // CSI (ESC [) and SS3 (ESC O) sequences for cursor keys.
            if rest.first == 0x5B || rest.first == 0x4F {
                let body = String(decoding: rest.dropFirst(), as: UTF8.self)
                switch body {
                case "A": return .up
                case "B": return .down
                case "C": return .right
                case "D": return .left
                case "H", "1~", "7~": return .home
                case "F", "4~", "8~": return .end
                case "5~": return .pageUp
                case "6~": return .pageDown
                case "Z": return .shiftTab
                default: return .none
                }
            }
            return .escape
        }
        switch first {
        case 0x0D, 0x0A: return .enter
        case 0x7F, 0x08: return .backspace
        case 0x09: return .tab
        case 0x01...0x1A: return .control(Character(UnicodeScalar(first + 0x60)))
        default:
            let text = String(decoding: bytes, as: UTF8.self).filter { !$0.isControlCharacter }
            return text.isEmpty ? .none : .text(text)
        }
    }
}

/// Raw-mode terminal control for the interactive picker. Restores the
/// original settings on `leave()`, which the picker calls on every exit path.
final class Terminal {
    private var original = termios()
    private var isActive = false

    static var isInteractive: Bool {
        isatty(STDIN_FILENO) == 1 && isatty(STDOUT_FILENO) == 1
    }

    static var size: (rows: Int, columns: Int) {
        var window = winsize()
        #if os(Linux)
        let status = ioctl(STDOUT_FILENO, UInt(TIOCGWINSZ), &window)
        #else
        let status = ioctl(STDOUT_FILENO, TIOCGWINSZ, &window)
        #endif
        guard status == 0, window.ws_col > 0, window.ws_row > 0 else { return (24, 80) }
        return (Int(window.ws_row), Int(window.ws_col))
    }

    func enter() {
        guard !isActive else { return }
        tcgetattr(STDIN_FILENO, &original)
        var raw = original
        raw.c_lflag &= ~tcflag_t(ECHO | ICANON | ISIG | IEXTEN)
        raw.c_iflag &= ~tcflag_t(IXON | ICRNL | BRKINT | INPCK | ISTRIP)
        raw.c_cflag |= tcflag_t(CS8)
        // Return from read() after 0.2 s even without input, so the screen
        // can follow a window resize.
        withUnsafeMutableBytes(of: &raw.c_cc) { bytes in
            bytes[Int(VMIN)] = 0
            bytes[Int(VTIME)] = 2
        }
        tcsetattr(STDIN_FILENO, TCSAFLUSH, &raw)
        isActive = true
        // Alternate screen, hidden cursor, no line wrapping.
        write("\u{1B}[?1049h\u{1B}[?25l\u{1B}[?7l")
    }

    func leave() {
        guard isActive else { return }
        write("\u{1B}[?7h\u{1B}[?25h\u{1B}[?1049l")
        tcsetattr(STDIN_FILENO, TCSAFLUSH, &original)
        isActive = false
    }

    func readKey() -> Key {
        var buffer = [UInt8](repeating: 0, count: 64)
        let count = read(STDIN_FILENO, &buffer, buffer.count)
        guard count > 0 else { return .none }
        return Key.parse(Array(buffer[0..<count]))
    }

    func write(_ text: String) {
        FileHandle.standardOutput.write(Data(text.utf8))
    }
}

extension Character {
    var isControlCharacter: Bool {
        unicodeScalars.contains { $0.value < 0x20 || (0x7F...0x9F).contains($0.value) }
    }
}

extension String {
    /// Removes control characters (escape sequences included) so text read
    /// from session files cannot move the cursor or recolour the terminal.
    var terminalSafe: String {
        String(map { $0 == "\t" ? " " : ($0.isControlCharacter ? " " : $0) })
    }

    /// Clips or pads to an exact number of characters.
    func fitted(to width: Int) -> String {
        guard width > 0 else { return "" }
        if count > width { return String(prefix(max(0, width - 1))) + "…" }
        return self + String(repeating: " ", count: width - count)
    }

    /// Breaks text into lines no wider than `width`, preferring spaces.
    func wrapped(to width: Int) -> [String] {
        let width = max(10, width)
        var lines: [String] = []
        for rawLine in split(separator: "\n", omittingEmptySubsequences: false) {
            var line = String(rawLine).terminalSafe
            if line.isEmpty { lines.append(""); continue }
            while line.count > width {
                let head = line.prefix(width)
                let cut = head.lastIndex(of: " ").map { line.distance(from: line.startIndex, to: $0) } ?? width
                let breakAt = cut > width / 3 ? cut : width
                lines.append(String(line.prefix(breakAt)))
                line = String(line.dropFirst(breakAt)).drop(while: { $0 == " " }).description
            }
            lines.append(line)
        }
        return lines
    }
}
