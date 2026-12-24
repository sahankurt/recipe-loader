import Foundation

/// Fuji X Weekly's recipe posts. `list()` reads only the two sensor index pages; each `details`
/// call reads one post. robots.txt is checked before every fetch.
public struct FujiXWeeklySource: RecipeSource {
    public let origin = RecipeOrigin.fujiXWeekly

    static let host = "fujixweekly.com"
    static let idPrefix = "fxw:"
    /// The generations an X-T30 III can use: its own (V) first, then the older IV recipes.
    static let indexPages = [
        (sensor: "X-Trans V", url: "https://fujixweekly.com/fujifilm-x-trans-v-recipes/"),
        (sensor: "X-Trans IV", url: "https://fujixweekly.com/fujifilm-x-trans-iv-recipes/"),
    ]
    /// On the X-Trans IV page, recipes after this heading were written for the two oldest bodies.
    static let legacySectionMarker = "for X-T3 &amp; X-T30:"
    static let legacySectionSuffix = " (X-T3 & X-T30)"
    static let contentStartMarker = "class=\"entry-content"
    static let contentEndMarkers = ["<div class=\"sharedaddy", "id=\"jp-post-flair\"", "</article>"]

    private let http: HTTP
    private let robots = RobotsCache()

    public init(session: URLSession = .shared) {
        http = HTTP(session: session)
    }

    public func list() async throws -> [Recipe] {
        var entries: [Recipe] = []
        for page in Self.indexPages {
            guard let url = URL(string: page.url) else { throw URLError(.badURL) }
            entries += Self.parseIndex(html: try await fetch(url), sensor: page.sensor)
        }
        return Self.merged(entries)
    }

    public func details(for recipe: Recipe) async throws -> Recipe {
        guard recipe.origin == .fujiXWeekly, let url = recipe.pageURL, url.host == Self.host else {
            throw RecipeSourceError.unparseable(field: "recipe link")
        }
        let text = try Self.postText(fromHTML: try await fetch(url))
        let (settings, notes) = try Self.parseSettings(fromPostText: text)
        // When the post itself gave a value for this camera's generation, the general advice would contradict it.
        let alreadyChosen = notes.contains { $0.localizedCaseInsensitiveContains("X-Trans V") }
        return recipe.replacing(settings: settings, notes: notes + (alreadyChosen ? [] : Self.sensorAdvice(for: recipe, settings: settings)))
    }

    private func fetch(_ url: URL) async throws -> String {
        guard try await robots.rules(using: http).allows(path: url.path) else {
            throw RecipeSourceError.blockedByRobots
        }
        return String(decoding: try await http.get(url, accept: "text/html"), as: UTF8.self)
    }

    /// The index page for X-Trans V says older recipes need this one adjustment on newer cameras.
    /// It is passed on as a note; the settings themselves are left exactly as published.
    static func sensorAdvice(for recipe: Recipe, settings: RecipeSettings) -> [String] {
        let affectedFilms: Set<FilmSimulation> = [.classicChrome, .classicNeg, .eterna, .eternaBleachBypass]
        guard let sensor = recipe.sensor, sensor.contains("X-Trans IV"), !sensor.contains("X-Trans V"),
              affectedFilms.contains(settings.film), settings.colorChromeBlue != .off
        else { return [] }
        return ["Written for X-Trans IV. On X-Trans V cameras the author advises lowering Color Chrome FX Blue by one step for this film simulation."]
    }
}

// MARK: - Index pages

extension FujiXWeeklySource {
    /// Each recipe on an index page is a "cover" block: a thumbnail with a link to the post on top.
    static func parseIndex(html: String, sensor: String) -> [Recipe] {
        let sections = contentRegion(of: html).components(separatedBy: legacySectionMarker)
        return sections.enumerated().flatMap { index, section in
            let label = index == 0 ? sensor : sensor + legacySectionSuffix
            return section.split(separator: #/<div class="wp-block-cover[ "]/#).dropFirst().flatMap {
                coverEntries(in: String($0), sensor: label)
            }
        }
    }

