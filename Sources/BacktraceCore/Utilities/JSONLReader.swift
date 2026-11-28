import Foundation

package enum JSONLReader {
    package static func sampledObjects(
        at url: URL,
        prefixBytes: Int = 98_304,
        suffixBytes: Int = 65_536
    ) throws -> [[String: Any]] {
        // Read only the two slices that get parsed. Transcripts run to
        // hundreds of megabytes, and memory mapping is not guaranteed to be
        // lazy (Foundation on Linux reads the whole file).
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let size = Int(try handle.seekToEnd())
        guard size > 0 else { return [] }
        try handle.seek(toOffset: 0)

        if size <= prefixBytes + suffixBytes {
            return objects(in: try handle.readToEnd() ?? Data())
        }

        let prefix = try handle.read(upToCount: prefixBytes) ?? Data()
        var result = objects(in: prefix, dropIncompleteLastLine: true)
        let suffixStart = max(prefixBytes, size - suffixBytes)
        try handle.seek(toOffset: UInt64(suffixStart))
        let tail = try handle.readToEnd() ?? Data()
        // Skip the partial line the suffix starts in.
        if let newline = tail.firstIndex(of: 0x0A), newline < tail.endIndex {
            result.append(contentsOf: objects(in: Data(tail[tail.index(after: newline)...])))
        }
        return result
    }

    package static func objects(
        at url: URL,
        until shouldStop: ([String: Any], Int) -> Bool = { _, _ in false }
    ) throws -> ([[String: Any]], Bool) {
        try Task.checkCancellation()
        let data = try Data(contentsOf: url, options: [.mappedIfSafe])
        try Task.checkCancellation()
        var values: [[String: Any]] = []
        var lineStart = data.startIndex
        var lineNumber = 0

        while lineStart < data.endIndex {
            try Task.checkCancellation()
            let lineEnd = data[lineStart...].firstIndex(of: 0x0A) ?? data.endIndex
            if lineEnd > lineStart {
                let line = Data(data[lineStart..<lineEnd])
                if let object = JSONValue.object(from: line) {
                    values.append(object)
                    if shouldStop(object, lineNumber) {
                        return (values, lineEnd < data.endIndex)
                    }
                }
            }
            lineNumber += 1
            if lineEnd == data.endIndex { break }
            lineStart = data.index(after: lineEnd)
        }
        return (values, false)
    }

    private static func objects(in data: Data, dropIncompleteLastLine: Bool = false) -> [[String: Any]] {
        var working = data
        if dropIncompleteLastLine,
           let lastNewline = working.lastIndex(of: 0x0A),
           lastNewline < working.endIndex {
            working = Data(working[..<lastNewline])
        }

        return working.split(separator: 0x0A).compactMap { line in
            JSONValue.object(from: Data(line))
        }
    }
}
