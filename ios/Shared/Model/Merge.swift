import Foundation
import MatKit

/// The merge per field (MatDoDesktop `docs/CONCEPT.md` › Conflicts), as MatDo's domain package does it (`MatDo.Domain` `TaskRules.Merge`, the shared cases
/// `taskrules.json`, `DomainFixtureTests`): when a save meets a newer version, what this save changed against its base wins, every other field comes from
/// the newer version; a missing value, null and an empty list are the same. Comments, check-offs and attachments are merged by their ids, entry by entry the same way.
/// The bookkeeping (`revision`, `updatedAt`, `updatedBy`) is set by the caller.
enum Merge {
    static let bookkeeping: Set<String> = ["revision", "updatedAt", "updatedBy"]
    static let byID: Set<String> = ["comments", "completions", "attachments"]

    /// - Parameters:
    ///   - base: the version this device loaded (nil: none – everything of `mine` counts as changed).
    ///   - mine: the version this device saves.
    ///   - theirs: the newer version that is there.
    static func merge(base: [String: JSONValue]?, mine: [String: JSONValue], theirs: [String: JSONValue]) -> [String: JSONValue] {
        var result = theirs
        let keys = Set(mine.keys).union(base.map { Array($0.keys) } ?? [])
        for key in keys where !bookkeeping.contains(key) {
            if byID.contains(key) {
                result[key] = .array(mergeList(base: base?[key]?.array, mine: mine[key]?.array ?? [], theirs: theirs[key]?.array ?? [], key: key))
                continue
            }

            let mineValue = mine[key] ?? .null
            if base == nil || !same(mineValue, base?[key]) {
                result[key] = mineValue
            }
        }

        return result
    }

    /// A list of things with ids: the entries of both, without what one side removed (in the base, not on that side); an entry both have is mine only
    /// when I changed it. Check-offs newest first (at most 100), comments and attachments oldest first; the id decides between equal moments. Entries without an id go.
    static func mergeList(base: [JSONValue]?, mine: [JSONValue], theirs: [JSONValue], key: String) -> [JSONValue] {
        func id(_ value: JSONValue) -> String? { value["id"]?.text }
        func byID(_ list: [JSONValue]) -> [String: JSONValue] {
            var out: [String: JSONValue] = [:]
            for item in list {
                if let itemID = id(item), out[itemID] == nil {
                    out[itemID] = item
                }
            }
            return out
        }

        let baseByID = byID(base ?? [])
        let mineByID = byID(mine)
        let theirByID = byID(theirs)
        var result: [(id: String, item: JSONValue)] = []
        var seen: Set<String> = []
        for item in mine + theirs {
            guard let itemID = id(item), seen.insert(itemID).inserted else {
                continue
            }

            if baseByID[itemID] != nil && (mineByID[itemID] == nil || theirByID[itemID] == nil) {
                continue // removed by one side
            }

            if let my = mineByID[itemID], let their = theirByID[itemID] {
                result.append((itemID, baseByID[itemID].map { same($0, my) } == true ? their : my))
            } else {
                result.append((itemID, mineByID[itemID] ?? item))
            }
        }

        let stamp = key == "completions" ? "at" : "createdAt"
        result.sort { a, b in
            let x = a.item[stamp]?.string.flatMap(ISODate.parse) ?? .distantPast
            let y = b.item[stamp]?.string.flatMap(ISODate.parse) ?? .distantPast
            if x != y {
                return key == "completions" ? x > y : x < y
            }
            return a.id.utf8.lexicographicallyPrecedes(b.id.utf8)
        }

        let items = result.map(\.item)
        return key == "completions" ? Array(items.prefix(100)) : items
    }

    /// The same value: equal JSON, where a missing value, null and an empty list are the same.
    static func same(_ a: JSONValue?, _ b: JSONValue?) -> Bool {
        func empty(_ value: JSONValue?) -> Bool { value == nil || value?.isNull == true || value?.array?.isEmpty == true }
        if empty(a) && empty(b) {
            return true
        }

        return a == b
    }

    /// The same content (the bookkeeping left out; a missing value, null and an empty list are the same).
    static func sameContent(_ a: [String: JSONValue], _ b: [String: JSONValue]) -> Bool {
        Set(a.keys).union(b.keys).subtracting(bookkeeping).allSatisfy { same(a[$0], b[$0]) }
    }
}
