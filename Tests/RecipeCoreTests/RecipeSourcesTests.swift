import XCTest
@testable import RecipeCore

/// Settings lists below are the short "Label: value" lines observed in real Fuji X Weekly posts
/// (December 2026), wrapped in placeholder caption lines. No author prose or photos are included.
final class ParserRecipeSourcesTests: XCTestCase {
    private func parse(_ block: String) throws -> (RecipeSettings, [String]) {
        try FujiXWeeklySource.parseSettings(fromPostText: "Placeholder caption – Somewhere\n\(block)\nPlaceholder closing line")
    }

    private func assertUnparseable(_ block: String, fieldPrefix: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertThrowsError(try parse(block), file: file, line: line) { error in
            guard case RecipeSourceError.unparseable(let field) = error else {
                return XCTFail("expected unparseable, got \(error)", file: file, line: line)
            }
            XCTAssertTrue(field.hasPrefix(fieldPrefix), "unexpected field: \(field)", file: file, line: line)
        }
    }

    func test_parseSettings_readsLabelledFilmAndNewerLabels_fromKodachrome64ForXT5() throws {
        // Arrange
        let block = """
        Film Simulation: Classic Chrome
        Grain Effect: Weak, Small
        Color Chrome Effect: Strong
        Color Chrome FX Blue: Off
        White Balance: Daylight, +2 Red & -5 Blue
        Dynamic Range: DR200
        Highlight: 0
        Shadow: +0.5
        Color: +2
        Sharpness: +1
        High ISO NR: -4
        Clarity: +3
        ISO: Auto, up to ISO 6400
        Exposure Compensation: 0 to +2/3 (typically)
        """

        // Act
        let (settings, notes) = try parse(block)

        // Assert
        XCTAssertEqual(settings.film, .classicChrome)
        XCTAssertEqual(settings.grain, .weak)
        XCTAssertEqual(settings.grainSize, .small)
        XCTAssertEqual(settings.colorChrome, .strong)
        XCTAssertEqual(settings.colorChromeBlue, .off)
        XCTAssertEqual(settings.whiteBalance, .daylight)
        XCTAssertEqual(settings.wbShiftRed, 2)
        XCTAssertEqual(settings.wbShiftBlue, -5)
        XCTAssertEqual(settings.dynamicRange, .dr200)
        XCTAssertEqual(settings.highlight, 0)
        XCTAssertEqual(settings.shadow, 0.5)
        XCTAssertEqual(settings.color, 2)
        XCTAssertEqual(settings.sharpness, 1)
        XCTAssertEqual(settings.noiseReduction, -4)
        XCTAssertEqual(settings.clarity, 3)
        XCTAssertEqual(notes, [
            "D-Range Priority not listed; using Off",
            "Smooth Skin Effect not listed; using Off",
            "ISO: Auto, up to ISO 6400",
            "Exposure Compensation: 0 to +2/3 (typically)",
        ])
    }

    func test_parseSettings_readsKelvinWhiteBalanceAndUnlabelledFilm_fromKodakPortra400v2() throws {
        let block = """
        Classic Chrome
        Dynamic Range: DR400
        Highlight: 0
        Shadow: -2
        Color: +2
        Noise Reduction: -4
        Sharpening: -2
        Clarity: -2
        Grain Effect: Strong, Small
        Color Chrome Effect: Strong
        Color Chrome Effect Blue: Weak
        White Balance: 5200K, +1 Red & -6 Blue
        ISO: Auto, up to ISO 6400
        Exposure Compensation: +1/3 to +1 (typically)
        """

        let (settings, _) = try parse(block)

        XCTAssertEqual(settings.film, .classicChrome)
        XCTAssertEqual(settings.whiteBalance, .kelvin(5200))
        XCTAssertEqual(settings.wbShiftRed, 1)
        XCTAssertEqual(settings.wbShiftBlue, -6)
        XCTAssertEqual(settings.sharpness, -2)
        XCTAssertEqual(settings.colorChromeBlue, .weak)
        XCTAssertEqual(settings.grain, .strong)
    }

    func test_parseSettings_readsMonochromeRecipeWithoutColorLine_fromKodakTriX400() throws {
        let block = """
        Acros (+Y, +R, +G)
        Dynamic Range: DR200
        Highlight: 0
        Shadow: +3
        Noise Reduction: -4
        Sharpening: +1
        Clarity: +4
        Grain Effect: Strong, Large
        Color Chrome Effect: Strong
        Color Chrome Effect Blue: Off
        White Balance: Daylight,+9 Red & -9 Blue
        ISO: ISO 1600 – 12800
        Exposure Compensation: +1/3 to +1 (typically)
        """

        let (settings, notes) = try parse(block)

        XCTAssertEqual(settings.film, .acros)
        XCTAssertEqual(settings.color, 0)
        XCTAssertEqual(settings.wbShiftRed, 9)
        XCTAssertEqual(settings.wbShiftBlue, -9)
        XCTAssertEqual(settings.grainSize, .large)
        XCTAssertEqual(settings.clarity, 4)
        XCTAssertTrue(notes.contains("Monochromatic Color not listed; using WC 0 & MG 0"))
        XCTAssertTrue(notes.contains("ISO: ISO 1600 – 12800"))
        XCTAssertFalse(notes.contains { $0.hasPrefix("Color not listed") })
    }

    func test_parseSettings_recordsEachDefault_whenClarityAndNewerOptionsAreMissing_fromKodachrome64ForXT30() throws {
        let block = """
        Classic Chrome
        Dynamic Range: DR400
        Highlight: +1
        Shadow: +2
        Color: 0
        Noise Reduction: -4
        Sharpening: +2
        Grain Effect: Weak
        Color Chrome Effect: Weak
        White Balance: Daylight, +2 Red & -5 Blue
        ISO: Auto, up to ISO 6400
        Exposure Compensation: +1/3 to +1 (typically)
        """

        let (settings, notes) = try parse(block)

        XCTAssertEqual(settings.clarity, 0)
        XCTAssertEqual(settings.grain, .weak)
        XCTAssertEqual(settings.grainSize, .small)
        XCTAssertEqual(settings.colorChromeBlue, .off)
        XCTAssertEqual(Array(notes.prefix(5)), [
            "D-Range Priority not listed; using Off",
            "Clarity not listed; using 0",
            "Grain size not listed; using Small",
            "Color Chrome FX Blue not listed; using Off",
            "Smooth Skin Effect not listed; using Off",
        ])
    }

