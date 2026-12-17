import SwiftUI
import CrusadersKit

/// Library > Custom creatures: every creature the creator made. NPCs and mounts have sections of their own;
/// the rest sit under the creator's collapsible categories (e.g. Dinosaurs), with Uncategorised last.
/// Players see it read-only.
struct CustomCreaturesView: View {
    @Environment(AppModel.self) private var model
    @State private var query = ""
    @State private var expanded: Set<String> = []
    @State private var sheet: CustomCreatureSheet?
    @State private var deleting: String?
    @State private var errorMessage: String?

    var body: some View {
        let library = model.creatureLibrary
        let sections = library.catalog.customSections(matching: query)
        let mounts = library.catalog.customMounts(matching: query)
        let npcs = library.catalog.customNPCs(matching: query)
        let searching = !query.trimmingCharacters(in: .whitespaces).isEmpty
        List {
            if let error = library.syncError {
                ThemedSection {
                    Label(error, systemImage: "exclamationmark.icloud")
                        .font(.serif(.footnote))
                        .foregroundStyle(Theme.inkSoft)
                }
            }
            if let errorMessage {
                ThemedSection {
                    Text(errorMessage)
                        .foregroundStyle(Theme.crimson)
                        .accessibilityIdentifier("customCreatures.error")
                }
            }

            if !npcs.isEmpty || (library.isCreator && !searching) {
                npcsSection(npcs, isCreator: library.isCreator)
            }

            if !mounts.isEmpty || (library.isCreator && !searching) {
                mountsSection(mounts, isCreator: library.isCreator)
            }

            if sections.isEmpty && mounts.isEmpty && npcs.isEmpty {
                if searching {
                    ContentUnavailableView.search(text: query)
                        .listRowBackground(Color.clear)
                } else {
                    ContentUnavailableView(
                        "No custom creatures yet",
                        systemImage: "star.circle",
                        description: Text(library.isCreator
                            ? "Tap + to make a creature, an NPC or a category, such as Dinosaurs."
                            : "Creatures the creator makes for this game will show here.")
                    )
                    .listRowBackground(Color.clear)
                    .accessibilityIdentifier("customCreatures.empty")
                }
            }

            ForEach(sections) { section in
                ThemedSection {
                    if isExpanded(section.id) {
                        ForEach(section.creatures) { creature in
                            NavigationLink {
                                CreatureDetailView(creatureID: creature.id)
                            } label: {
                                CreatureRow(creature: creature, isEdited: false, isCustom: false)
                            }
                            .accessibilityIdentifier("creature.\(creature.id)")
                        }
                        if section.creatures.isEmpty {
                            Text("No creatures in this category yet.")
                                .font(.serif(.subheadline))
                                .foregroundStyle(Theme.inkSoft)
                        }
                        if library.isCreator {
                            Button {
                                sheet = .newCreature(category: section.category)
                            } label: {
                                Label(section.category.map { "Add a creature to \($0)" } ?? "Add a creature",
                                      systemImage: "plus.circle")
                            }
                            .buttonStyle(.borderless)
                            .contentShape(Rectangle())
                            .accessibilityIdentifier("customCreatures.addTo.\(headerID(section))")
                            if let category = section.category {
                                Button {
                                    sheet = .rename(category)
                                } label: {
                                    Label("Rename category", systemImage: "pencil")
                                }
                                .buttonStyle(.borderless)
                                .contentShape(Rectangle())
                                .accessibilityIdentifier("customCreatures.rename.\(category)")
                                Button(role: .destructive) {
                                    deleting = category
                                } label: {
                                    Label("Delete category", systemImage: "trash")
                                }
                                .buttonStyle(.borderless)
                                .contentShape(Rectangle())
                                .accessibilityIdentifier("customCreatures.delete.\(category)")
                            }
                        }
                    }
                } header: {
                    CategoryHeader(
                        section: section,
                        identifier: headerID(section),
                        isExpanded: isExpanded(section.id),
                        canEdit: library.isCreator && section.category != nil,
                        toggle: { toggle(section.id) },
                        rename: { if let category = section.category { sheet = .rename(category) } },
                        delete: { deleting = section.category }
                    )
                }
            }

            if library.isCreator && !sections.isEmpty && !searching {
                ThemedSection {
                } footer: {
                    Text("Open a category to rename or delete it, or long-press its name. Deleting a category keeps its creatures under Uncategorised.")
                }
            }
        }
        .searchable(text: $query, prompt: "Search custom creatures")
        .navigationTitle("Custom creatures")
        .parchmentScreen()
        .toolbar {
            if library.isCreator {
                ToolbarItem(placement: .topBarLeading) {
                    Menu {
                        Button {
                            sheet = .newCreature(category: nil)
                        } label: {
                            Label("New creature", systemImage: "pawprint")
                        }
                        .accessibilityIdentifier("customCreatures.newCreature")
                        Button {
                            sheet = .newNPC
                        } label: {
                            Label("New NPC", systemImage: "person.crop.circle.badge.plus")
                        }
                        .accessibilityIdentifier("customCreatures.newNPC")
                        Button {
                            sheet = .newMount
                        } label: {
                            Label("New mount", systemImage: "figure.equestrian.sports")
                        }
                        .accessibilityIdentifier("customCreatures.newMount")
                        Button {
                            sheet = .newCategory
                        } label: {
                            Label("New category", systemImage: "folder.badge.plus")
                        }
                        .accessibilityIdentifier("customCreatures.newCategory")
                    } label: {
                        Label("Add", systemImage: "plus")
                    }
                    .accessibilityIdentifier("customCreatures.add")
                }
            }
        }
        .sheet(item: $sheet) { sheet in
            switch sheet {
            case .newCreature(let category):
                CreatureEditorView(creature: .newCustom(category: category), isNew: true)
                    .dialogHost()
            case .newMount:
                CreatureEditorView(creature: .newMount(), isNew: true)
                    .dialogHost()
            case .newNPC:
                CreatureEditorView(creature: .newNPC(), isNew: true)
                    .dialogHost()
            case .newCategory:
                NameEntrySheet(title: "New category", placeholder: "e.g. Dinosaurs or Yuan-ti", confirmTitle: "Create") { name in
                    let category = try await model.creatureLibrary.addCategory(named: name)
                    expanded.insert(category)
                }
                .dialogHost()
            case .rename(let old):
                NameEntrySheet(title: "Rename \(old)", placeholder: "Category name", confirmTitle: "Rename", initial: old) { name in
                    let category = try await model.creatureLibrary.renameCategory(old, to: name)
                    if expanded.remove(old) != nil { expanded.insert(category) }
                }
                .dialogHost()
            }
        }
        .themedDialog(isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } })) {
            let name = deleting ?? ""
            return ThemedDialog(
                title: "Delete \(name)?",
                message: "The category goes for everyone. Its creatures stay, under Uncategorised.",
                systemImage: "trash",
                buttons: [DialogButton(title: "Delete category", role: .destructive,
                                       identifier: "customCreatures.confirmDelete") {
                    delete(name)
                }]
            )
        }
        .overlay(alignment: .top) {
            if library.isLoading && library.catalog.entries.isEmpty {
                ProgressView().padding(.top, 8)
            }
        }
        .task { await library.refresh() }
        .refreshable { await library.refresh() }
    }

    private func headerID(_ section: CustomCreatureSection) -> String {
        section.category ?? "uncategorised"
    }

    /// Searching opens every header so matches are visible.
    private func isExpanded(_ id: String) -> Bool {
        !query.trimmingCharacters(in: .whitespaces).isEmpty || expanded.contains(id)
    }

    private func toggle(_ id: String) {
        withAnimation {
            if expanded.contains(id) {
                expanded.remove(id)
            } else {
                expanded.insert(id)
            }
        }
    }

    private func delete(_ name: String) {
        Task {
            do {
                try await model.creatureLibrary.deleteCategory(name)
                errorMessage = nil
                // Open Uncategorised, where its creatures went.
                expanded.remove(name)
                expanded.insert("")
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
}

extension CustomCreaturesView {
    /// Every NPC the creator made, on its own above the categories. The DM brings these into fights on the
    /// players' side and onto the Narrative page of their DM library.
    fileprivate func npcsSection(_ npcs: [Creature], isCreator: Bool) -> some View {
        ThemedSection {
            ForEach(npcs) { creature in
                NavigationLink {
                    CreatureDetailView(creatureID: creature.id)
                } label: {
                    CreatureRow(creature: creature, isEdited: false, isCustom: false)
                }
                .accessibilityIdentifier("creature.\(creature.id)")
            }
            if npcs.isEmpty {
                Text("No NPCs yet.")
                    .font(.serif(.subheadline))
                    .foregroundStyle(Theme.inkSoft)
            }
            if isCreator {
                Button {
                    sheet = .newNPC
                } label: {
                    Label("Add an NPC", systemImage: "plus.circle")
                }
                .buttonStyle(.borderless)
                .contentShape(Rectangle())
                .accessibilityIdentifier("customCreatures.addNPC")
            }
        } header: {
            Text("NPCs")
        } footer: {
            Text("Named people for your stories. In a battle folder the DM can add them to a fight on the players' side or against them.")
        }
    }

    /// Every mount the creator made, on its own above the categories. The DM gives these to a campaign's group.
    fileprivate func mountsSection(_ mounts: [Creature], isCreator: Bool) -> some View {
        ThemedSection {
            ForEach(mounts) { creature in
                NavigationLink {
                    CreatureDetailView(creatureID: creature.id)
                } label: {
                    CreatureRow(creature: creature, isEdited: false, isCustom: false)
                }
                .accessibilityIdentifier("creature.\(creature.id)")
            }
            if isCreator {
                Button {
                    sheet = .newMount
                } label: {
                    Label("Add a mount", systemImage: "plus.circle")
                }
                .buttonStyle(.borderless)
                .contentShape(Rectangle())
                .accessibilityIdentifier("customCreatures.addMount")
            }
        } header: {
            Text("Mounts")
        } footer: {
            Text("Mounts level up with XP. In a campaign, the DM gives them to the group from the Mounts tab.")
        }
    }
}

/// What the Custom creatures screen has open in a sheet.
private enum CustomCreatureSheet: Identifiable {
    case newCreature(category: String?)
    case newMount
    case newNPC
    case newCategory
    case rename(String)

    var id: String {
        switch self {
        case .newCreature(let category): return "creature:\(category ?? "")"
        case .newMount: return "mount"
        case .newNPC: return "npc"
        case .newCategory: return "category"
        case .rename(let name): return "rename:\(name)"
        }
    }
}

private struct CategoryHeader: View {
    let section: CustomCreatureSection
    let identifier: String
    let isExpanded: Bool
    let canEdit: Bool
    let toggle: () -> Void
    let rename: () -> Void
    let delete: () -> Void

    var body: some View {
        Button(action: toggle) {
            HStack {
                Label(section.title, systemImage: section.category == nil ? "tray" : "folder")
                    .font(.gothic(.title3))
                Spacer()
                Text("\(section.creatures.count)").foregroundStyle(Theme.inkSoft)
                Image(systemName: "chevron.right")
                    .rotationEffect(.degrees(isExpanded ? 90 : 0))
                    .foregroundStyle(Theme.inkSoft)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .textCase(nil)
        .contextMenu {
            if canEdit {
                Button(action: rename) {
                    Label("Rename category", systemImage: "pencil")
                }
                .accessibilityIdentifier("customCreatures.rename")
                Button(role: .destructive, action: delete) {
                    Label("Delete category", systemImage: "trash")
                }
                .accessibilityIdentifier("customCreatures.delete")
            }
        }
        .accessibilityIdentifier("customCreatures.header.\(identifier)")
        .accessibilityValue(isExpanded ? "Expanded" : "Collapsed")
    }
}

#Preview {
    NavigationStack { CustomCreaturesView() }.environment(AppModel())
}
