import Foundation

package enum TagColor: String, CaseIterable, Codable, Hashable, Identifiable, Sendable {
    case blue
    case indigo
    case purple
    case pink
    case orange
    case green
    case teal

    package var id: String { rawValue }

    package var displayName: String {
        rawValue.capitalized
    }
}

package struct SessionTag: Codable, Identifiable, Hashable, Sendable {
    package let id: UUID
    package let name: String
    package let color: TagColor

    package init(id: UUID = UUID(), name: String, color: TagColor) {
        self.id = id
        self.name = name
        self.color = color
    }
}