    func test_parseSettings_acceptsHalfStepsAndLabelTypo_andKeepsAuthorRemark_fromFujicolorC200() throws {
        let block = """
        Classic Negative
        Dynamic Range: DR400 (DR200 in low contrast situations)
        Highlight: +0.5
        Shadow: -0.5
        Color: +2
        Noise Reduction: -4
        Sharpeness: -3
        Clarity: -3
        Grain Effect: Weak, Large
        Color Chrome Effect: Weak
        Color Chrome Effect Blue: Off
        White Balance: Daylight, 0 Red & -3 Blue
        ISO: Auto, up to ISO 6400
        Exposure Compensation: 0 to +2/3 (typically)
        """

        let (settings, notes) = try parse(block)

        XCTAssertEqual(settings.film, .classicNeg)
        XCTAssertEqual(settings.dynamicRange, .dr400)
        XCTAssertEqual(settings.highlight, 0.5)
        XCTAssertEqual(settings.shadow, -0.5)
        XCTAssertEqual(settings.sharpness, -3)
        XCTAssertEqual(notes.first, "Dynamic Range: DR400 (DR200 in low contrast situations)")
    }

    func test_parseSettings_readsMonochromaticColorShiftAndKelvin_fromKodakTMaxP3200() throws {
        let block = """
        Film Simulation: Acros (or Acros+Y, Acros+R, Acros+G)
        Monochromatic Color (Toning): WC -1 & MG -1
        Grain Effect: Strong, Large
        Color Chrome Effect: Off
        Color Chrome FX Blue: Off
        White Balance: 5500K, +4 Red & +7 Blue
        Dynamic Range: DR400
        Highlight: +1
        Shadow: +3
        Sharpness: +2
        High ISO NR: -4
        Clarity: +1
        ISO: up to ISO 12800
        Exposure Compensation: 0 to +2/3 (typically)
        """

        let (settings, notes) = try parse(block)

        XCTAssertEqual(settings.film, .acros)
        XCTAssertEqual(settings.monoWarmCool, -1)
        XCTAssertEqual(settings.monoMagentaGreen, -1)
        XCTAssertEqual(settings.whiteBalance, .kelvin(5500))
        XCTAssertEqual(settings.wbShiftBlue, 7)
        XCTAssertTrue(notes.contains("ISO: up to ISO 12800"))
    }

    func test_parseSettings_readsAutoDynamicRangeAndNostalgicNeg_fromNostalgicAir() throws {
        let block = """
        Film Simulation: Nostalgic Neg.
        Grain Effect: Strong, Small
        Color Chrome Effect: Off
        Color Chrome FX Blue: Off
        White Balance: Auto, +5 Red & -1 Blue
        Dynamic Range: DR-Auto
        Highlight: -1
        Shadow: 0
        Color: +4
        Sharpness: -2
        High ISO NR: -4
        Clarity: -3
        ISO: Auto, up to ISO 6400
        Exposure Compensation: +2/3 to +1 (typically)
        """

        let (settings, _) = try parse(block)

        XCTAssertEqual(settings.film, .nostalgicNeg)
        XCTAssertEqual(settings.dynamicRange, .auto)
        XCTAssertEqual(settings.whiteBalance, .auto)
        XCTAssertEqual(settings.highlight, -1)
        XCTAssertEqual(settings.color, 4)
    }

    func test_parseSettings_readsFluorescentPresetAndExtremeClarity_fromCineStill800T() throws {
        let block = """
        Film Simulation: Eterna
        Dynamic Range: DR400
        Grain Effect: Strong, Large
        Color Chrome Effect: Strong
        Color Chrome FX Blue: Weak
        White Balance: Fluorescent 3, -6 Red & -4 Blue
        Highlight: 0
        Shadow: +2
        Color: +4
        Sharpness: -3
        High ISO NR: -4
        Clarity: -5
        ISO: Auto, up to ISO 6400
        Exposure Compensation: -1/3 to +2/3 (typically)
        """

        let (settings, _) = try parse(block)

        XCTAssertEqual(settings.film, .eterna)
        XCTAssertEqual(settings.whiteBalance, .fluorescent3)
        XCTAssertEqual(settings.wbShiftRed, -6)
        XCTAssertEqual(settings.clarity, -5)
    }

    func test_parseSettings_readsZeroedMonochromaticColorWithRemark_fromAgfaScala() throws {
        let block = """
        Film Simulation: Acros (including +Ye, +R, or +G)
        Monochromatic Color (Toning): WC 0 & MG 0 (Off)
        Dynamic Range: DR100
        Grain Effect: Weak, Small
        Color Chrome Effect: Off
        Color Chrome FX Blue: Off
        White Balance: Auto, 0 Red & 0 Blue
        Highlight: +4
        Shadow: 0
        Sharpness: +1
        High ISO NR: -4
        Clarity: +2
        ISO: Auto, up to ISO 6400
        Exposure Compensation: -1/3 to +1/3 (typically)
        """

        let (settings, notes) = try parse(block)

        XCTAssertEqual(settings.film, .acros)
        XCTAssertEqual(settings.monoWarmCool, 0)
        XCTAssertEqual(settings.monoMagentaGreen, 0)
        XCTAssertEqual(settings.highlight, 4)
        XCTAssertEqual(settings.dynamicRange, .dr100)
        XCTAssertTrue(notes.contains("Monochromatic Color (Toning): WC 0 & MG 0 (Off)"))
    }

