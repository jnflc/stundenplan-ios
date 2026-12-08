import SwiftUI

/// Alle Stundenpläne der Schule als Abschnitte einer Liste: Favoriten und Kategorien,
/// bei einer Suche die Treffer. Steht im Tab „Schule“.
struct BrowseSections: View {
    @Environment(AppModel.self) private var model
    let query: String
    @AppStorage("browseCategory") private var category = "TEACHER"

    private static let order = ["TEACHER", "CLASS", "ROOM", "SUBJECT", "STUDENT"]

    private var categories: [String] {
        Self.order.filter { type in model.catalog.contains { $0.type == type } }
    }

    private func entries(_ type: String) -> [CatalogEntry] {
        model.catalog
            .filter { $0.type == type }
            // Raumfilter (Karteileichen) gilt auch hier
            .filter { type != "ROOM" || model.showsRoom($0.short) }
            .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    func matches(_ type: String) -> [CatalogEntry] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        return entries(type).filter { [$0.short, $0.long, $0.display].contains { $0.lowercased().contains(q) } }
    }

    var body: some View {
        if query.isEmpty {
            favorites
            allPlans
        } else {
            ForEach(categories, id: \.self) { type in
                let hits = matches(type)
                if !hits.isEmpty {
                    Section(Labels.type(type, plural: true)) {
                        ForEach(hits) { entry in
                            entryLink(entry)
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var favorites: some View {
        if !model.favorites.isEmpty {
            Section("Favoriten") {
                ForEach(model.favorites, id: \.self) { fav in
                    NavigationLink(value: fav) {
                        FavoriteRow(target: fav, entry: model.entry(type: fav.type, key: fav.key))
                    }
                }
                .onDelete { model.removeFavorites(at: $0) }
            }
        }
    }

    @ViewBuilder
    private var allPlans: some View {
        if categories.isEmpty {
            Section("Alle Pläne") {
                if model.catalogLoading {
                    HStack {
                        ProgressView()
                        Text("Liste wird geladen …").foregroundStyle(.secondary)
                    }
                } else {
                    Button("Liste der Lehrkräfte, Klassen und Räume laden") {
                        Task { await model.loadCatalog(refresh: true) }
                    }
                }
            }
        } else {
            let current = categories.contains(category) ? category : categories[0]
            Section {
                Picker("Kategorie", selection: $category.animation(.snappy)) {
                    ForEach(categories, id: \.self) { Text(Labels.type($0, plural: true)).tag($0) }
                }
                .pickerStyle(.segmented)
                .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
                .listRowBackground(Color.clear)
            } header: {
                Text("Alle Pläne")
            }
            Section {
                ForEach(entries(current)) { entry in
                    entryLink(entry)
                }
            } footer: {
                if current == "ROOM" && model.roomFilter.isActive {
                    let hidden = model.catalog.filter { $0.type == "ROOM" && !model.showsRoom($0.short) }.count
                    if hidden > 0 {
                        Text(hidden == 1 ? "1 Raum ist durch den Raumfilter ausgeblendet. Ändern im Tab „Räume“ (Trichter oben)."
                                         : "\(hidden) Räume sind durch den Raumfilter ausgeblendet. Ändern im Tab „Räume“ (Trichter oben).")
                    }
                }
            }
        }
    }

    private func entryLink(_ entry: CatalogEntry) -> some View {
        NavigationLink(value: entry.target) {
            EntryRow(entry: entry)
        }
        .swipeActions(edge: .trailing) {
            Button {
                model.toggleFavorite(entry.target)
            } label: {
                Label("Favorit", systemImage: model.isFavorite(entry.target) ? "star.slash" : "star")
            }
            .tint(.yellow)
            if entry.type == "ROOM" {
                Button {
                    withAnimation { model.hideRoom(entry.short) }
                } label: {
                    Label("Ausblenden", systemImage: "eye.slash")
                }
                .tint(.gray)
            }
        }
    }
}

struct EntryRow: View {
    let entry: CatalogEntry

    var body: some View {
        HStack(spacing: 12) {
            if entry.type == "TEACHER" {
                AvatarView(text: initials(entry.title), color: Palette.color(for: entry.short), size: 32)
            } else {
                TypeIcon(type: entry.type, size: 32)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(entry.title)
                if !entry.subtitle.isEmpty {
                    Text(entry.subtitle)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
        }
    }
}

struct FavoriteRow: View {
    let target: PlanTarget
    let entry: CatalogEntry?

    var body: some View {
        if let entry {
            EntryRow(entry: entry)
        } else {
            HStack(spacing: 12) {
                TypeIcon(type: target.type, size: 32)
                VStack(alignment: .leading, spacing: 1) {
                    Text(target.title)
                    Text(Labels.type(target.type)).font(.subheadline).foregroundStyle(.secondary)
                }
            }
        }
    }
}
