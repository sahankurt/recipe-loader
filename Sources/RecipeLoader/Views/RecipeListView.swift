import RecipeCore
import SwiftUI

struct RecipeListView: View {
    @Bindable var model: AppModel

    var body: some View {
        List(selection: $model.selectedID) {
            ForEach(model.visibleRecipes) { recipe in
                RecipeRow(recipe: recipe).tag(recipe.id)
            }
        }
        .scrollContentBackground(.hidden)
        .background(Color.window.ignoresSafeArea())
        .searchable(text: $model.search, placement: .sidebar, prompt: "Search recipes")
        .safeAreaInset(edge: .bottom, spacing: 0) { VStack(spacing: 0) { status; newRecipeBar } }
        .overlay {
            if model.visibleRecipes.isEmpty && !model.isLoadingRecipes {
                ContentUnavailableView("No Recipes", systemImage: "camera.filters",
                                       description: Text(model.search.isEmpty ? "Check your connection and reload." : "Nothing matches “\(model.search)”."))
            }
        }
    }

    private var newRecipeBar: some View {
        HStack {
            Button { model.newRecipe() } label: {
                Label("New Recipe", systemImage: "plus.circle.fill").font(.callout.weight(.medium))
            }
            .buttonStyle(.plain)
            .foregroundStyle(.tint)
            .help("Make your own recipe")
            Spacer()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(Color.window)
        .topHairline()
    }

    @ViewBuilder private var status: some View {
        if model.isLoadingRecipes || !model.sourceErrors.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                if model.isLoadingRecipes {
                    HStack(spacing: 8) { ProgressView().controlSize(.small); Text("Loading recipes") }
                }
                ForEach(model.sourceErrors.sorted { $0.key.rawValue < $1.key.rawValue }, id: \.key) { origin, message in
                    Label("\(origin.rawValue): \(message)", systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange)
                }
            }
            .font(.caption)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(10)
            .background(Color.window)
        }
    }
}

private struct RecipeRow: View {
    let recipe: Recipe

    var body: some View {
        HStack(spacing: 10) {
            AsyncImage(url: recipe.imageURL) { image in
                image.resizable().scaledToFill()
            } placeholder: {
                Rectangle().fill(.quaternary).overlay(Image(systemName: "camera.filters").foregroundStyle(.tertiary))
            }
            .frame(width: 40, height: 40)
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

            VStack(alignment: .leading, spacing: 2) {
                Text(recipe.name).lineLimit(1)
                Text(recipe.origin.rawValue)
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 0)
            if recipe.isLocked {
                Image(systemName: "lock.fill").font(.caption).foregroundStyle(.tertiary).accessibilityLabel("Locked")
            }
        }
        .padding(.vertical, 2)
    }
}
