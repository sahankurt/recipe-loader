import XCTest
@testable import RecipeCore

/// Runs the Fuji X Weekly reader over real pages saved on disk, so reader changes can be checked without
/// fetching anything. Set FXW_PAGES_DIR to a folder holding `list.tsv` (name, URL) and 01.html, 02.html, …
/// Skipped when the variable isn't set.
final class SavedPagesTests: XCTestCase {
    func test_savedPages_reportWhichParse() throws {
        guard let folder = ProcessInfo.processInfo.environment["FXW_PAGES_DIR"] else { throw XCTSkip("FXW_PAGES_DIR not set") }
        let names = try String(contentsOfFile: folder + "/list.tsv", encoding: .utf8)
            .split(separator: "\n").map { String($0.split(separator: "\t")[0]) }
        var parsed = 0
        for (index, name) in names.enumerated() {
            let html = try String(contentsOfFile: String(format: "%@/%02d.html", folder, index + 1), encoding: .utf8)
            do {
                let (settings, _) = try FujiXWeeklySource.parseSettings(fromPostText: try FujiXWeeklySource.postText(fromHTML: html))
                parsed += 1
                print("PAGE OK   \(name) -> \(settings.film.rawValue)")
            } catch {
                print("PAGE FAIL \(name): \(error.localizedDescription)")
                for line in Self.settingLines(in: html) { print("        | \(line)") }
            }
        }
        print("PAGES \(parsed) of \(names.count) parse")
    }

    /// The lines from the first recognised setting to the last, for reading what a page actually says.
    private static func settingLines(in html: String) -> [String] {
        guard let text = try? FujiXWeeklySource.postText(fromHTML: html) else { return [] }
        let lines = text.split(separator: "\n").map(String.init)
        let known = lines.indices.filter { index in
            guard let colon = lines[index].firstIndex(of: ":") else { return false }
            let label = String(lines[index][..<colon])
            return label.count <= FujiXWeeklySource.maxLabelLength
                && FujiXWeeklySource.labels[SettingRules.key(SettingRules.splitRemark(label)?.value ?? label)] != nil
        }
        guard let first = known.first, let last = known.last else { return [] }
        return lines[max(first - 1, 0)...last].map { String($0.prefix(150)) }
    }
}
