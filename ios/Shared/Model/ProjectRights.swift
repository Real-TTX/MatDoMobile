import Foundation
import MatKit

extension DoProject {
    /// Whether the person may change the project itself. In a team only its owner and the owners of the team may; every member works on its tasks and sections. A
    /// MatDo that does not say it yet, and a list on this iPhone: yes.
    var canManage: Bool { fields["canManage"]?.bool ?? true }

    /// What can be done with the project as a whole.
    enum Offer: CaseIterable {
        case edit, favorite, archive, delete
    }

    /// What the menus of a project offer: nothing that MatDo would refuse. The inbox stays as it is, and a project of a newer version of the app is only shown.
    /// The team, the sections and the layout are everybody's.
    var offers: Set<Offer> {
        guard !isInbox, canManage else { return [] }
        return isReadOnly ? [.delete] : Set(Offer.allCases)
    }

    /// The fields of an editor that differ from the project as it was when the editor opened. Only those are sent: the others may have been changed elsewhere since.
    func changes(name: String, color: String, favorite: Bool, archived: Bool, parentID: String?, team: (id: String, name: String?)?) -> [String: JSONValue] {
        var changes: [String: JSONValue] = [:]
        if self.name != name { changes["name"] = .string(name) }
        if self.color != color { changes["color"] = .string(color) }
        if isFavorite != favorite { changes["isFavorite"] = .bool(favorite) }
        if isArchived != archived { changes["isArchived"] = .bool(archived) }
        if parentId != parentID { changes["parentId"] = .optional(parentID) }
        if teamId != team?.id {
            changes["teamId"] = .optional(team?.id)
            changes["teamName"] = .optional(team?.name)
        }

        return changes
    }
}

extension DoLabel {
    /// The fields of an editor that differ from the label as it was when the editor opened.
    func changes(name: String, color: String, favorite: Bool) -> [String: JSONValue] {
        var changes: [String: JSONValue] = [:]
        if self.name != name { changes["name"] = .string(name) }
        if self.color != color { changes["color"] = .string(color) }
        if isFavorite != favorite { changes["isFavorite"] = .bool(favorite) }
        return changes
    }
}
