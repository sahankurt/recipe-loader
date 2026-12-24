import Foundation
import Observation
import RecipeCore

@MainActor
@Observable
final class AppModel {
    enum CameraState: Equatable {
        case disconnected
        case connecting(String)
        case connected(CameraIdentity)
        /// A camera this app has no layout for answered. Nothing was read into the app; the user may opt in to try it.
        case untested(model: String, transport: Transport)
        case failed(String)
    }

    enum SendState: Equatable {
        case idle
        /// The user is looking at what will be replaced. Nothing has touched the camera.
        case confirming
        case sending(Double, String)
        case done([SafetyCheck], title: String, undone: Bool)
        case failed(String)
        /// Refused by a safety check before anything was written.
        case refused(String)
    }

    // MARK: Recipes
    private(set) var recipes: [Recipe] = []
    private(set) var sourceErrors: [RecipeOrigin: String] = [:]
    private(set) var isLoadingRecipes = false
    private(set) var detailError: String?
    private(set) var isLoadingDetail = false
    var search = ""
    var selectedID: Recipe.ID? { didSet { notice = nil; Task { await loadSelectedDetails() } } }

    // MARK: Camera
    private(set) var cameraState: CameraState = .disconnected
    private(set) var slots: [CameraSlot] = []
    private(set) var layoutConfirmed = false
    private(set) var canUndo = false
    /// Recipes waiting to be sent, by slot. One send carries them all.
    private(set) var staged: [Int: Recipe] = [:]
    /// Why the last click on a slot did nothing. Cleared by the next click or selection.
    private(set) var notice: String?
    /// The recipe open in the editor, or nil when the editor is closed.
    var editing: Recipe?
    /// The view-only sheet of what the camera holds. Opens by itself after every successful connect.
    var showsCameraProfile = false
    var send: SendState = .idle

    private let sources: [any RecipeSource] = [FujiXWeeklySource()]
    private var connection: (any CameraConnection)?

    /// Launched with `-sampleCamera`, the app shows made-up slots so the screens can be seen without a camera.
    /// `-sampleUntested` does the same as an untested model, and `-sampleUntestedPrompt` shows the opt-in card.
    /// No connection exists in these modes, so nothing can be sent.
    init() {
        do { recipes = try CustomRecipeStore.load() } catch { sourceErrors[.custom] = "Couldn’t read your saved recipes (\(error.localizedDescription))." }
        let arguments = ProcessInfo.processInfo.arguments
        if arguments.contains("-sampleUntestedPrompt") { cameraState = .untested(model: "X-T2", transport: .bluetooth); return }
        let untested = arguments.contains("-sampleUntested")
        guard untested || arguments.contains("-sampleCamera") else { return }
        let sampleLayout = untested ? (CameraLayouts.layout(model: "X100VI", fileSize: 70_524) ?? CameraLayouts.xt30III) : CameraLayouts.xt30III
        do {
            let file = try SampleFile.make(layout: sampleLayout)
            slots = try SlotWriter.slots(in: file)
            cameraState = .connected(CameraIdentity(model: untested ? "X100VI (sample)" : "X-T30 III (sample)", firmware: "", transport: .usb, isTested: !untested, slotCount: file.layout.slotCount, writable: file.layout.writable, fileSize: file.layout.fileSize))
            showsCameraProfile = !untested
        } catch {
            cameraState = .failed("Couldn’t build the sample camera (\(error.localizedDescription)).")
        }
    }

    var visibleRecipes: [Recipe] {
        recipes.filter { search.isEmpty || $0.name.localizedCaseInsensitiveContains(search) }
    }

    var selectedRecipe: Recipe? { recipes.first { $0.id == selectedID } }
    var identity: CameraIdentity? { if case .connected(let identity) = cameraState { identity } else { nil } }
    var connectedLayout: CameraLayout {
        guard let identity else { return CameraLayouts.xt30III }
        let model = identity.model.replacingOccurrences(of: " (sample)", with: "")
        if identity.transport == .usb {
            return CameraLayouts.usbLayout(for: model)
                ?? CameraLayouts.layout(model: model, fileSize: identity.fileSize)
                ?? CameraLayouts.xt30III
        }
        return CameraLayouts.layout(model: model, fileSize: identity.fileSize)
            ?? CameraLayouts.usbLayout(for: model)
            ?? CameraLayouts.xt30III
    }
    private var nameLimit: Int { connectedLayout.maxNameLength }

    var isBusyWithCamera: Bool {
        switch send {
        case .sending: true
        default: false
        }
    }

