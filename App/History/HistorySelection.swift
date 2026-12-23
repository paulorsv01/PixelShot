import Foundation

/// What is selected in the history. The order counts, because pictures are joined in the order in which they were chosen.
struct HistorySelection: Equatable {
    private(set) var ids: [UUID] = []

    /// The one that the keys act on. Without a choice it is the newest.
    func current(in visible: [UUID]) -> UUID? { ids.last { visible.contains($0) } ?? visible.first }

    var hasSeveral: Bool { ids.count > 1 }

    /// The place of a capture among several, counted from 1.
    func position(of id: UUID) -> Int? { hasSeveral ? ids.firstIndex(of: id).map { $0 + 1 } : nil }

    mutating func choose(_ id: UUID?) { ids = id.map { [$0] } ?? [] }

    /// Adds one or takes it out. The one that was selected before anybody clicked belongs to the choice too.
    mutating func toggle(_ id: UUID, in visible: [UUID]) {
        if ids.isEmpty { ids = Array(visible.prefix(1)) }
        guard ids.contains(id) else { return ids.append(id) }
        if ids.count > 1 { ids.removeAll { $0 == id } }
    }

    /// Everything from the first choice up to this one.
    mutating func extend(to id: UUID, in visible: [UUID]) {
        guard let start = (ids.first ?? visible.first).flatMap(visible.firstIndex), let end = visible.firstIndex(of: id) else { return choose(id) }
        ids = start <= end ? Array(visible[start ... end]) : visible[end ... start].reversed()
    }

    mutating func keep(_ visible: [UUID]) { ids.removeAll { !visible.contains($0) } }
}
