import Foundation
import RecipeCore

// slotcheck: tries recipes against a settings FILE. It never connects to a camera.
//
//   slotcheck --make-sample <path>            write a made-up X-T30 III file to practise on
//   slotcheck <file>                          check the file and list its seven slots
//   slotcheck <file> C3="Kodak Gold" C5=...   write recipes (matched by name) into slots, save <file>.edited, verify it
//   slotcheck --survey                        load every unlocked recipe's settings and report which fail, and why

struct Failure: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

func show(_ slots: [CameraSlot]) {
    for slot in slots {
        let look = slot.settings.map { s in
            "\(s.film.rawValue), \(s.dynamicRange.rawValue), H\(s.highlight) S\(s.shadow), Color \(s.color), WB \(s.whiteBalance.label) R\(s.wbShiftRed) B\(s.wbShiftBlue), Grain \(s.grain.rawValue)"
        }
        print("  C\(slot.index)  \(slot.inUse ? "“\(slot.name)”" : "(empty)")  \(look ?? slot.problem ?? "")")
    }
}

func findRecipe(named query: String, in catalog: [Recipe], sources: [any RecipeSource]) async throws -> Recipe {
    let matches = catalog.filter { $0.name.localizedCaseInsensitiveContains(query) && !$0.isLocked }
    guard let pick = matches.first(where: { $0.name.caseInsensitiveCompare(query) == .orderedSame }) ?? matches.first else {
        throw Failure("No unlocked recipe matches “\(query)”.")
    }
    guard let source = sources.first(where: { $0.origin == pick.origin }) else { throw Failure("No source for \(pick.name).") }
    let full = pick.settings == nil ? try await source.details(for: pick) : pick
    guard full.settings != nil else { throw Failure("“\(full.name)” has no readable settings.") }
    return full
}

/// Splits the packed file into frames and joins them again, as a download from the camera would.
func survivesTransfer(_ batch: BatchEdit) throws -> Bool {
    let bodies = try Framing.frames(for: batch.packed).map { try Framing.parseChunk($0).body }
    return Zlib.inflate(try Framing.join(bodies), expectedSize: batch.edited.bytes.count) == batch.edited.data
}

func run() async throws {
    let arguments = Array(CommandLine.arguments.dropFirst())
    if arguments.first == "--make-sample", arguments.count == 2 {
        try SampleFile.make().data.write(to: URL(fileURLWithPath: arguments[1]))
        print("Wrote a made-up X-T30 III settings file to \(arguments[1]). It is not from a real camera.")
        return
    }
    if arguments.first == "--survey" {
        // One request at a time with a pause, so the recipe sites see no more load than a person browsing.
        for source in [FujiXWeeklySource()] as [any RecipeSource] {
            for recipe in try await source.list() where !recipe.isLocked {
                do {
                    let full = recipe.settings == nil ? try await source.details(for: recipe) : recipe
                    if recipe.settings == nil { try await Task.sleep(for: .milliseconds(400)) }
                    let refusal = full.settings?.writeRefusal(overUSB: false)
                    print("\(refusal == nil ? "OK" : "UNSENDABLE")\t\(recipe.origin.rawValue)\t\(recipe.name)\t\(refusal ?? "")")
                } catch {
                    print("FAILED\t\(recipe.origin.rawValue)\t\(recipe.name)\t\(error.localizedDescription)\t\(recipe.pageURL?.absoluteString ?? "")")
                }
            }
        }
        return
    }
    guard let path = arguments.first else { throw Failure("Usage: slotcheck <settings-file> [C3=\"recipe name\" ...]") }
    var file = try BackupFile(validating: try Data(contentsOf: URL(fileURLWithPath: path)))
    let original = file
    print("File: \(file.model), \(file.bytes.count) bytes. Identity checks passed.")
    show(try SlotWriter.slots(in: file))

    let requests = try arguments.dropFirst().map { argument -> (slot: Int, query: String) in
        let parts = argument.split(separator: "=", maxSplits: 1).map(String.init)
        guard parts.count == 2, parts[0].uppercased().hasPrefix("C"), let slot = Int(parts[0].dropFirst()) else { throw Failure("Expected C<slot>=<recipe name>, got “\(argument)”.") }
        return (slot, parts[1])
    }
    guard !requests.isEmpty else { return }

    let sources: [any RecipeSource] = [FujiXWeeklySource()]
    var catalog: [Recipe] = []
    for source in sources {
        let found = try await source.list()
        print("\(source.origin.rawValue): \(found.count) recipes")
        catalog += found
    }

    // The same single plan the app sends: every recipe in one edited file, one transfer.
    var items: [SendItem] = []
    let before = try SlotWriter.slots(in: file)
    for request in requests {
        let recipe = try await findRecipe(named: request.query, in: catalog, sources: sources)
        guard let settings = recipe.settings else { continue }
        let item = SendItem(slot: request.slot, name: SlotName.suggested(from: recipe.name), settings: settings)
        print("\nC\(item.slot) ← “\(recipe.name)” (\(recipe.origin.rawValue)), stored as “\(item.name)”")
        for change in settings.asStored.changes(from: before[item.slot - 1].settings) { print("    \(change.field): \(change.before) → \(change.after)") }
        items.append(item)
    }
    let batch = try SlotWriter.plan(items, in: file)
    print("\n\(batch.changedBytes) bytes changed, all inside \(items.map { "C\($0.slot)" }.joined(separator: ", ")) or the checksum")
    print("packed to \(batch.packed.count) bytes, \(try Framing.frames(for: batch.packed).count) frames; survives split and rejoin: \(try survivesTransfer(batch))")
    file = batch.edited
    let written = batch.items

    let output = URL(fileURLWithPath: path + ".edited")
    try file.data.write(to: output)
    let reread = try BackupFile(validating: try Data(contentsOf: output))
    print("\nSaved \(output.lastPathComponent). Read back from disk:")
    show(try SlotWriter.slots(in: reread))
    var allPassed = true
    for check in SlotWriter.verify(readBack: reread, against: batch) {
        allPassed = allPassed && check.passed
        print("  [\(check.passed ? "pass" : "FAIL")] \(check.title): \(check.detail)")
    }
    let untouched = (1...file.layout.slotCount).filter { slot in !written.contains { $0.slot == slot } }
    let originalSlots = try SlotWriter.slots(in: original), finalSlots = try SlotWriter.slots(in: reread)
    let untouchedSame = untouched.allSatisfy { originalSlots[$0 - 1] == finalSlots[$0 - 1] }
    print("  [\(untouchedSame ? "pass" : "FAIL")] Slots not written (\(untouched.map { "C\($0)" }.joined(separator: ", "))) are identical to the original file")
    guard allPassed, untouchedSame else { throw Failure("A check failed.") }
}

do { try await run() } catch {
    FileHandle.standardError.write(Data("Stopped: \(error.localizedDescription)\n".utf8))
    exit(1)
}