    /// Why the selected recipe can't be put on a slot, or nil when it can.
    var recipeBlocker: String? {
        guard let recipe = selectedRecipe else { return "Choose a recipe" }
        if recipe.isLocked { return "This recipe is locked by \(recipe.origin.rawValue)" }
        guard let settings = recipe.settings else { return isLoadingDetail ? "Loading settings" : (detailError ?? "Settings unavailable") }
        guard let identity else { return "Connect your camera" }
        if identity.transport == .bluetooth, !identity.writable { return "This camera can be read over Bluetooth, but recipes can’t be sent that way yet. USB writing hasn’t been tried on a real camera." }
        if let refusal = settings.writeRefusal(overUSB: identity.transport == .usb, layout: connectedLayout, firmware: identity.firmware) { return refusal }
        if !layoutConfirmed { return "Confirm the slots match your camera" }
        return nil
    }

    /// The slots that will be written, in order, with the names they will carry on the camera.
    var sendItems: [SendItem] {
        staged.sorted { $0.key < $1.key }.compactMap { slot, recipe in
            recipe.settings.map { SendItem(slot: slot, name: String(SlotName.suggested(from: recipe.name).prefix(nameLimit)), settings: $0) }
        }
    }

    func clearStaged() {
        staged = [:]
        notice = nil
    }

    /// A click on a slot: put the selected recipe there, or take a waiting one off again.
    func toggleStage(_ index: Int) {
        notice = nil
        if staged[index] != nil { staged[index] = nil; return }
        guard let slot = slots.first(where: { $0.index == index }) else { return }
        if let blocker = recipeBlocker { notice = blocker; return }
        if !slot.inUse { notice = "C\(index) is empty. Save to it on the camera first"; return }
        if let problem = slot.problem { notice = "C\(index) can’t be overwritten: \(problem.lowercased())"; return }
        staged[index] = selectedRecipe
    }

    // MARK: Recipe loading

    func loadRecipes() async {
        isLoadingRecipes = true
        defer { isLoadingRecipes = false }
        await withTaskGroup(of: (RecipeOrigin, Result<[Recipe], Error>).self) { group in
            for source in sources {
                group.addTask { (source.origin, await Result { try await source.list() }) }
            }
            for await (origin, result) in group {
                switch result {
                case .success(let all):
                    // Paid recipes arrive without settings, so there is nothing to show or send. They stay out of the list.
                    let found = all.filter { !$0.isLocked }
                    recipes = (recipes.filter { $0.origin != origin } + found).sorted { $0.name.localizedCompare($1.name) == .orderedAscending }
                    sourceErrors[origin] = nil
                case .failure(let error):
                    sourceErrors[origin] = error.localizedDescription
                }
            }
        }
    }

    func loadSelectedDetails() async {
        detailError = nil
        guard let recipe = selectedRecipe, recipe.settings == nil, !recipe.isLocked,
              let source = sources.first(where: { $0.origin == recipe.origin }) else { return }
        isLoadingDetail = true
        defer { isLoadingDetail = false }
        do {
            let full = try await source.details(for: recipe)
            recipes = recipes.map { $0.id == full.id ? full : $0 }
        } catch {
            if selectedID == recipe.id { detailError = error.localizedDescription }
        }
    }

    // MARK: Camera

    func connect(_ transport: Transport, allowingUntestedModels: Bool = false) async {
        let camera: any CameraConnection = transport == .bluetooth ? BluetoothConnection() : USBConnection()
        camera.allowsUntestedModels = allowingUntestedModels
        camera.onStatus = { [weak self] status in
            guard let self else { return }
            if case .connecting = self.cameraState { self.cameraState = .connecting(status) }
            if case .sending(let fraction, _) = self.send { self.send = .sending(fraction, status) }
        }
        camera.onDisconnect = { [weak self, weak camera] in
            guard let self, let camera, self.connection === camera else { return }
            self.connectionLost()
        }
        connection?.disconnect()
        connection = camera
        cameraState = .connecting("Starting")
        do {
            let identity = try await camera.connect()
            // The user may have cancelled or started another connection while this one was in flight.
            guard connection === camera else { camera.disconnect(); return }
            let found = try await camera.readSlots()
            guard connection === camera else { camera.disconnect(); return }
            slots = found
            layoutConfirmed = UserDefaults.standard.bool(forKey: confirmKey(identity))
            cameraState = .connected(identity)
            showsCameraProfile = true
        } catch {
            camera.disconnect()
            guard connection === camera else { return }
            connection = nil
            if case CameraError.wrongCamera(let found) = error {
                cameraState = .untested(model: found, transport: transport)
            } else {
                cameraState = .failed(error.localizedDescription)
            }
        }
    }