    func test_parseSettings_throws_whenPostHoldsTwoSettingsLists_fromSplitTonedBW() {
        assertUnparseable("""
        Exposure 1
        Acros
        Dynamic Range: DR200
        Highlight: +4
        Shadow: +4
        Tone: +6 (warm)
        Color Chrome Effect: Strong
        Grain: Weak
        Sharpening: +1
        Noise Reduction: -4
        Exposure 2
        Velvia
        Dynamic Range: DR200
        Highlight: +4
        Shadow: +4
        Color: +2
        Sharpening: +1
        Noise Reduction: -4
        White Balance: Auto, 0 Red & 0 Blue
        """, fieldPrefix: "settings list (a setting appears twice")
    }

    func test_parseSettings_throws_whenWhiteBalanceIsMissing_fromFadedMonochrome() {
        assertUnparseable("""
        Acros (Acros+Y, Acros+R, Acros+G)
        Dynamic Range: DR100
        Highlight: +4
        Shadow: +4
        Noise Reduction: -4
        Sharpening: +2
        Grain Effect: Strong
        Color Chrome Effect: Strong
        Toning: 0 (Neutral)
        ISO: Auto up to ISO 12800
        """, fieldPrefix: "white balance")
    }

    func test_parseSettings_throws_whenFilmLineIsNotAFilmSimulation() {
        assertUnparseable("""
        Dynamic Range: DR400
        Highlight: 0
        Shadow: 0
        Color: 0
        Noise Reduction: -4
        Sharpness: 0
        White Balance: Auto, 0 Red & 0 Blue
        """, fieldPrefix: "film simulation")
    }

    func test_parseSettings_throws_whenAnySingleValueIsOutOfRangeOrUnknown() {
        // Arrange: a valid list, then one line replaced at a time.
        let valid = [
            "Film Simulation": "Classic Chrome", "Dynamic Range": "DR400", "Highlight": "+1", "Shadow": "-1",
            "Color": "+2", "Noise Reduction": "-4", "Sharpness": "-1", "Clarity": "-3",
            "Grain Effect": "Strong, Large", "White Balance": "Daylight, +2 Red & -4 Blue",
        ]
        let broken = [
            ("Film Simulation", "Kodachrome"), ("Film Simulation", "Classic Chrome (or Velvia)"),
            ("Dynamic Range", "DR800"), ("Highlight", "+4.5"), ("Highlight", "+0.25"), ("Shadow", "-3"),
            ("Shadow", "-1 to +1"), ("Color", "+5"), ("Color", "+1.5"), ("Noise Reduction", "low"),
            ("Sharpness", "-5"), ("Clarity", "-6"), ("Grain Effect", "Medium, Small"),
            ("Grain Effect", "Strong, Huge"), ("White Balance", "Daylight"), ("White Balance", "Sunny, 0 Red & 0 Blue"),
            ("White Balance", "12000K, 0 Red & 0 Blue"), ("White Balance", "Daylight, +10 Red & 0 Blue"),
        ]
        func block(_ fields: [String: String]) -> String {
            fields.sorted { $0.key < $1.key }.map { "\($0.key): \($0.value)" }.joined(separator: "\n")
        }

        // Act + Assert
        XCTAssertNoThrow(try parse(block(valid)))
        for (label, value) in broken {
            let fields = valid.merging([label: value]) { _, new in new }
            XCTAssertThrowsError(try parse(block(fields)), "\(label): \(value)")
        }
    }

    func test_parseSettings_throws_whenLegacyToningIsNotNeutral() {
        assertUnparseable("""
        Acros
        Dynamic Range: DR200
        Highlight: +4
        Shadow: +4
        Tone: +6 (warm)
        Sharpening: +1
        Noise Reduction: -4
        White Balance: Auto, 0 Red & 0 Blue
        """, fieldPrefix: "toning")
    }
}

final class PagesRecipeSourcesTests: XCTestCase {
    func test_postText_turnsBreaksIntoLinesAndDecodesEntities() throws {
        // Arrange: markup shaped like a real post (settings in one paragraph, split by <br>).
        let html = """
        <html><body><div class="entry-content"><style>.x{color:red}</style>
        <p class="wp-block-paragraph"><strong>Film Simulation: Classic Negative</strong><br><strong>White Balance:&nbsp;Daylight, +3 Red &amp; +1 Blue<br>Highlight:0<br />
        Shadow: +2</strong></p>
        <figcaption>Placeholder &#8211; caption</figcaption>
        <div class="sharedaddy sd-sharing-enabled">Share this: Dynamic Range: DR100</div></div></body></html>
        """

        // Act
        let text = try FujiXWeeklySource.postText(fromHTML: html)

        // Assert
        XCTAssertEqual(text.components(separatedBy: "\n"), [
            "Film Simulation: Classic Negative",
            "White Balance: Daylight, +3 Red & +1 Blue",
            "Highlight:0",
            "Shadow: +2",
            "Placeholder – caption",
        ])
    }

    func test_postText_throws_whenPageHasNoPostBody() {
        XCTAssertThrowsError(try FujiXWeeklySource.postText(fromHTML: "<html><body>Not a post</body></html>")) { error in
            XCTAssertEqual(error as? RecipeSourceError, .unparseable(field: "post body"))
        }
    }

