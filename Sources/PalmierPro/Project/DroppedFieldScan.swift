import Foundation

/// Finds saved JSON keys this build would not write back, such as fields from a newer Palmier Pro.
enum DroppedFieldScan {
    static func keyPaths(original: Data, reencoded: Data) throws -> [String] {
        var before: Set<String> = []
        var after: Set<String> = []
        collect(try JSONSerialization.jsonObject(with: original), path: "", into: &before)
        collect(try JSONSerialization.jsonObject(with: reencoded), path: "", into: &after)
        let dropped = before.subtracting(after)
        // Report only the outermost dropped key, not every field beneath it.
        return dropped.filter { path in !dropped.contains { path.hasPrefix($0 + ".") || path.hasPrefix($0 + "[]") } }.sorted()
    }

    private static func collect(_ value: Any, path: String, into paths: inout Set<String>) {
        if let object = value as? [String: Any] {
            for (key, child) in object where !(child is NSNull) {
                let childPath = path.isEmpty ? key : "\(path).\(key)"
                paths.insert(childPath)
                collect(child, path: childPath, into: &paths)
            }
        } else if let array = value as? [Any] {
            for child in array { collect(child, path: path + "[]", into: &paths) }
        }
    }
}

/// Refusal to overwrite a project that holds fields this build would drop.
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