    private func connectionLost() {
        if isBusyWithCamera { send = .failed("The camera disconnected partway through. Reconnect and check the slot on the camera before trying again.") }
        if send == .confirming { send = .idle }
        connection = nil
        slots = []
        staged = [:]
        showsCameraProfile = false
        canUndo = false
        cameraState = .failed("The camera disconnected.")
    }

    func disconnect() {
        connection?.disconnect()
        if send == .confirming { send = .idle }
        connection = nil
        slots = []
        staged = [:]
        showsCameraProfile = false
        canUndo = false
        cameraState = .disconnected
    }

    func confirmLayout() {
        guard let identity else { return }
        UserDefaults.standard.set(true, forKey: confirmKey(identity))
        layoutConfirmed = true
    }

    private func confirmKey(_ identity: CameraIdentity) -> String {
        "slotsConfirmed|\(identity.model)|\(identity.firmware)|\(identity.transport.rawValue)"
    }

    // MARK: Sending

    func beginSend() {
        guard send == .idle, !staged.isEmpty else { return }
        send = .confirming
    }

    func commitSend() async {
        guard send == .confirming else { return }
        let items = sendItems
        guard let connection else { send = .refused("These are sample slots. Connect a camera to send."); return }
        send = .sending(0, "Starting")
        let started = Date()
        do {
            let checks = try await connection.send(items) { [weak self] fraction in
                if case .sending(_, let status) = self?.send { self?.send = .sending(fraction, status) }
            }
            guard self.connection === connection else { return }   // the camera went away; `connectionLost` has reported it
            staged = [:]
            let seconds = Int(Date().timeIntervalSince(started).rounded())
            let what = items.count == 1 ? "“\(items[0].name)” is on your camera" : "\(items.count) recipes are on your camera"
            await finishSend(checks, title: "\(what), in \(seconds) s", undone: false)
        } catch {
            guard self.connection === connection else { return }
            canUndo = connection.canUndo
            await refreshSlots()   // a refusal often means the camera changed; show what it holds now
            send = connection.writeStarted ? .failed(error.localizedDescription) : .refused(error.localizedDescription)
        }
    }

    func undoLastSend() async {
        guard let connection, connection.canUndo, !isBusyWithCamera else { return }
        send = .sending(0, "Putting the previous settings back")
        do {
            let checks = try await connection.undo { [weak self] fraction in
                if case .sending(_, let status) = self?.send { self?.send = .sending(fraction, status) }
            }
            guard self.connection === connection else { return }   // the camera went away; `connectionLost` has reported it
            await finishSend(checks, title: "Previous settings are back", undone: true)
        } catch {
            guard self.connection === connection else { return }
            canUndo = connection.canUndo
            await refreshSlots()
            send = .failed(error.localizedDescription)
        }
    }

    private func finishSend(_ checks: [SafetyCheck], title: String, undone: Bool) async {
        await refreshSlots()
        canUndo = connection?.canUndo ?? false
        send = .done(checks, title: title, undone: undone)
    }

    func closeSend() {
        send = .idle
    }

    // MARK: Your own recipes

    func newRecipe() {
        editing = Recipe(id: "custom:\(UUID().uuidString)", name: "", origin: .custom, pageURL: nil, settings: RecipeSettings(film: .provia))
    }

    func saveCustom(_ recipe: Recipe) {
        setCustomRecipes(recipes.filter { $0.origin == .custom && $0.id != recipe.id } + [recipe])
        staged = staged.filter { $0.value.id != recipe.id }   // it changed: put it on a slot again to send it
        selectedID = recipe.id
    }

    func deleteCustom(_ recipe: Recipe) {
        setCustomRecipes(recipes.filter { $0.origin == .custom && $0.id != recipe.id })
        staged = staged.filter { $0.value.id != recipe.id }
        if selectedID == recipe.id { selectedID = nil }
    }

    private func setCustomRecipes(_ custom: [Recipe]) {
        recipes = (recipes.filter { $0.origin != .custom } + custom).sorted { $0.name.localizedCompare($1.name) == .orderedAscending }
        do { try CustomRecipeStore.save(custom); sourceErrors[.custom] = nil } catch { sourceErrors[.custom] = "Couldn’t save your recipes (\(error.localizedDescription))." }
    }

    private func refreshSlots() async {
        guard let connection, let fresh = try? await connection.readSlots() else { return }
        slots = fresh
    }
}

private extension Result where Failure == Error {
    init(_ body: () async throws -> Success) async {
        do { self = .success(try await body()) } catch { self = .failure(error) }
    }
}