    func test_parseSettings_handlesTightSpacing_afterPostTextConversion_fromFujicolorSuperia1600() throws {
        let html = """
        <div class="entry-content"><p><strong>Film Simulation: Classic Negative</strong><br><strong>Dynamic Range: DR400</strong><br><strong>Grain Effect: Strong, Large</strong><br><strong>Color Chrome Effect: Strong</strong><br><strong>Color Chrome FX Blue: Weak</strong><br><strong>White Balance:&nbsp;Daylight, +3 Red &amp; +1 Blue<br>Highlight:0<br>Shadow: +2<br>Color: -3<br>Sharpness: -1</strong><br><strong>High ISO NR: -4<br>Clarity: -4<br>ISO: Auto, up to ISO 6400 — for best results: 1600 to 6400<br>Exposure Compensation: 0 to +1 (typically)</strong></p></div>
        """

        let (settings, notes) = try FujiXWeeklySource.parseSettings(fromPostText: try FujiXWeeklySource.postText(fromHTML: html))

        XCTAssertEqual(settings.film, .classicNeg)
        XCTAssertEqual(settings.whiteBalance, .daylight)
        XCTAssertEqual(settings.wbShiftRed, 3)
        XCTAssertEqual(settings.wbShiftBlue, 1)
        XCTAssertEqual(settings.highlight, 0)
        XCTAssertEqual(settings.color, -3)
        XCTAssertEqual(settings.clarity, -4)
        XCTAssertTrue(notes.contains("ISO: Auto, up to ISO 6400 — for best results: 1600 to 6400"))
    }

    private static let indexHTML = """
    <div class="entry-content"><p>Intro</p>
    <div class="wp-block-cover aligncenter"><img decoding="async" data-orig-file="https://i0.wp.com/fujixweekly.com/wp-content/uploads/a/orig.jpg?fit=799%2C533&amp;ssl=1" class="wp-block-cover__image-background" alt="" src="https://i0.wp.com/fujixweekly.com/wp-content/uploads/a/one.jpg?resize=800%2C533&#038;ssl=1" /><span class="wp-block-cover__background"></span><div class="wp-block-cover__inner-container">
    <p><a href="https://fujixweekly.com/2020/05/27/my-fujifilm-x100v-kodachrome-64-film-simulation-recipe/" target="_blank"><span style="color:#fff">Kodachrome 64</span></a></p>
    </div></div>
    <div class="wp-block-cover aligncenter is-light"><img src="https://i0.wp.com/fujixweekly.com/wp-content/uploads/a/two.jpg" /><div class="wp-block-cover__inner-container">
    <p><a href="https://fujixweekly.com/2021/04/05/two-fujifilm-x-trans-iv-film-simulation-recipes-kodachrome-ii/"><span>Kodachrome II &amp;<br>Kodachrome II v2</span></a></p>
    </div></div>
    <p><strong>X-Trans IV Recipes </strong>for X-T3 &amp; X-T30:</p>
    <div class="wp-block-cover aligncenter"><img src="https://i0.wp.com/fujixweekly.com/wp-content/uploads/a/three.jpg" /><div class="wp-block-cover__inner-container">
    <p><a href="https://fujixweekly.com/2019/08/02/my-fujifilm-x-t30-kodachrome-64-film-simulation-recipe/"><span>Kodachrome 64</span></a></p>
    </div></div>
    <div class="sharedaddy"><a href="https://fujixweekly.com/2026/12/16/some-unrelated-post/">Unrelated post</a></div></div>
    """

    func test_parseIndex_returnsNameLinkThumbnailAndSensor_withoutSettings() {
        // Act
        let entries = FujiXWeeklySource.parseIndex(html: Self.indexHTML, sensor: "X-Trans IV")

        // Assert
        XCTAssertEqual(entries.map(\.name), ["Kodachrome 64", "Kodachrome II & Kodachrome II v2", "Kodachrome 64"])
        XCTAssertEqual(entries.map(\.id), [
            "fxw:my-fujifilm-x100v-kodachrome-64-film-simulation-recipe",
            "fxw:two-fujifilm-x-trans-iv-film-simulation-recipes-kodachrome-ii",
            "fxw:my-fujifilm-x-t30-kodachrome-64-film-simulation-recipe",
        ])
        XCTAssertEqual(entries.map(\.sensor), ["X-Trans IV", "X-Trans IV", "X-Trans IV (X-T3 & X-T30)"])
        XCTAssertEqual(entries[0].pageURL?.absoluteString,
                       "https://fujixweekly.com/2020/05/27/my-fujifilm-x100v-kodachrome-64-film-simulation-recipe/")
        XCTAssertEqual(entries[0].imageURL?.absoluteString,
                       "https://i0.wp.com/fujixweekly.com/wp-content/uploads/a/one.jpg?resize=800%2C533&ssl=1")
        XCTAssertTrue(entries.allSatisfy { $0.settings == nil && !$0.isLocked && $0.origin == .fujiXWeekly })
    }

    func test_merged_keepsOneEntryPerPost_andJoinsSensorLabels() {
        // Arrange
        let newer = FujiXWeeklySource.parseIndex(html: Self.indexHTML, sensor: "X-Trans V")
        let older = FujiXWeeklySource.parseIndex(html: Self.indexHTML, sensor: "X-Trans IV")

        // Act
        let merged = FujiXWeeklySource.merged(newer + older + older)

        // Assert
        XCTAssertEqual(merged.count, 3)
        XCTAssertEqual(merged[0].sensor, "X-Trans V, X-Trans IV")
        XCTAssertEqual(merged[0].name, "Kodachrome 64")
    }

    func test_sensorAdvice_addsNoteOnlyForOlderRecipesWithAffectedFilmAndBlueEffect() {
        // Arrange
        var settings = RecipeSettings(film: .classicChrome)
        settings.colorChromeBlue = .weak
        let older = Recipe(id: "fxw:a", name: "A", origin: .fujiXWeekly, pageURL: nil, sensor: "X-Trans IV")
        let newer = Recipe(id: "fxw:b", name: "B", origin: .fujiXWeekly, pageURL: nil, sensor: "X-Trans V, X-Trans IV")

        // Act + Assert
        XCTAssertEqual(FujiXWeeklySource.sensorAdvice(for: older, settings: settings).count, 1)
        XCTAssertTrue(FujiXWeeklySource.sensorAdvice(for: newer, settings: settings).isEmpty)
        XCTAssertTrue(FujiXWeeklySource.sensorAdvice(for: older, settings: RecipeSettings(film: .classicChrome)).isEmpty)
    }

