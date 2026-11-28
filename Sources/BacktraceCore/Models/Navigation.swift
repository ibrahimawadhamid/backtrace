import Foundation

package enum SidebarSelection: Hashable, Sendable {
    case all
    case assistant(AssistantKind)
    case tag(UUID)
    case trackedFolder(String)
    case claudeConfigDirectory(String)
}

package struct TrackedFolder: Codable, Identifiable, Hashable, Sendable {
    package let id: UUID
    package let path: String

    package init(id: UUID = UUID(), path: String) {
        self.id = id
        self.path = path
    }

    package var name: String {
        URL(fileURLWithPath: path).lastPathComponent
    }
}
