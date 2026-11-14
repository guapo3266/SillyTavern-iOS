import Foundation

// Inclusion groups used as category labels.
//
// In SillyTavern (and here, `WorldInfoScanner.filterByInclusionGroups`) only
// one entry of an inclusion group enters the prompt per scan. Some shared
// lorebooks fill `group` with a category instead ("characters", "lore",
// "setting"), and then most of their lore never reaches the model. The app
// keeps SillyTavern's behavior and only points those groups out.
extension WorldInfoBook {
    /// The inclusion groups of an entry, split the way SillyTavern does
    /// (`group.split(/,\s*/)`), trimmed and without empty names.
    public static func inclusionGroups(of entry: WorldInfoEditableEntry) -> [String] {
        entry.group
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    /// Groups that look like category labels rather than sets of alternatives.
    ///
    /// A group is flagged when two or more enabled entries share it, none of
    /// them asks for priority or group scoring or has a weight other than the
    /// default 100 (deliberate uses: SillyTavern's own inclusion-group example
    /// weighs entries with different keys), and either one of them is constant
    /// (a constant entry that can lose to a sibling is never what the author
    /// wants) or their keys have nothing in common (alternatives for the same
    /// moment share a trigger; categories don't).
    public var categoryLikeGroups: Set<String> {
        Self.categoryLikeGroups(in: entries)
    }

    /// `categoryLikeGroups` for entries already decoded (`entries` decodes the
    /// whole book each time).
    public static func categoryLikeGroups(in entries: [WorldInfoEditableEntry]) -> Set<String> {
        var members: [String: [WorldInfoEditableEntry]] = [:]
        for entry in entries where !entry.disable {
            for group in Self.inclusionGroups(of: entry) {
                members[group, default: []].append(entry)
            }
        }
        var flagged = Set<String>()
        for (group, list) in members where list.count >= 2 {
            if list.contains(where: { $0.groupOverride || $0.useGroupScoring == true || $0.groupWeight != 100 }) {
                continue
            }
            if list.contains(where: \.constant) {
                flagged.insert(group)
                continue
            }
            let keySets = list.map { entry in
                Set(entry.key.map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }.filter { !$0.isEmpty })
            }
            let shared = keySets.dropFirst().reduce(keySets[0]) { $0.intersection($1) }
            if shared.isEmpty {
                flagged.insert(group)
            }
        }
        return flagged
    }

    /// UIDs of the entries that belong to a category-like group.
    public var entriesInCategoryLikeGroups: Set<Int> {
        let decoded = entries
        return Self.entryUIDs(in: decoded, groups: Self.categoryLikeGroups(in: decoded))
    }

    /// UIDs of the entries that belong to any of `groups`.
    public static func entryUIDs(in entries: [WorldInfoEditableEntry], groups: Set<String>) -> Set<Int> {
        guard !groups.isEmpty else { return [] }
        return Set(entries.filter { entry in
            inclusionGroups(of: entry).contains(where: groups.contains)
        }.map(\.uid))
    }

    /// Takes every entry out of its category-like groups and keeps its other
    /// groups. Returns how many entries changed.
    @discardableResult
    public mutating func removeCategoryLikeGroups() -> Int {
        let decoded = entries
        let flagged = Self.categoryLikeGroups(in: decoded)
        guard !flagged.isEmpty else { return 0 }
        var changed = 0
        for var entry in decoded {
            let groups = Self.inclusionGroups(of: entry)
            let kept = groups.filter { !flagged.contains($0) }
            guard kept.count != groups.count else { continue }
            entry.group = kept.joined(separator: ",")
            if updateEntry(entry) {
                changed += 1
            }
        }
        return changed
    }
}