    func test_robotsRules_allowRecipePages_andBlockDisallowedPaths_usingTheSitesRealFile() {
        // Arrange: fujixweekly.com/robots.txt as served in December 2026.
        let rules = RobotsRules(text: """
        Sitemap: https://fujixweekly.com/sitemap.xml
        User-agent: *
        Disallow: /wp-content/uploads/wc-logs/
        Disallow: /*?add-to-cart=
        Disallow: /wp-admin/
        Allow: /wp-admin/admin-ajax.php
        """)

        // Act + Assert
        XCTAssertTrue(rules.allows(path: "/recipes/"))
        XCTAssertTrue(rules.allows(path: "/fujifilm-x-trans-v-recipes/"))
        XCTAssertTrue(rules.allows(path: "/2022/11/28/kodachrome-64-fujifilm-x-t5-x-trans-v-film-simulation-recipe/"))
        XCTAssertFalse(rules.allows(path: "/wp-admin/options.php"))
        XCTAssertTrue(rules.allows(path: "/wp-admin/admin-ajax.php"))
        XCTAssertFalse(rules.allows(path: "/shop/?add-to-cart=5"))
    }

    func test_robotsRules_ignoreGroupsForOtherAgents_andHonourEndAnchors() {
        let rules = RobotsRules(text: """
        User-agent: SomeOtherBot
        Disallow: /

        User-agent: *
        Disallow: /private$
        """)

        XCTAssertTrue(rules.allows(path: "/recipes/"))
        XCTAssertFalse(rules.allows(path: "/private"))
        XCTAssertTrue(rules.allows(path: "/private/page"))
    }
}

/// JSON below is trimmed from real `GET /api/v1/recipes` and `/recipes/{slug}/detail` responses
/// (December 2026): descriptions, SEO text and most image entries removed, values untouched.
final class StubURLProtocol: URLProtocol {
    private static let lock = NSLock()
    private static var responder: (URLRequest) -> (status: Int, body: Data) = { _ in (404, Data()) }
    private static var recorded: [URLRequest] = []

    static var requests: [URLRequest] { lock.withLock { recorded } }

    static func session(responder: @escaping (URLRequest) -> (status: Int, body: Data)) -> URLSession {
        lock.withLock {
            self.responder = responder
            recorded = []
        }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubURLProtocol.self]
        return URLSession(configuration: configuration)
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        let answer = Self.lock.withLock {
            Self.recorded.append(request)
            return Self.responder(request)
        }
        guard let url = request.url,
              let response = HTTPURLResponse(url: url, statusCode: answer.status, httpVersion: "HTTP/1.1", headerFields: nil)
        else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: answer.body)
        client?.urlProtocolDidFinishLoading(self)
    }
}

final class NetworkRecipeSourcesTests: XCTestCase {
    func test_fujiXWeeklyDetails_checksRobotsThenParsesOnePost() async throws {
        // Arrange
        let post = """
        <div class="entry-content"><p><strong>Classic Chrome<br />Dynamic Range: DR200<br />Highlight: 0<br />Shadow: 0<br />Color: +2<br />Noise Reduction: -4<br />Sharpening: +1<br />Clarity: +3<br />Grain Effect: Weak, Small<br />Color Chrome Effect: Strong<br />Color Chrome Effect Blue: Weak<br />White Balance: Daylight, +2 Red &amp; -5 Blue<br />ISO: Auto, up to ISO 6400</strong></p></div>
        """
        let session = StubURLProtocol.session { request in
            request.url?.path == "/robots.txt" ? (200, Data("User-agent: *\nDisallow: /wp-admin/\n".utf8)) : (200, Data(post.utf8))
        }
        let entry = Recipe(id: "fxw:my-fujifilm-x100v-kodachrome-64-film-simulation-recipe", name: "Kodachrome 64",
                           origin: .fujiXWeekly,
                           pageURL: URL(string: "https://fujixweekly.com/2020/05/27/my-fujifilm-x100v-kodachrome-64-film-simulation-recipe/"),
                           sensor: "X-Trans IV")

        // Act
        let recipe = try await FujiXWeeklySource(session: session).details(for: entry)

        // Assert
        let settings = try XCTUnwrap(recipe.settings)
        XCTAssertEqual(settings.film, .classicChrome)
        XCTAssertEqual(settings.clarity, 3)
        XCTAssertEqual(recipe.name, "Kodachrome 64")
        XCTAssertTrue(recipe.notes.contains("ISO: Auto, up to ISO 6400"))
        XCTAssertTrue(recipe.notes.contains { $0.hasPrefix("Written for X-Trans IV.") })
        XCTAssertEqual(StubURLProtocol.requests.compactMap(\.url?.path),
                       ["/robots.txt", "/2020/05/27/my-fujifilm-x100v-kodachrome-64-film-simulation-recipe"])
    }

    func test_fujiXWeeklyDetails_throwsBlockedByRobots_withoutFetchingThePost() async {
        let session = StubURLProtocol.session { _ in (200, Data("User-agent: *\nDisallow: /\n".utf8)) }
        let entry = Recipe(id: "fxw:some-post", name: "Some Post", origin: .fujiXWeekly,
                           pageURL: URL(string: "https://fujixweekly.com/2024/01/01/some-post/"))

        do {
            _ = try await FujiXWeeklySource(session: session).details(for: entry)
            XCTFail("expected blockedByRobots")
        } catch {
            XCTAssertEqual(error as? RecipeSourceError, .blockedByRobots)
        }
        XCTAssertEqual(StubURLProtocol.requests.compactMap(\.url?.path), ["/robots.txt"])
    }

