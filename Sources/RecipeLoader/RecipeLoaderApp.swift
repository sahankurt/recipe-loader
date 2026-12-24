import SwiftUI

/// Refuses to quit while the camera is being written: a half-sent slot can't be undone after the app is gone.
final class AppDelegate: NSObject, NSApplicationDelegate {
    var isBusyWithCamera: () -> Bool = { false }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard isBusyWithCamera() else { return .terminateNow }
        let alert = NSAlert()
        alert.messageText = "A send is in progress"
        alert.informativeText = "Wait for it to finish before quitting, so the camera isn’t left half-written."
        alert.runModal()
        return .terminateCancel
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { !isBusyWithCamera() }
}

@main
struct RecipeLoaderApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var model = AppModel()

    var body: some Scene {
        WindowGroup("Recipe Loader") {
            ContentView(model: model)
                .frame(minWidth: 1040, minHeight: 640)
                .task {
                    delegate.isBusyWithCamera = { [model] in model.isBusyWithCamera }
                    await model.loadRecipes()
                }
        }
        .defaultSize(width: 1220, height: 800)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("New Recipe") { model.newRecipe() }.keyboardShortcut("n")
            }
            CommandGroup(after: .toolbar) {
                Button("Reload Recipes") { Task { await model.loadRecipes() } }.keyboardShortcut("r")
            }
        }
    }
}

struct ContentView: View {
    @Bindable var model: AppModel
    @State private var showsCamera = true
    private static let cameraPanelWidth: CGFloat = 300

    private var sheetIsUp: Binding<Bool> {
        Binding(get: { model.send != .idle }, set: { if !$0 { model.closeSend() } })
    }

    var body: some View {
        NavigationSplitView {
            RecipeListView(model: model)
                .navigationSplitViewColumnWidth(min: 290, ideal: 300, max: 380)
        } detail: {
            // A plain column, not `.inspector`: inside a split view's detail the inspector drew its content
            // one toolbar-height lower than where it accepted clicks, so every slot click hit the row below.
            HStack(spacing: 0) {
                RecipeDetailView(model: model).background(Color.window)
                if showsCamera {
                    Divider()
                    CameraPanel(model: model).frame(width: Self.cameraPanelWidth).background(Color.window)
                }
            }
        }
        .toolbarBackground(Color.window, for: .windowToolbar)
        .toolbarBackground(.visible, for: .windowToolbar)
        .navigationSubtitle(model.isLoadingRecipes ? "Loading recipes" : "\(model.visibleRecipes.count) recipes")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { withAnimation(Motion.settle) { showsCamera.toggle() } } label: { Label("Camera Panel", systemImage: "sidebar.right") }
                    .help("Show or hide the camera panel")
            }
        }
        .sheet(isPresented: sheetIsUp) { SendSheet(model: model) }
        .sheet(isPresented: $model.showsCameraProfile) { CameraProfileView(model: model) }
        .sheet(item: $model.editing) { RecipeEditorView(recipe: $0, overUSB: model.identity?.transport == .usb, layout: model.connectedLayout, firmware: model.identity?.firmware ?? "") { model.saveCustom($0) } }
    }
}
