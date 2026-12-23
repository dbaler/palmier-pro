import Foundation

/// Finds saved JSON this build would lose on write: missing keys, shortened arrays and changed values.
enum DroppedFieldScan {
    static func keyPaths(original: Data, reencoded: Data) throws -> [String] {
        var before = try JSONSerialization.jsonObject(with: original)
        let after = try JSONSerialization.jsonObject(with: reencoded)
        // Legacy project.json stored a bare Timeline that decodes into a one-timeline project.
        if let object = before as? [String: Any], object["timelines"] == nil,
           let timelines = (after as? [String: Any])?["timelines"] as? [Any], timelines.count == 1 {
            before = ["timelines": [object]]
        }
        var losses: Set<String> = []
        compare(before, after, path: "", into: &losses)
        return losses.sorted()
    }

    private static let legacyKeyReplacements = ["x": "centerX", "y": "centerY"]

    private static func compare(_ before: Any, _ after: Any, path: String, into losses: inout Set<String>) {
        if before is NSNull { return }
        if let object = before as? [String: Any] {
            guard let rewritten = after as? [String: Any] else { losses.insert(path); return }
            for (key, child) in object where !(child is NSNull) {
                let childPath = path.isEmpty ? key : "\(path).\(key)"
                guard let match = rewritten[key] else {
                    if let replacement = legacyKeyReplacements[key], object[replacement] == nil, rewritten[replacement] != nil {
                        continue
                    }
                    losses.insert(childPath)
                    continue
                }
                compare(child, match, path: childPath, into: &losses)
            }
        } else if let array = before as? [Any] {
            guard let rewritten = after as? [Any] else { losses.insert(path); return }
            if rewritten.count < array.count { losses.insert(path + "[]") }
            for (child, match) in zip(array, rewritten) {
                compare(child, match, path: path + "[]", into: &losses)
            }
        } else if !sameScalar(before, after) {
            losses.insert(path)
        }
    }

    private static func sameScalar(_ before: Any, _ after: Any) -> Bool {
        if let lhs = before as? String { return lhs == (after as? String) }
        guard let lhs = before as? NSNumber, let rhs = after as? NSNumber else { return false }
        let lhsIsBool = CFGetTypeID(lhs) == CFBooleanGetTypeID()
        let rhsIsBool = CFGetTypeID(rhs) == CFBooleanGetTypeID()
        guard lhsIsBool == rhsIsBool else { return false }
        if lhsIsBool { return lhs.boolValue == rhs.boolValue }
        let a = lhs.doubleValue, b = rhs.doubleValue
        return abs(a - b) <= 1e-4 * max(1, abs(a))
    }
}

enum ProtectedCloseChoice: Equatable, Sendable {
    case saveAs(URL)
    case discard
    case cancel
}

struct ProtectedProjectError: LocalizedError, Sendable {
    let droppedFields: [String]
    let errorDescription: String?
    let recoverySuggestion: String?

    @MainActor
    init(droppedFields: [String]) {
        self.droppedFields = droppedFields
        errorDescription = L10n.string("This project was saved by a newer version of Palmier Pro, so it can't be changed here.")
        recoverySuggestion = L10n.string("Choose File > Save As to keep editing in a copy. The original stays untouched.")
    }
}