    func test_fujiXWeeklyDetails_refusesLinksToOtherHosts() async {
        let session = StubURLProtocol.session { _ in (200, Data()) }
        let entry = Recipe(id: "fxw:elsewhere", name: "Elsewhere", origin: .fujiXWeekly,
                           pageURL: URL(string: "https://example.com/post/"))

        do {
            _ = try await FujiXWeeklySource(session: session).details(for: entry)
            XCTFail("expected unparseable")
        } catch {
            XCTAssertEqual(error as? RecipeSourceError, .unparseable(field: "recipe link"))
        }
        XCTAssertTrue(StubURLProtocol.requests.isEmpty)
    }

    func test_errorDescriptions_arePlainEnglish() {
        XCTAssertEqual(RecipeSourceError.http(503).errorDescription, "The recipe site answered with an error (HTTP 503).")
        XCTAssertEqual(RecipeSourceError.unparseable(field: "shadow").errorDescription,
                       "Could not read \"shadow\" from this recipe, so it was not loaded.")
        XCTAssertNotNil(RecipeSourceError.needsSignIn.errorDescription)
        XCTAssertNotNil(RecipeSourceError.blockedByRobots.errorDescription)
    }
}

/// One wording at a time, each seen in a real post that the reader used to reject (survey, December 2026).
final class WordingRecipeSourcesTests: XCTestCase {
    static let severalRecipesNote = FujiXWeeklySource.severalRecipesNote
    static let baseList = [
        ("Film Simulation", "Classic Chrome"), ("Dynamic Range", "DR400"), ("Highlight", "+1"), ("Shadow", "-1"),
        ("Color", "+2"), ("Noise Reduction", "-4"), ("Sharpness", "-1"), ("Clarity", "-3"),
        ("Grain Effect", "Strong, Large"), ("Color Chrome Effect", "Strong"), ("Color Chrome FX Blue", "Weak"),
        ("White Balance", "Daylight, +2 Red & -4 Blue"),
    ]

    /// A complete list with some lines replaced, removed (nil) or added at the end.
    private func list(_ changes: KeyValuePairs<String, String?> = [:]) -> String {
        let replaced = Self.baseList.compactMap { label, value -> String? in
            guard let change = changes.first(where: { $0.key == label }) else { return "\(label): \(value)" }
            return change.value.map { "\(label): \($0)" }
        }
        let added = changes.filter { change in !Self.baseList.contains { $0.0 == change.key } }
            .compactMap { change in change.value.map { "\(change.key): \($0)" } }
        return (replaced + added).joined(separator: "\n")
    }

    private func parse(_ block: String) throws -> (RecipeSettings, [String]) {
        try FujiXWeeklySource.parseSettings(fromPostText: "Placeholder caption – Somewhere\n\(block)\nPlaceholder closing line")
    }

    private func assertUnparseable(_ block: String, fieldPrefix: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertThrowsError(try parse(block), file: file, line: line) { error in
            guard case RecipeSourceError.unparseable(let field) = error else {
                return XCTFail("expected unparseable, got \(error)", file: file, line: line)
            }
            XCTAssertTrue(field.hasPrefix(fieldPrefix), "unexpected field: \(field)", file: file, line: line)
        }
    }

    // MARK: Several recipes in one post

    func test_parseSettings_usesFirstListAndSaysSo_whenPostHoldsSeveralRecipes_fromKodachromeII() throws {
        // Arrange
        let post = """
        Kodachrome II
        Classic Chrome
        Dynamic Range: DR200
        Highlight: +1
        Shadow: +2
        Color: +1
        Noise Reduction: -4
        Sharpening: +1
        Clarity: -2
        Grain Effect: Weak, Small
        Color Chrome Effect: Strong
        Color Chrome Effect Blue: Weak
        White Balance: Auto, +3 Red & -4 Blue
        ISO: Auto, up to ISO 6400
        Exposure Compensation: +1/3 to +2/3 (typically)
        Placeholder example photographs line
        Kodachrome II v2
        Classic Chrome
        Dynamic Range: DR200
        Highlight: +1
        Shadow: +1.5
        Color: +1
        Noise Reduction: -4
        Sharpening: +1
        Clarity: -2
        Grain Effect: Weak, Small
        Color Chrome Effect: Strong
        Color Chrome Effect Blue: Weak
        White Balance: Auto White Priority, +3 Red & -5 Blue
        ISO: Auto, up to ISO 3200
        """

        // Act
        let (settings, notes) = try parse(post)

        // Assert
        XCTAssertEqual(settings.film, .classicChrome)
        XCTAssertEqual(settings.shadow, 2)
        XCTAssertEqual(settings.whiteBalance, .auto)
        XCTAssertEqual(settings.wbShiftBlue, -4)
        XCTAssertEqual(notes.first, Self.severalRecipesNote)
        XCTAssertTrue(notes.contains("ISO: Auto, up to ISO 6400"))
        XCTAssertFalse(notes.contains("ISO: Auto, up to ISO 3200"))
    }

    func test_parseSettings_addsNoSeveralRecipesNote_forASingleList() throws {
        XCTAssertFalse(try parse(list()).1.contains(Self.severalRecipesNote))
    }

    func test_parseSettings_throws_whenTheFirstListItselfRepeatsASetting() {
        assertUnparseable(list() + "\n" + list(), fieldPrefix: "settings list (a setting appears twice")
    }

    func test_parseSettings_throws_whenListsAreTheExposuresOfOneRecipe_fromBleachBypass() {
        // The first list is complete on its own, but it is only half of a double-exposure recipe.
        assertUnparseable("""
        Exposure 1
        Classic Chrome
        Dynamic Range: DR200
        Highlight: +3
        Shadow: +4
        Color: +2
        Color Chrome Effect: Strong
        Grain: Strong
        Sharpening: +1
        Noise Reduction: -4
        White Balance: Auto, -1 Red & +3 Blue
        Exposure 2
        Acros
        Dynamic Range: DR200
        Highlight: +3
        Shadow: +4
        Tone: +2 (warm)
        Color Chrome Effect: Strong
        Grain: Strong
        Sharpening: +1
        Noise Reduction: -4
        White Balance: Auto, -1 Red & +3 Blue
        """, fieldPrefix: "settings list (a setting appears twice")
    }

