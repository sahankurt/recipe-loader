import Foundation
import RecipeCore

/// The user's own recipes, kept in one file on this Mac.
enum CustomRecipeStore {
    static var file: URL {
        URL.applicationSupportDirectory.appending(path: "Recipe Loader/My Recipes.json")
    }

    static func load() throws -> [Recipe] {
        guard FileManager.default.fileExists(atPath: file.path) else { return [] }
        do {
            return try JSONDecoder().decode([Recipe].self, from: Data(contentsOf: file))
        } catch {
            // Set the file that couldn't be read aside under its own name, so a later save can't overwrite it.
            let aside = file.deletingPathExtension().appendingPathExtension("unreadable-\(Int(Date().timeIntervalSince1970)).json")
            try FileManager.default.moveItem(at: file, to: aside)
            throw error
        }
    }

    static func save(_ recipes: [Recipe]) throws {
        // If a file is there that can't be read (and couldn't be set aside), leave it alone.
        if FileManager.default.fileExists(atPath: file.path) { _ = try JSONDecoder().decode([Recipe].self, from: Data(contentsOf: file)) }
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(recipes).write(to: file, options: .atomic)
    }
}