    private static func coverEntries(in block: String, sensor: String) -> [Recipe] {
        let cover = block.components(separatedBy: "</div></div>")[0]
        let image = cover.firstMatch(of: #/<img[^>]*?\ssrc="([^"]+)"/#)
            .flatMap { URL(string: decodeEntities(String($0.1))) }
        let links = cover.matches(of: #/(?s)<a[^>]+href="(https://fujixweekly\.com/\d{4}/\d{2}/\d{2}/([^"\/?#]+)/?)"[^>]*>(.*?)</a>/#)
        return links.compactMap { link in
            let name = plainText(String(link.3)).replacingOccurrences(of: "\n", with: " ")
            guard !name.isEmpty, let url = URL(string: String(link.1)) else { return nil }
            return Recipe(id: idPrefix + String(link.2), name: name, origin: .fujiXWeekly, pageURL: url,
                          imageURL: image, sensor: sensor)
        }
    }

    /// One entry per post. A post listed twice keeps both names and both sensor labels.
    static func merged(_ entries: [Recipe]) -> [Recipe] {
        entries.reduce(into: [Recipe]()) { result, entry in
            guard let index = result.firstIndex(where: { $0.id == entry.id }) else { return result.append(entry) }
            let existing = result[index]
            let name = existing.name.contains(entry.name) ? existing.name : joined(existing.name, entry.name)
            result[index] = existing.replacing(name: name, sensor: .some(sensorUnion(existing.sensor, entry.sensor)))
        }
    }

    private static func sensorUnion(_ existing: String?, _ added: String?) -> String? {
        guard let existing else { return added }
        guard let added, !existing.components(separatedBy: ", ").contains(added) else { return existing }
        return "\(existing), \(added)"
    }

    private static func joined(_ first: String, _ second: String) -> String {
        first.hasSuffix("&") ? "\(first) \(second)" : "\(first) / \(second)"
    }
}

// MARK: - HTML to text

extension FujiXWeeklySource {
    /// The post body as plain lines, one per paragraph or line break. No parsing of settings here.
    public static func postText(fromHTML html: String) throws -> String {
        guard html.contains(contentStartMarker) else { throw RecipeSourceError.unparseable(field: "post body") }
        return plainText(contentRegion(of: html))
    }

    private static func contentRegion(of html: String) -> Substring {
        // Start after the end of the opening tag that carries the marker.
        let tail = html.range(of: contentStartMarker).map { html[$0.upperBound...] } ?? html[...]
        let body = tail.firstIndex(of: ">").map { tail[tail.index(after: $0)...] } ?? tail
        let end = contentEndMarkers.compactMap { body.range(of: $0)?.lowerBound }.min() ?? body.endIndex
        return body[..<end]
    }

    static func plainText(_ html: some StringProtocol) -> String {
        let text = String(html)
            .replacing(#/(?is)<(script|style)\b.*?</\1>/#, with: "")
            .replacing(#/(?i)<br\s*/?>|</(?:p|li|ul|ol|div|h[1-6]|figure|figcaption|tr|blockquote)>/#, with: "\n")
            .replacing(#/<[^>]+>/#, with: "")
        return decodeEntities(text)
            .split(whereSeparator: \.isNewline)
            .map { $0.split(whereSeparator: \.isWhitespace).joined(separator: " ") }
            .filter { !$0.isEmpty }
            .joined(separator: "\n")
    }

    static func decodeEntities(_ text: String) -> String {
        let named = ["amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": " ",
                     "ndash": "–", "mdash": "—", "minus": "−", "lsquo": "‘", "rsquo": "’", "ldquo": "“", "rdquo": "”"]
        return text.replacing(#/&(?:#x([0-9a-fA-F]{1,6})|#([0-9]{1,7})|([a-zA-Z]+));/#) { match in
            let code = match.1.flatMap { UInt32($0, radix: 16) } ?? match.2.flatMap { UInt32($0) }
            if let scalar = code.flatMap({ Unicode.Scalar($0) }) { return String(Character(scalar)) }
            return match.3.flatMap { named[String($0)] } ?? String(match.0)
        }
    }
}

// MARK: - Settings parser

extension FujiXWeeklySource {
    enum Field: String {
        case film = "film simulation", dynamicRange = "dynamic range", dRangePriority = "D-range priority"
        case highlight, shadow, color, sharpness, noiseReduction = "noise reduction", clarity
        case grain = "grain effect", colorChrome = "color chrome effect", colorChromeBlue = "color chrome FX blue"
        case smoothSkin = "smooth skin effect", whiteBalance = "white balance"
        case monoColor = "monochromatic color", legacyToning = "toning", iso = "ISO", exposure = "exposure compensation"
        case imageQuality = "image quality", aspectRatio = "aspect ratio"

        /// Not part of the look: never written to the camera, only shown to the user.
        static let shownOnly: [Field] = [.iso, .exposure, .imageQuality, .aspectRatio]
    }

    /// Every label spelling seen in real posts, keyed as `SettingRules.key` writes them.
    static let labels: [String: Field] = [
        "filmsimulation": .film, "dynamicrange": .dynamicRange,
        "drangepriority": .dRangePriority, "drpriority": .dRangePriority, "dynamicrangepriority": .dRangePriority,
        "highlight": .highlight, "highlights": .highlight, "shadow": .shadow, "shadows": .shadow,
        "color": .color, "colour": .color,
        "sharpness": .sharpness, "sharpening": .sharpness, "sharpeness": .sharpness,
        "noisereduction": .noiseReduction, "highisonr": .noiseReduction, "clarity": .clarity,
        "graineffect": .grain, "grain": .grain,
        "colorchromeeffect": .colorChrome, "colorchromefx": .colorChrome,
        "colorchromeeffectblue": .colorChromeBlue, "colorchromefxblue": .colorChromeBlue,
        "smoothskineffect": .smoothSkin, "whitebalance": .whiteBalance,
        "monochromaticcolor": .monoColor, "toning": .legacyToning, "tone": .legacyToning, "bwtoning": .legacyToning,
        "iso": .iso, "exposurecompensation": .exposure, "imagequality": .imageQuality, "aspectratio": .aspectRatio,
    ]
    static let maxLabelLength = 40
    static let maxQuotedLineLength = 40
    static let severalRecipesNote = "This post holds more than one recipe. These are the settings of the first; open the original page for the others, which may suit your camera better."

    /// Turns the text of one post into settings, plus notes for the user (author remarks, values
    /// that were absent and defaulted, ISO and exposure advice). Throws rather than guess.
    public static func parseSettings(fromPostText text: String) throws -> (RecipeSettings, [String]) {
        let lines = text.split(whereSeparator: \.isNewline)
            .map { $0.replacingOccurrences(of: "\u{00A0}", with: " ").trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        var reader = BlockReader(block: try settingsBlock(in: lines))
        let raw = try rawSettings(reading: &reader)
        let (settings, defaulted) = try raw.validated()
        let advice = Field.shownOnly.compactMap { reader.block.entries[$0]?.line }
        return (settings, reader.notes + defaulted + advice)
    }

    struct Entry { let value: String; let line: String }
    struct SettingsBlock { let film: String; let entries: [Field: Entry]; var notes: [String] = [] }
    typealias LabelledLine = (index: Int, field: Field, entry: Entry)

    /// The settings list is one unbroken run of "Label: value" lines. Older posts put the film
    /// simulation, unlabelled, on the line just above it. A post may hold several lists (v1 and v2,
    /// or one per camera generation): the first is the recipe and the user is told there are more.
    static func settingsBlock(in lines: [String]) throws -> SettingsBlock {
        let runs = unbrokenRuns(in: lines)
        guard let recipe = runs.first, let first = recipe.first else {
            throw RecipeSourceError.unparseable(field: "settings list")
        }
        guard Set(recipe.map(\.field)).count == recipe.count else {
            throw RecipeSourceError.unparseable(field: "settings list (a setting appears twice; the post may hold several recipes)")
        }
        if runs.count > 1 { try checkLaterRuns(runs.dropFirst(), startLike: first.field, in: lines) }
        let entries = Dictionary(uniqueKeysWithValues: recipe.map { ($0.field, $0.entry) })
        guard let film = entries[.film]?.value ?? (first.index > 0 ? lines[first.index - 1] : nil) else {
            throw RecipeSourceError.unparseable(field: Field.film.rawValue)
        }
        return SettingsBlock(film: film, entries: entries, notes: runs.count > 1 ? [severalRecipesNote] : [])
    }

    private static func unbrokenRuns(in lines: [String]) -> [[LabelledLine]] {
        let found: [LabelledLine] = lines.enumerated().compactMap { index, line in
            labelled(line).map { (index: index, field: $0.field, entry: Entry(value: $0.value, line: line)) }
        }
        return found.reduce(into: []) { runs, item in
            if let last = runs.last?.last, last.index + 1 == item.index {
                runs[runs.count - 1].append(item)
            } else {
                runs.append([item])
            }
        }
    }

    /// Later runs are ignored only when each is plainly another whole list, i.e. opens with the same
    /// setting as the first. Anything else is the first list continuing after a line we could not
    /// read, and dropping it would silently default those settings. The lists of a multiple-exposure
    /// recipe ("Exposure 1", "Exposure 2") are one look between them, so no single one is the recipe.
    private static func checkLaterRuns(_ later: ArraySlice<[LabelledLine]>, startLike opening: Field, in lines: [String]) throws {
        if lines.contains(where: { $0.wholeMatch(of: #/(?i)exposure\s*\d+:?/#) != nil }) {
            throw RecipeSourceError.unparseable(field: "settings list (a setting appears twice; the recipe combines several exposures)")
        }
        if let fragment = later.first(where: { $0.first?.field != opening })?.first {
            let stray = lines[fragment.index - 1].prefix(maxQuotedLineLength)
            throw RecipeSourceError.unparseable(field: "settings list (unrecognised line: \(stray))")
        }
    }

    private static func labelled(_ line: String) -> (field: Field, value: String)? {
        guard let colon = line.firstIndex(of: ":"), line.distance(from: line.startIndex, to: colon) <= maxLabelLength,
              let label = SettingRules.splitRemark(String(line[..<colon])), let field = labels[SettingRules.key(label.value)]
        else { return nil }
        return (field, line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces))
    }

    /// Reads values out of a block and collects author remarks, e.g. "(DR200 in low contrast)".
    struct BlockReader {
        let block: SettingsBlock
        var notes: [String]

        init(block: SettingsBlock) { self.block = block; notes = block.notes }

        /// The value for the target camera, without a trailing bracketed remark. The whole line is
        /// kept as a note when it said more than the value returned.
        mutating func text(_ field: Field) throws -> String? {
            guard let entry = block.entries[field] else { return nil }
            guard let chosen = SettingRules.forTargetCamera(entry.value),
                  let parts = SettingRules.splitRemark(chosen), !parts.value.isEmpty
            else { throw RecipeSourceError.unparseable(field: field.rawValue) }
            if parts.remark != nil || chosen != entry.value { notes.append(entry.line) }
            return parts.value
        }

        mutating func number(_ field: Field) throws -> Double? {
            guard let text = try text(field) else { return nil }
            guard let number = FujiXWeeklySource.number(text) else { throw RecipeSourceError.unparseable(field: field.rawValue) }
            return number
        }
    }

    /// "+2", "-1.5", "0"; a typographic minus or dash counts as minus. Nothing else.
    static func number(_ text: some StringProtocol) -> Double? {
        guard let match = String(text).wholeMatch(of: #/([+\-−–]?)(\d+(?:\.\d+)?)/#), let size = Double(match.2) else { return nil }
        return match.1.isEmpty || match.1 == "+" ? size : -size
    }

    private static func rawSettings(reading reader: inout BlockReader) throws -> RawSettings {
        var raw = RawSettings(film: reader.block.film)
        try readRange(from: &reader, into: &raw)
        raw.highlight = try reader.number(.highlight)
        raw.shadow = try reader.number(.shadow)
        raw.color = try reader.number(.color)
        raw.sharpness = try reader.number(.sharpness)
        raw.noiseReduction = try reader.number(.noiseReduction)
        raw.clarity = try reader.number(.clarity)
        raw.colorChrome = try reader.text(.colorChrome)
        raw.colorChromeBlue = try reader.text(.colorChromeBlue)
        raw.smoothSkin = try reader.text(.smoothSkin)
        try readGrain(from: &reader, into: &raw)
        try readWhiteBalance(from: &reader, into: &raw)
        try readMono(from: &reader, into: &raw)
        return raw
    }

    /// "DR400", or D-Range Priority written on the Dynamic Range line: "DR-P Strong",
    /// "D-Range Priority (DR-P) Auto". The camera has one or the other, so both at once is rejected.
    private static func readRange(from reader: inout BlockReader, into raw: inout RawSettings) throws {
        raw.dRangePriority = try reader.text(.dRangePriority)
        guard let entry = reader.block.entries[.dynamicRange], SettingRules.namesDRangePriority(entry.value) else {
            raw.dynamicRange = try reader.text(.dynamicRange)
            return
        }
        guard raw.dRangePriority == nil else { throw RecipeSourceError.unparseable(field: Field.dynamicRange.rawValue) }
        raw.dRangePriority = entry.value
    }

    /// "Strong, Large" or "Weak/Small", or just "Weak" on cameras without a grain size.
    private static func readGrain(from reader: inout BlockReader, into raw: inout RawSettings) throws {
        guard let text = try reader.text(.grain) else { return }
        let parts = text.split(omittingEmptySubsequences: false) { $0 == "," || $0 == "/" }
        guard (1...2).contains(parts.count) else { throw RecipeSourceError.unparseable(field: Field.grain.rawValue) }
        raw.grain = String(parts[0])
        raw.grainSize = parts.count == 2 ? String(parts[1]) : nil
    }

    /// "Daylight, +2 Red & -5 Blue" or "5200K, +1 Red & -6 Blue". The shift is always required.
    /// A bracketed explanation may follow the preset name or the shift; the line is then kept as a note.
    private static func readWhiteBalance(from reader: inout BlockReader, into raw: inout RawSettings) throws {
        guard let entry = reader.block.entries[.whiteBalance] else { return }
        let shape = #/(?i)([^(),]+?)\s*(\([^()]*\))?\s*,\s*([+\-−–]?\d+)\s*Red\s*(?:&|and)\s*([+\-−–]?\d+)\s*Blue\s*(\([^()]*\))?/#
        guard let match = entry.value.wholeMatch(of: shape) else {
            throw RecipeSourceError.unparseable(field: Field.whiteBalance.rawValue)
        }
        if match.2 != nil || match.5 != nil { reader.notes.append(entry.line) }
        if let kelvin = match.1.wholeMatch(of: #/(?i)(\d{4,5})\s*K/#) {
            raw.kelvin = Double(kelvin.1)
        } else {
            raw.whiteBalancePreset = String(match.1)
        }
        raw.wbShiftRed = number(match.3)
        raw.wbShiftBlue = number(match.4)
    }

    /// "WC -1 & MG -1", under either label. The single "Toning" value of the oldest cameras has no
    /// equivalent, so there anything but 0 is rejected.
    private static func readMono(from reader: inout BlockReader, into raw: inout RawSettings) throws {
        for field in [Field.legacyToning, .monoColor] {
            guard let text = try reader.text(field) else { continue }
            if field == .legacyToning, number(text) == 0 { continue }
            guard let pair = monoPair(text) else { throw RecipeSourceError.unparseable(field: field.rawValue) }
            raw.monoWarmCool = pair.warmCool
            raw.monoMagentaGreen = pair.magentaGreen
        }
    }

    /// "WC +2, MG 0", "WC +2 MG 0", "0 WC & 0 MG"; "Off" is 0 and 0.
    static func monoPair(_ text: String) -> (warmCool: Double, magentaGreen: Double)? {
        if SettingRules.key(text) == "off" { return (0, 0) }
        let shapes = [
            #/(?i)WC\s*(?<wc>[+\-−–]?\d+)\s*(?:&|,|and)?\s*MG\s*(?<mg>[+\-−–]?\d+)/#,
            #/(?i)(?<wc>[+\-−–]?\d+)\s*WC\s*(?:&|,|and)?\s*(?<mg>[+\-−–]?\d+)\s*MG/#,
        ]
        guard let match = shapes.lazy.compactMap({ text.wholeMatch(of: $0) }).first,
              let warmCool = number(match.wc), let magentaGreen = number(match.mg)
        else { return nil }
        return (warmCool, magentaGreen)
    }
}

// MARK: - robots.txt

/// The rules that apply to us (the `*` group, plus any group naming this app).
struct RobotsRules: Sendable {
    struct Rule: Sendable { let allow: Bool; let pattern: String }
    let rules: [Rule]

    static let allowAll = RobotsRules(rules: [])

    init(rules: [Rule]) { self.rules = rules }

    init(text: String, agent: String = "recipeloader") {
        var rules: [Rule] = []
        var groupApplies = false
        var readingAgents = false
        for line in text.split(whereSeparator: \.isNewline) {
            let content = line.prefix { $0 != "#" }
            guard let colon = content.firstIndex(of: ":") else { continue }
            let key = content[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            let value = content[content.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            if key == "user-agent" {
                let matches = value == "*" || (!value.isEmpty && agent.contains(value.lowercased()))
                groupApplies = readingAgents ? (groupApplies || matches) : matches
                readingAgents = true
            } else if key == "allow" || key == "disallow" {
                readingAgents = false
                if groupApplies, !value.isEmpty { rules.append(Rule(allow: key == "allow", pattern: value)) }
            }
        }
        self.rules = rules
    }

    /// Longest matching rule wins; on a tie, allow wins. No matching rule means allowed.
    func allows(path: String) -> Bool {
        let matching = rules.filter { Self.matches(pattern: $0.pattern, path: path) }
        guard let longest = matching.map(\.pattern.count).max() else { return true }
        return matching.contains { $0.pattern.count == longest && $0.allow }
    }

    private static func matches(pattern: String, path: String) -> Bool {
        let anchored = pattern.hasSuffix("$")
        let pieces = (anchored ? String(pattern.dropLast()) : pattern)
            .components(separatedBy: "*").map(NSRegularExpression.escapedPattern)
        let expression = "^" + pieces.joined(separator: ".*") + (anchored ? "$" : "")
        return path.range(of: expression, options: .regularExpression) != nil
    }
}

/// Fetches robots.txt once and remembers it.
// ponytail: cached for the life of the source; add an expiry if the app ever runs for days.
actor RobotsCache {
    private var cached: RobotsRules?
    private static let missingFileStatuses = 400..<500

    func rules(using http: HTTP) async throws -> RobotsRules {
        if let cached { return cached }
        guard let url = URL(string: "https://\(FujiXWeeklySource.host)/robots.txt") else { throw URLError(.badURL) }
        let rules: RobotsRules
        do {
            rules = RobotsRules(text: String(decoding: try await http.get(url, accept: "text/plain"), as: UTF8.self))
        } catch RecipeSourceError.http(let status) where Self.missingFileStatuses.contains(status) {
            rules = .allowAll // No robots.txt means no restrictions (RFC 9309).
        }
        cached = rules
        return rules
    }
}
