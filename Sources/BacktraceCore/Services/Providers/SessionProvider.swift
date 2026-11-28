import Foundation

package protocol SessionProvider {
    var assistant: AssistantKind { get }
    func sessions() throws -> [AssistantSession]
}

package enum FileMetadata {
    package static func values(for url: URL) -> (modified: Date, size: Int64) {
        let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
        return (
            values?.contentModificationDate ?? .distantPast,
            Int64(values?.fileSize ?? 0)
        )
    }

    package static func files(
        below root: URL,
        extensions: Set<String>,
        excludingPathComponents: Set<String> = []
    ) -> [URL] {
        guard FileManager.default.fileExists(atPath: root.path) else { return [] }
        let keys: [URLResourceKey] = [.isRegularFileKey, .isDirectoryKey, .isHiddenKey]
        guard let enumerator = FileManager.default.enumerator(
            at: root,
            includingPropertiesForKeys: keys,
            options: [.skipsHiddenFiles, .skipsPackageDescendants],
            errorHandler: { _, _ in true }
        ) else { return [] }

        var result: [URL] = []
        for case let url as URL in enumerator {
            if Task.isCancelled { break }
            if !excludingPathComponents.isDisjoint(with: Set(url.pathComponents)) {
                if (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
                    enumerator.skipDescendants()
                }
                continue
            }
            guard extensions.contains(url.pathExtension.lowercased()) else { continue }
            if (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true {
                result.append(url)
            }
        }
        return result
    }
}

package enum SessionText {
    package static func firstPrompt(in objects: [[String: Any]], assistant: AssistantKind) -> String? {
        for object in objects {
            if let value = messageText(from: object, assistant: assistant, requestedRole: .user),
               value.isUsefulPrompt {
                return value.compactWhitespace
            }
        }
        return nil
    }

    package static func messageText(
        from object: [String: Any],
        assistant: AssistantKind,
        requestedRole: TranscriptRole? = nil
    ) -> String? {
        switch assistant {
        case .codex:
            guard let payload = object["payload"] as? [String: Any] else { return nil }
            let payloadType = payload["type"] as? String
            let role: TranscriptRole?
            switch payloadType {
            case "user_message": role = .user
            case "agent_message": role = .assistant
            default: role = nil
            }
            guard let role, requestedRole == nil || requestedRole == role else { return nil }
            return JSONValue.string(payload, keys: ["message", "text"])

        case .claude:
            guard object["isMeta"] as? Bool != true else { return nil }
            let type = object["type"] as? String
            let role: TranscriptRole? = type == "user" ? .user : (type == "assistant" ? .assistant : nil)
            guard let role, requestedRole == nil || requestedRole == role,
                  let message = object["message"] as? [String: Any] else { return nil }
            return JSONValue.textContent(message["content"])

        case .grok, .openCode:
            let explicitRole = JSONValue.string(object, keys: ["role", "type"])
            let role: TranscriptRole?
            switch explicitRole {
            case "user", "user_message", "human": role = .user
            case "assistant", "agent", "agent_message": role = .assistant
            case "tool", "tool_result", "tool_use": role = .tool
            case "system": role = .system
            default: role = nil
            }
            guard let role, requestedRole == nil || requestedRole == role else { return nil }
            if let message = object["message"] as? [String: Any] {
                return JSONValue.textContent(message["content"])
                    ?? JSONValue.string(message, keys: ["text", "message"])
            }
            return JSONValue.textContent(object["content"])
                ?? JSONValue.string(object, keys: ["text", "message", "prompt"])
        }
    }
}

package enum Parallel {
    /// `compactMap` spread across all cores, keeping the input order. Session
    /// files are independent, and parsing thousands of them is CPU-bound.
    package static func compactMap<Input, Output>(
        _ inputs: [Input],
        _ transform: (Input) -> Output?
    ) -> [Output] {
        guard inputs.count > 1 else { return inputs.compactMap(transform) }
        var results = [Output?](repeating: nil, count: inputs.count)
        results.withUnsafeMutableBufferPointer { buffer in
            nonisolated(unsafe) let slots = buffer
            withoutActuallyEscaping(transform) { transform in
                nonisolated(unsafe) let work = transform
                nonisolated(unsafe) let items = inputs
                DispatchQueue.concurrentPerform(iterations: inputs.count) { index in
                    slots[index] = work(items[index])
                }
            }
        }
        return results.compactMap { $0 }
    }
}

extension Array {
    package func parallelCompactMap<Output>(_ transform: (Element) -> Output?) -> [Output] {
        Parallel.compactMap(self, transform)
    }
}
