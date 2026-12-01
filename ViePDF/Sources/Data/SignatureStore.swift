import Foundation

/// Kho chữ ký điện tử cục bộ (nét vẽ chuẩn hóa, JSON trong Application Support).
@MainActor
@Observable
final class SignatureStore {
    private(set) var items: [SavedSignature] = []

    private var storeURL: URL {
        LibraryStore.supportDirectory.appendingPathComponent("signatures.json")
    }

    init() {
        load()
    }

    func load() {
        guard let data = try? Data(contentsOf: storeURL),
              let decoded = try? JSONDecoder().decode([SavedSignature].self, from: data)
        else { return }
        items = decoded.sorted { $0.createdAt > $1.createdAt }
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(items) {
            try? data.write(to: storeURL, options: [.atomic])
        }
    }

    func add(name: String, strokes: [[UnitPoint]], lineWidth: Double) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        items.insert(
            SavedSignature(
                name: trimmed.isEmpty ? L("Chữ ký %@" , String(describing: items.count + 1)) : trimmed,
                strokes: strokes,
                lineWidth: lineWidth
            ),
            at: 0
        )
        persist()
    }

    func remove(id: UUID) {
        items.removeAll { $0.id == id }
        persist()
    }
}
