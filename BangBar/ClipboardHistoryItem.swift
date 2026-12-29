import Foundation

nonisolated enum ClipboardItemKind: String, Codable {
    case text
    case image
}

nonisolated struct ClipboardHistoryItem: Identifiable, Codable, Equatable {
    let id: UUID
    let kind: ClipboardItemKind
    let payload: String
    let contentHash: String
    let byteCount: Int
    let createdAt: Date
    let groupID: UUID?
    var isPinned: Bool

    private enum CodingKeys: String, CodingKey {
        case id, kind, payload, contentHash, byteCount, createdAt, groupID, isPinned
    }

    init(
        id: UUID,
        kind: ClipboardItemKind,
        payload: String,
        contentHash: String,
        byteCount: Int,
        createdAt: Date,
        groupID: UUID?,
        isPinned: Bool = false
    ) {
        self.id = id
        self.kind = kind
        self.payload = payload
        self.contentHash = contentHash
        self.byteCount = byteCount
        self.createdAt = createdAt
        self.groupID = groupID
        self.isPinned = isPinned
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        kind = try container.decode(ClipboardItemKind.self, forKey: .kind)
        payload = try container.decode(String.self, forKey: .payload)
        contentHash = try container.decode(String.self, forKey: .contentHash)
        byteCount = try container.decode(Int.self, forKey: .byteCount)
        createdAt = try container.decode(Date.self, forKey: .createdAt)
        groupID = try container.decodeIfPresent(UUID.self, forKey: .groupID)
        isPinned = try container.decodeIfPresent(Bool.self, forKey: .isPinned) ?? false
    }

    var text: String? {
        kind == .text ? payload : nil
    }

    var imageFileName: String? {
        kind == .image ? payload : nil
    }
}

nonisolated struct ClipboardImageGroup: Identifiable, Codable, Equatable {
    let id: UUID
    var name: String
    let createdAt: Date
    var isPinned: Bool

    private enum CodingKeys: String, CodingKey {
        case id, name, createdAt, isPinned
    }

    init(id: UUID, name: String, createdAt: Date, isPinned: Bool = false) {
        self.id = id
        self.name = name
        self.createdAt = createdAt
        self.isPinned = isPinned
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        createdAt = try container.decode(Date.self, forKey: .createdAt)
        isPinned = try container.decodeIfPresent(Bool.self, forKey: .isPinned) ?? false
    }
}