    func test_parseSettings_throws_whenAnUnknownLineSplitsTheList_ratherThanDroppingTheRest_fromSepia() {
        // "Grain Effect" after the unknown line must not be silently lost and defaulted to Off.
        assertUnparseable("""
        Classic Chrome
        Dynamic Range: DR400
        Highlight: +1
        Shadow: -1
        Color: +2
        Sharpening: -2
        Noise Reduction: -4
        White Balance: Auto, 0 Red & 0 Blue
        Color Chrome Effect & Color Chrome Effect Blue: Off
        Grain: Strong, Large
        Clarity: +2
        """, fieldPrefix: "settings list (unrecognised line: Color Chrome Effect & Color Chrome")
    }

    // MARK: White balance

    func test_parseSettings_readsPresetWithBracketedExplanation_andKeepsTheLine_fromRetroGold() throws {
        // Arrange
        let line = "Fluorescent 3 (“Cool White Fluorescent”), +4 Red & -6 Blue"

        // Act
        let (settings, notes) = try parse(list(["White Balance": line]))

        // Assert
        XCTAssertEqual(settings.whiteBalance, .fluorescent3)
        XCTAssertEqual(settings.wbShiftRed, 4)
        XCTAssertEqual(settings.wbShiftBlue, -6)
        XCTAssertTrue(notes.contains("White Balance: \(line)"))
    }

    func test_parseSettings_readsEveryAcceptedWhiteBalanceWording() throws {
        let wordings: [(String, WhiteBalance)] = [
            ("Fluorescent 1 (Daylight Fluorescent), -3 Red & -1 Blue", .fluorescent1),
            ("Fluorescent 3 (Cool White Fluorescent), -6 Red & -4 Blue", .fluorescent3),
            ("Daylight Fluorescent (1), -2 Red & +4 Blue", .fluorescent1),
            ("Warm-White Fluorescent (2), -1 Red & -3 Blue", .fluorescent2),
            ("Auto White Priority (X100V + X-Pro3: Auto), +4 Red & -7 Blue", .autoWhitePriority),
            ("Cloudy/Shade, -3 Red & +7 Blue", .shade),
            ("AWB, 0 Red & +9 Blue", .auto),
            ("Daylight,+9 Red & -9 Blue", .daylight),
        ]
        for (wording, expected) in wordings {
            let (settings, notes) = try parse(list(["White Balance": wording]))
            XCTAssertEqual(settings.whiteBalance, expected, wording)
            XCTAssertEqual(notes.contains("White Balance: \(wording)"), wording.contains("("), wording)
        }
    }

    func test_parseSettings_throws_whenWhiteBalanceHasNoShiftOrIsNotOneSetting() {
        for wording in ["Auto (use a shift on the second exposure)", "Auto", "Fluorescent 3 (Cool White Fluorescent)",
                        "Fluorescent (3) Cool White, +4 Red & -6 Blue", "Cloudy, 0 Red & 0 Blue"] {
            assertUnparseable(list(["White Balance": wording]), fieldPrefix: "white balance")
        }
    }

    // MARK: One value per camera generation

    func test_parseSettings_choosesTheXTransVValue_andKeepsTheLine_whenALineGivesOnePerGeneration() throws {
        let wordings: [(String, Strength)] = [
            ("Strong (X-Trans IV), Weak (X-Trans V)", .weak),
            ("Strong (X-Trans IV); Weak (X-Trans V)", .weak),
            ("Off (X-Trans V); Weak (X-Trans IV)", .off),
            ("Strong — Weak for X-Trans V", .weak),
            ("Off — N/A for X-T3/X-T30", .off),
        ]
        for (wording, expected) in wordings {
            let (settings, notes) = try parse(list(["Color Chrome FX Blue": wording]))
            XCTAssertEqual(settings.colorChromeBlue, expected, wording)
            XCTAssertTrue(notes.contains("Color Chrome FX Blue: \(wording)"), wording)
        }
    }

    func test_parseSettings_keepsTheValueBeforeTheDash_whenTheRestIsForOlderCameras_fromMcCurryKodachrome() throws {
        // Act
        let (settings, notes) = try parse(list([
            "Clarity": "0 — N/A for X-T3/X-T30", "Grain Effect": "Weak, Small — Weak for X-T3/X-T30",
        ]))

        // Assert
        XCTAssertEqual(settings.clarity, 0)
        XCTAssertEqual(settings.grain, .weak)
        XCTAssertEqual(settings.grainSize, .small)
        XCTAssertTrue(notes.contains("Clarity: 0 — N/A for X-T3/X-T30"))
        XCTAssertTrue(notes.contains("Grain Effect: Weak, Small — Weak for X-T3/X-T30"))
    }

    func test_parseSettings_throws_whenPerCameraAlternativesDoNotSettleOnOneValue() {
        for wording in ["Strong (X-Trans IV), Weak (X-T5)", "N/A (X-Trans III) or Off (X-T3/X-T30)",
                        "Strong (X-Trans V), Weak (X-Trans V)", "Strong (X-Trans IV), Weak (X-T3/X-T30)",
                        "Strong — Weak for X-Pro3", "Strong — Weak"] {
            assertUnparseable(list(["Color Chrome FX Blue": wording]), fieldPrefix: "color chrome FX blue")
        }
    }

    // MARK: Effects, range, toning, extra lines

    func test_parseSettings_readsOffOrNotAvailableAsOff_fromPorto200() throws {
        for wording in ["Off or N/A", "Off/NA"] {
            XCTAssertEqual(try parse(list(["Color Chrome Effect": wording])).0.colorChrome, .off, wording)
        }
    }

