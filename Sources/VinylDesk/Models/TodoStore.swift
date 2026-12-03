import Foundation
import Observation

public struct TodoItem: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public var title: String
    public var isCompleted: Bool
    public let createdAt: Date
    public var completedAt: Date?

    public init(
        id: UUID = UUID(),
        title: String,
        isCompleted: Bool = false,
        createdAt: Date = Date(),
        completedAt: Date? = nil
    ) {
        self.id = id
        self.title = title
        self.isCompleted = isCompleted
        self.createdAt = createdAt
        self.completedAt = completedAt
    }
}

@MainActor
@Observable
public final class TodoStore {
    public private(set) var items: [TodoItem] = []

    /// Current draft text inside the Dynamic Island quick-add input.
    public var draftText: String = ""

    /// Whether the Dynamic Island Todo text field currently holds keyboard/IME focus.
    public var isEditingInput: Bool = false

    /// Incremented when the user summons the Dynamic Island input from the menu bar.
    public var summonToken: Int = 0
    public var isSummoned: Bool = false

    private let storageURL: URL

    public init(storageURL: URL? = nil) {
        if let storageURL {
            self.storageURL = storageURL
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support", isDirectory: true)
            let dir = appSupport.appendingPathComponent("VinylDesk", isDirectory: true)
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            self.storageURL = dir.appendingPathComponent("todos.json")
        }
        load()
    }

    public var incompleteItems: [TodoItem] {
        items.filter { !$0.isCompleted }
    }

    public var completedItems: [TodoItem] {
        items.filter { $0.isCompleted }
    }

    /// Incomplete tasks first (newest on top), followed by completed tasks so checking off feels smooth.
    public var displayItems: [TodoItem] {
        incompleteItems + completedItems
    }

    public var incompleteCount: Int {
        items.reduce(0) { $0 + ($1.isCompleted ? 0 : 1) }
    }

    public var completedCount: Int {
        items.reduce(0) { $0 + ($1.isCompleted ? 1 : 0) }
    }

    public var hasUnsavedDraft: Bool {
        !draftText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    @discardableResult
    public func add(_ rawTitle: String) -> Bool {
        let trimmed = rawTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        let newItem = TodoItem(title: trimmed)
        items.insert(newItem, at: 0)
        isSummoned = false
        save()
        return true
    }

    public func submitDraft() {
        if add(draftText) {
            draftText = ""
        }
    }

    public func toggle(_ id: UUID) {
        guard let idx = items.firstIndex(where: { $0.id == id }) else { return }
        items[idx].isCompleted.toggle()
        items[idx].completedAt = items[idx].isCompleted ? Date() : nil
        save()
    }

    public func delete(_ id: UUID) {
        items.removeAll { $0.id == id }
        save()
    }

    public func clearCompleted() {
        items.removeAll { $0.isCompleted }
        save()
    }

    public func summonInput() {
        isSummoned = true
        summonToken &+= 1
    }

    private func load() {
        guard let data = try? Data(contentsOf: storageURL),
              let decoded = try? JSONDecoder().decode([TodoItem].self, from: data) else {
            return
        }
        items = decoded
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(items) else { return }
        try? data.write(to: storageURL, options: .atomic)
    }
}