    func test_parseSettings_readsDRangePriorityWrittenOnTheDynamicRangeLine() throws {
        let wordings: [(String, DRangePriority)] = [
            ("DR-P Strong", .strong), ("D-Range Priority (DR-P) Auto", .auto),
            ("D-Range Priority Auto", .auto), ("D-Range Priority Strong", .strong), ("DR-P Weak", .weak),
        ]
        for (wording, expected) in wordings {
            // Act: as on the real pages, such a recipe lists no highlight or shadow.
            let (settings, notes) = try parse(list(["Dynamic Range": wording, "Highlight": nil, "Shadow": nil]))

            // Assert
            XCTAssertEqual(settings.dRangePriority, expected, wording)
            XCTAssertEqual(settings.dynamicRange, .dr100, wording)
            XCTAssertTrue(notes.contains("Dynamic Range not listed (D-Range Priority is on); using DR100"), wording)
        }
    }

    func test_parseSettings_readsPrefixedLevelOnTheDRangePriorityLine_fromExpiredKodakVision2() throws {
        let (settings, _) = try parse(list(["Dynamic Range": nil, "Highlight": nil, "Shadow": nil, "D-Range Priority": "DR-P Auto"]))
        XCTAssertEqual(settings.dRangePriority, .auto)
    }

    func test_parseSettings_throws_whenDynamicRangeIsNeitherARangeNorAPriority() {
        for wording in ["N/A", "DR-P", "DR-P Medium", "D-Range Priority (DR-P) DR400", "DR-P Off"] {
            assertUnparseable(list(["Dynamic Range": wording]), fieldPrefix: "dynamic range")
        }
        assertUnparseable(list(["Dynamic Range": "DR-P Strong", "D-Range Priority": "Weak"]), fieldPrefix: "dynamic range")
    }

    func test_parseSettings_readsWarmCoolAndMagentaGreen_inEveryAcceptedToningWording() throws {
        let wordings: [(String, String, Int, Int)] = [
            ("Toning", "WC +2, MG 0", 2, 0), ("Toning", "WC +2 MG 0", 2, 0), ("Toning", "WC +1, MG 0", 1, 0),
            ("Monochromatic Color (Toning)", "Off (WC 0 & MG 0)", 0, 0), ("Monochromatic Color", "0 WC & 0 MG", 0, 0),
            ("Monochromatic Color", "-2 WC & +3 MG", -2, 3), ("Monochromatic Color", "Off", 0, 0),
        ]
        for (label, wording, warmCool, magentaGreen) in wordings {
            let (settings, notes) = try parse(list(["Film Simulation": "Acros", "Color": nil, label: wording]))
            XCTAssertEqual(settings.monoWarmCool, warmCool, wording)
            XCTAssertEqual(settings.monoMagentaGreen, magentaGreen, wording)
            XCTAssertFalse(notes.contains("Monochromatic Color not listed; using WC 0 & MG 0"), wording)
        }
    }

    func test_parseSettings_readsBWToningZeroAsTheLegacyNeutralToning_fromBlackAndWhiteInfrared() throws {
        // Arrange: the line sits in the middle of the list, where an unknown label would break it.
        let post = """
        Acros+R
        Dynamic Range: DR200
        Highlight: +4
        Shadow: +3
        B&W Toning: 0
        Noise Reduction: -4
        Sharpening: -4
        Clarity: +5
        Grain Effect: Strong, Large
        White Balance: 2750K, -5 Red & +9 Blue
        """

        // Act
        let (settings, notes) = try parse(post)

        // Assert
        XCTAssertEqual(settings.film, .acrosR)
        XCTAssertEqual(settings.clarity, 5)
        XCTAssertEqual(settings.monoWarmCool, 0)
        XCTAssertTrue(notes.contains("Monochromatic Color not listed; using WC 0 & MG 0"))
    }

    func test_parseSettings_throws_whenToningIsASingleNonNeutralValueOrGarbled() {
        for wording in ["+1 (warm)", "-9", "WC +2", "WC warm, MG 0", "WC +19, MG 0"] {
            XCTAssertThrowsError(try parse(list(["Film Simulation": "Acros", "Color": nil, "Toning": wording])), wording)
        }
        assertUnparseable(list(["Film Simulation": "Acros", "Color": nil, "B&W Toning": "+1"]), fieldPrefix: "toning")
    }

    func test_parseSettings_ignoresLinesThatAreNotLookSettings_withoutBreakingTheList_fromKodacolorII126() throws {
        // Arrange: the real page has both lines in the middle of the list.
        let post = """
        Classic Chrome
        Dynamic Range: DR200
        Highlight: -1
        Shadow: +3
        Color: -4
        Noise Reduction: -4
        Sharpening: -4
        Grain Effect: Strong
        Color Chrome Effect: Strong
        Image Quality: Normal
        Aspect Ratio: 1:1
        White Balance: 6300K, +6 Red & +3 Blue
        """

        // Act
        let (settings, notes) = try parse(post)

        // Assert
        XCTAssertEqual(settings.whiteBalance, .kelvin(6300))
        XCTAssertEqual(settings.grain, .strong)
        XCTAssertTrue(notes.contains("Image Quality: Normal"))
        XCTAssertTrue(notes.contains("Aspect Ratio: 1:1"))
        XCTAssertFalse(notes.contains(Self.severalRecipesNote))
    }

    func test_parseSettings_readsSlashSpellings_fromProviaPositiveAndAstiaAzure() throws {
        // Act
        let (settings, _) = try parse(list(["Film Simulation": "Provia/STD", "Grain Effect": "Weak/Small"]))

        // Assert
        XCTAssertEqual(settings.film, .provia)
        XCTAssertEqual(settings.grain, .weak)
        XCTAssertEqual(settings.grainSize, .small)
    }

    func test_parseSettings_throws_whenTheFilmIsLeftToTheReader_fromUniversalRecipeSet() {
        assertUnparseable(list(["Film Simulation": "Any (See Below)"]), fieldPrefix: "film simulation")
    }
}
