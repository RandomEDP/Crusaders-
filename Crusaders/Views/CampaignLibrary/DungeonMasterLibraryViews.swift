import SwiftUI
import CrusadersKit

/// The "DM library" on the DM's campaign page: Maps, Sessions, Narrative and Players.
/// Only the DM sees it; it is saved in their private iCloud.
struct DungeonMasterLibrarySection: View {
    @Environment(AppModel.self) private var model
    let campaign: Campaign

    private var code: String { campaign.joinCode }

    var body: some View {
        let library = model.dungeonMasterLibrary(code: code)
        ThemedSection {
            NavigationLink {
                WorldMapsView(owner: .dungeonMaster(code: code))
            } label: {
                row("Maps", systemImage: "map", detail: Self.count(library.maps.count, "map"))
            }
            .accessibilityIdentifier("dmLibrary.maps")
            NavigationLink {
                DMSessionsView(code: code)
            } label: {
                row("Sessions", systemImage: "calendar", detail: "Session \(campaign.currentSession) now")
            }
            .accessibilityIdentifier("dmLibrary.sessions")
            NavigationLink {
                DMNarrativeView(code: code)
            } label: {
                row("Narrative", systemImage: "book.closed",
                    detail: Self.count(library.narrative.threads.filter { $0.status != .resolved }.count, "open thread"))
            }
            .accessibilityIdentifier("dmLibrary.narrative")
            NavigationLink {
                DMPlayersView(code: code)
            } label: {
                row("Players", systemImage: "person.3", detail: Self.count(campaign.players.count, "player"))
            }
            .accessibilityIdentifier("dmLibrary.players")
            if let problem = model.dungeonMasterLibraryProblem {
                Text(problem).font(.serif(.footnote)).foregroundStyle(Theme.crimson)
            }
        } header: {
            Text("DM library")
        } footer: {
            Text("Your maps, session notes, story plans and notes on each player. Only you can see them.")
        }
    }

    static func count(_ number: Int, _ noun: String) -> String {
        number == 1 ? "1 \(noun)" : "\(number) \(noun)s"
    }

    private func row(_ title: String, systemImage: String, detail: String) -> some View {
        HStack {
            Label(title, systemImage: systemImage)
            Spacer()
            Text(detail)
                .font(.serif(.footnote))
                .foregroundStyle(Theme.inkSoft)
        }
    }
}

// MARK: - Sessions

/// Every session so far, newest first, plus the next one to plan ahead.
struct DMSessionsView: View {
    @Environment(AppModel.self) private var model
    let code: String

    var body: some View {
        let library = model.dungeonMasterLibrary(code: code)
        let current = model.currentSession(code: code)
        List {
            ThemedSection {
                ForEach(DungeonMasterLibrary.sessionNumbers(currentSession: current), id: \.self) { session in
                    NavigationLink {
                        DMSessionView(code: code, session: session)
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            HStack {
                                Text("Session \(session)").font(.serifBold(.headline))
                                if session == current {
                                    tag("Now")
                                } else if session > current {
                                    tag("Next")
                                }
                                Spacer()
                                Text(DungeonMasterLibrarySection.count(library.pages(inSession: session).count, "page"))
                                    .font(.serif(.footnote))
                                    .foregroundStyle(Theme.inkSoft)
                            }
                            let name = library.sessionName(session)
                            if !name.isEmpty {
                                Text(name).font(.serif(.subheadline)).foregroundStyle(Theme.ink)
                            }
                        }
                    }
                    .accessibilityIdentifier("dmSessions.session.\(session)")
                }
            } footer: {
                Text("Start a new session with the New session button in the party chat. Plan the next one here before you play it.")
            }
        }
        .navigationTitle("Sessions")
        .parchmentScreen()
    }

    private func tag(_ text: String) -> some View {
        Text(text)
            .font(.serifBold(.caption))
            .foregroundStyle(Theme.parchment)
            .padding(.horizontal, 6)
            .padding(.vertical, 1)
            .background(Theme.crimson, in: Capsule())
    }
}

/// One session: its name, the plot threads planned for it, and its notes pages.
struct DMSessionView: View {
    @Environment(AppModel.self) private var model
    let code: String
    let session: Int

    @State private var name = ""
    @State private var editing: DMPageTarget?

    var body: some View {
        let library = model.dungeonMasterLibrary(code: code)
        let pages = library.pages(inSession: session)
        let planned = library.narrative.threads(plannedFor: session)
        List {
            ThemedSection {
                TextField("Name this session, e.g. The Goblin Caves", text: $name)
                    .font(.serifBold(.body))
                    .submitLabel(.done)
                    .onSubmit(saveName)
                    .onAppear { name = library.sessionName(session) }
                    .accessibilityIdentifier("dmSession.name")
            } footer: {
                Text(subtitle)
            }

            if !planned.isEmpty {
                ThemedSection("Planned for this session") {
                    ForEach(planned) { thread in
                        VStack(alignment: .leading, spacing: 2) {
                            Label(thread.title, systemImage: "scroll").font(.serifBold(.body))
                            if !thread.notes.isEmpty {
                                Text(thread.notes).font(.serif(.footnote)).foregroundStyle(Theme.inkSoft).lineLimit(3)
                            }
                        }
                        .accessibilityIdentifier("dmSession.thread")
                    }
                }
            }

            ThemedSection {
                Button {
                    saveName()
                    editing = DMPageTarget(page: nil)
                } label: {
                    Label("New notes page", systemImage: "plus")
                }
                .accessibilityIdentifier("dmSession.addPage")
                if pages.isEmpty {
                    Text("No pages yet. Add one for your prep, and another for what happened at the table.")
                        .foregroundStyle(Theme.inkSoft)
                }
                ForEach(pages) { page in
                    Button {
                        editing = DMPageTarget(page: page)
                    } label: {
                        DMPageRow(page: page, showsSession: false)
                    }
                    .buttonStyle(.plain)
                    .contentShape(Rectangle())
                    .swipeActions {
                        Button("Delete", systemImage: "trash", role: .destructive) {
                            try? model.updateDungeonMasterLibrary(code: code) { $0.deleteSessionPage(page.id) }
                        }
                    }
                    .accessibilityIdentifier("dmSession.page")
                }
            } header: {
                Text("Notes pages")
            }
        }
        .navigationTitle("Session \(session)")
        .parchmentScreen()
        .onDisappear(perform: saveName)
        .sheet(item: $editing) { target in
            DMPageEditor(heading: target.page == nil ? "New page" : "Session \(session)", page: target.page,
                         placeholder: "Encounters, scenes, what happened…") { title, text in
                try model.saveSessionPage(id: target.page?.id, title: title, text: text, session: session, code: code)
            } delete: {
                guard let page = target.page else { return }
                try? model.updateDungeonMasterLibrary(code: code) { $0.deleteSessionPage(page.id) }
            }
            .dialogHost()
        }
    }

    private var subtitle: String {
        let current = model.currentSession(code: code)
        if session > current { return "The next session. Plan it here before you play it." }
        if let start = model.sessionStart(session, code: code) {
            return "Started \(start.date.formatted(date: .abbreviated, time: .shortened))."
        }
        return session == 1 ? "The campaign's first session." : ""
    }

    private func saveName() {
        guard name != model.dungeonMasterLibrary(code: code).sessionName(session) else { return }
        try? model.updateDungeonMasterLibrary(code: code) { $0.nameSession(session, name) }
    }
}

struct DMPageTarget: Identifiable {
    let id = UUID()
    var page: DMPage?
}

struct DMPageRow: View {
    let page: DMPage
    var showsSession = true

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(page.heading).font(.serifBold(.headline)).lineLimit(1)
                Spacer()
                Text(showsSession ? "Session \(page.session)" : "\(page.wordCount) words")
                    .font(.serif(.caption))
                    .foregroundStyle(Theme.inkSoft)
            }
            if !page.title.isEmpty && !page.text.isEmpty {
                Text(page.text).font(.serif(.subheadline)).foregroundStyle(Theme.ink).lineLimit(3)
            }
        }
        .padding(.vertical, 2)
    }
}

/// Writes or changes one page: a title and as much text as the DM likes.
struct DMPageEditor: View {
    @Environment(\.dismiss) private var dismiss
    let heading: String
    let page: DMPage?
    let placeholder: String
    /// False for a page that is only text, like the story outline.
    var showsTitle = true
    let save: (_ title: String, _ text: String) throws -> Void
    var delete: (() -> Void)?

    @State private var title: String
    @State private var text: String
    @State private var errorMessage: String?

    init(heading: String, page: DMPage?, placeholder: String, showsTitle: Bool = true,
         save: @escaping (_ title: String, _ text: String) throws -> Void, delete: (() -> Void)? = nil) {
        self.heading = heading
        self.page = page
        self.placeholder = placeholder
        self.showsTitle = showsTitle
        self.save = save
        self.delete = delete
        _title = State(initialValue: page?.title ?? "")
        _text = State(initialValue: page?.text ?? "")
    }

    var body: some View {
        NavigationStack {
            Form {
                ThemedSection {
                    if showsTitle {
                        TextField("Title", text: $title)
                            .font(.serifBold(.body))
                            .accessibilityIdentifier("dmPage.title")
                    }
                    TextField(placeholder, text: $text, axis: .vertical)
                        .lineLimit(8...40)
                        .accessibilityIdentifier("dmPage.text")
                } footer: {
                    Text("\(WordCount.count(text)) words")
                }
                if let errorMessage {
                    Text(errorMessage)
                        .foregroundStyle(Theme.crimson)
                        .parchmentRow()
                        .accessibilityIdentifier("dmPage.error")
                }
                if page != nil, let delete {
                    ThemedSection {
                        Button("Delete page", systemImage: "trash", role: .destructive) {
                            delete()
                            dismiss()
                        }
                        .accessibilityIdentifier("dmPage.delete")
                    }
                }
            }
            .navigationTitle(heading)
            .navigationBarTitleDisplayMode(.inline)
            .parchmentScreen()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel", systemImage: "xmark") { dismiss() } }
                ToolbarItem(placement: .pinnedConfirmation) {
                    Button("Save", systemImage: "checkmark") { submit() }
                        .accessibilityIdentifier("dmPage.save")
                }
            }
        }
    }

    private func submit() {
        do {
            try save(title, text)
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

// MARK: - Narrative

/// The planning page: the story outline and the plot threads, grouped by where they are in the story.
struct DMNarrativeView: View {
    @Environment(AppModel.self) private var model
    let code: String

    @State private var editingOutline = false
    @State private var editingThread: PlotThread?
    @State private var editingNPC: NarrativeNPC?
    @State private var pickingLibraryNPC = false

    var body: some View {
        let narrative = model.dungeonMasterLibrary(code: code).narrative
        List {
            ThemedSection {
                Button {
                    editingOutline = true
                } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        if narrative.outline.isEmpty {
                            Label("Write the story outline", systemImage: "square.and.pencil")
                        } else {
                            Text(narrative.outline).font(.serif(.body)).foregroundStyle(Theme.ink).lineLimit(12)
                            Text("Tap to edit").font(.serif(.caption)).foregroundStyle(Theme.inkSoft)
                        }
                    }
                }
                .buttonStyle(.plain)
                .contentShape(Rectangle())
                .accessibilityIdentifier("narrative.outline")
            } header: {
                Text("Story outline")
            } footer: {
                Text("The premise, the villain and their plan, and where you want the story to go.")
            }

            npcSection(narrative)

            ThemedSection {
                Button {
                    editingThread = PlotThread(title: "", plannedSession: nil)
                } label: {
                    Label("Add a plot thread", systemImage: "plus")
                }
                .accessibilityIdentifier("narrative.addThread")
            } footer: {
                Text("Quests, schemes and secrets. Give one a session and it shows on that session's page.")
            }

            ForEach(PlotThreadStatus.allCases) { status in
                let threads = narrative.threads(status)
                if !threads.isEmpty {
                    ThemedSection(status.label) {
                        ForEach(threads) { thread in
                            Button {
                                editingThread = thread
                            } label: {
                                PlotThreadRow(thread: thread)
                            }
                            .buttonStyle(.plain)
                            .contentShape(Rectangle())
                            .swipeActions {
                                Button("Delete", systemImage: "trash", role: .destructive) {
                                    try? model.updateDungeonMasterLibrary(code: code) { $0.deleteThread(thread.id) }
                                }
                            }
                            .swipeActions(edge: .leading) {
                                if let next = status.next {
                                    Button(next.label, systemImage: "arrow.right") {
                                        try? model.updateDungeonMasterLibrary(code: code) {
                                            try $0.setStatus(next, ofThread: thread.id)
                                        }
                                    }
                                    .tint(Theme.ink)
                                }
                            }
                            .accessibilityIdentifier("narrative.thread")
                        }
                    }
                }
            }
        }
        .navigationTitle("Narrative")
        .parchmentScreen()
        .sheet(isPresented: $editingOutline) {
            DMPageEditor(heading: "Story outline", page: DMPage(title: "Story outline", text: narrative.outline, session: 1),
                         placeholder: "What is this campaign about?", showsTitle: false) { _, text in
                try model.updateDungeonMasterLibrary(code: code) { $0.setOutline(text) }
            }
            .dialogHost()
        }
        .sheet(item: $editingThread) { thread in
            PlotThreadEditor(thread: thread, sessions: sessionChoices) { saved in
                try model.updateDungeonMasterLibrary(code: code) { try $0.saveThread(saved) }
            }
            .dialogHost()
        }
        .sheet(item: $editingNPC) { npc in
            NarrativeNPCEditor(npc: npc, sessions: sessionChoices) { saved in
                try model.updateDungeonMasterLibrary(code: code) { try $0.saveNPC(saved) }
            } delete: {
                try model.updateDungeonMasterLibrary(code: code) { $0.deleteNPC(npc.id) }
            }
            .dialogHost()
        }
        .sheet(isPresented: $pickingLibraryNPC) {
            LibraryNPCPicker(alreadyAdded: Set(narrative.npcs.compactMap(\.creatureID))) { creature in
                try model.updateDungeonMasterLibrary(code: code) { try $0.saveNPC(NarrativeNPC(creature)) }
            }
            .dialogHost()
        }
    }

    /// The people in the story: written here, or brought in from the NPCs in Library > Custom creatures.
    private func npcSection(_ narrative: CampaignNarrative) -> some View {
        ThemedSection {
            ForEach(narrative.sortedNPCs) { npc in
                Button {
                    editingNPC = npc
                } label: {
                    NarrativeNPCRow(npc: npc)
                }
                .buttonStyle(.plain)
                .contentShape(Rectangle())
                .swipeActions {
                    Button("Delete", systemImage: "trash", role: .destructive) {
                        try? model.updateDungeonMasterLibrary(code: code) { $0.deleteNPC(npc.id) }
                    }
                }
                .accessibilityIdentifier("narrative.npc.\(npc.name)")
            }
            Button {
                editingNPC = NarrativeNPC(name: "")
            } label: {
                Label("Write a new NPC", systemImage: "square.and.pencil")
            }
            .buttonStyle(.borderless)
            .accessibilityIdentifier("narrative.addNPC")
            Button {
                pickingLibraryNPC = true
            } label: {
                Label("Add from Library NPCs", systemImage: "books.vertical")
            }
            .buttonStyle(.borderless)
            .accessibilityIdentifier("narrative.addLibraryNPC")
        } header: {
            Text("NPCs")
        } footer: {
            Text("Who the party will meet, what they want and where. Link one to a Library NPC to keep their stat block a tap away.")
        }
    }

    /// Sessions a thread can be planned for: from the first to a few past the next.
    private var sessionChoices: [Int] {
        Array(1...(model.currentSession(code: code) + 4))
    }
}

extension PlotThreadStatus {
    /// Where a thread goes next in the story, for the swipe button.
    var next: PlotThreadStatus? {
        switch self {
        case .planned: return .inPlay
        case .inPlay: return .resolved
        case .resolved: return nil
        }
    }
}

struct NarrativeNPCRow: View {
    let npc: NarrativeNPC

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(npc.name).font(.serifBold(.headline))
                if npc.creatureID != nil {
                    Image(systemName: "pawprint").font(.caption).foregroundStyle(Theme.inkSoft)
                        .accessibilityLabel("Has a stat block")
                }
                Spacer()
                Text(npc.attitude.label).font(.serif(.caption))
                    .foregroundStyle(npc.attitude == .hostile ? Theme.crimson : Theme.inkSoft)
            }
            let details = [npc.role, npc.session.map { "Session \($0)" }].compactMap { $0 }.filter { !$0.isEmpty }
            if !details.isEmpty {
                Text(details.joined(separator: " · ")).font(.serif(.subheadline)).foregroundStyle(Theme.inkSoft)
            }
            if !npc.notes.isEmpty {
                Text(npc.notes).font(.serif(.subheadline)).foregroundStyle(Theme.ink).lineLimit(3)
            }
        }
        .padding(.vertical, 2)
    }
}

/// Writes or changes an NPC on the Narrative page.
struct NarrativeNPCEditor: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let original: NarrativeNPC
    let sessions: [Int]
    let save: (NarrativeNPC) throws -> Void
    let delete: () throws -> Void

    @State private var name: String
    @State private var role: String
    @State private var notes: String
    @State private var attitude: NPCAttitude
    @State private var session: Int
    @State private var creatureID: String
    @State private var errorMessage: String?

    init(npc: NarrativeNPC, sessions: [Int], save: @escaping (NarrativeNPC) throws -> Void, delete: @escaping () throws -> Void) {
        self.original = npc
        self.sessions = sessions
        self.save = save
        self.delete = delete
        _name = State(initialValue: npc.name)
        _role = State(initialValue: npc.role)
        _notes = State(initialValue: npc.notes)
        _attitude = State(initialValue: npc.attitude)
        _session = State(initialValue: npc.session ?? 0)
        _creatureID = State(initialValue: npc.creatureID ?? "")
    }

    private var isNew: Bool { original.name.isEmpty }

    var body: some View {
        let catalog = model.creatureLibrary.catalog
        let libraryNPCs = catalog.customNPCs()
        NavigationStack {
            Form {
                ThemedSection {
                    TextField("Name, e.g. Mira Thornwood", text: $name)
                        .font(.serifBold(.body))
                        .accessibilityIdentifier("npc.name")
                    TextField("Who they are, e.g. Innkeeper at the Prancing Stag", text: $role)
                        .accessibilityIdentifier("npc.role")
                    TextField("What they want, what they know, secrets", text: $notes, axis: .vertical)
                        .lineLimit(4...20)
                        .accessibilityIdentifier("npc.notes")
                }
                ThemedSection {
                    Picker("Attitude", selection: $attitude) {
                        ForEach(NPCAttitude.allCases) { Text($0.label).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .accessibilityIdentifier("npc.attitude")
                    Picker("First met in", selection: $session) {
                        Text("Not decided").tag(0)
                        ForEach(allSessions, id: \.self) { Text("Session \($0)").tag($0) }
                    }
                    .accessibilityIdentifier("npc.session")
                }
                ThemedSection {
                    Picker("Stat block", selection: $creatureID) {
                        Text("None").tag("")
                        ForEach(libraryNPCs) { Text($0.name).tag($0.id) }
                        if !creatureID.isEmpty, !libraryNPCs.contains(where: { $0.id == creatureID }) {
                            Text(catalog.creature(id: creatureID)?.name ?? "No longer in the Library").tag(creatureID)
                        }
                    }
                    .accessibilityIdentifier("npc.statBlock")
                    if let creature = catalog.creature(id: creatureID) {
                        NavigationLink {
                            CreatureDetailView(creatureID: creature.id)
                        } label: {
                            Label("Open \(creature.name)'s stat block", systemImage: "pawprint")
                        }
                        .accessibilityIdentifier("npc.openStatBlock")
                    }
                } footer: {
                    Text("Pick from the NPCs in Library > Custom creatures. To bring them into a fight, add them to a battle folder on the players' side.")
                }
                if !isNew {
                    ThemedSection {
                        Button("Delete NPC", systemImage: "trash", role: .destructive) {
                            do {
                                try delete()
                                dismiss()
                            } catch {
                                errorMessage = error.localizedDescription
                            }
                        }
                        .accessibilityIdentifier("npc.delete")
                    }
                }
                if let errorMessage {
                    Text(errorMessage).foregroundStyle(Theme.crimson).parchmentRow()
                }
            }
            .navigationTitle(isNew ? "New NPC" : original.name)
            .navigationBarTitleDisplayMode(.inline)
            .parchmentScreen()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel", systemImage: "xmark") { dismiss() } }
                ToolbarItem(placement: .pinnedConfirmation) {
                    Button("Save", systemImage: "checkmark") { submit() }
                        .accessibilityIdentifier("npc.save")
                }
            }
        }
    }

    private var allSessions: [Int] {
        Array(Set(sessions + (original.session.map { [$0] } ?? []))).sorted()
    }

    private func submit() {
        var npc = original
        npc.name = name
        npc.role = role
        npc.notes = notes
        npc.attitude = attitude
        npc.session = session > 0 ? session : nil
        npc.creatureID = creatureID.isEmpty ? nil : creatureID
        do {
            try save(npc)
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

/// Picks NPCs from Library > Custom creatures to add to the Narrative page, each linked to its stat block.
struct LibraryNPCPicker: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let alreadyAdded: Set<String>
    let add: (Creature) throws -> Void

    @State private var query = ""
    @State private var added: Set<String> = []
    @State private var errorMessage: String?

    var body: some View {
        let npcs = model.creatureLibrary.catalog.customNPCs(matching: query)
        NavigationStack {
            List {
                ThemedSection {
                    if npcs.isEmpty {
                        Text(query.isEmpty ? "No NPCs in the Library yet. Make them in Library > Custom creatures > NPCs." : "No NPCs match.")
                            .foregroundStyle(Theme.inkSoft)
                    }
                    ForEach(npcs) { creature in
                        let isIn = alreadyAdded.contains(creature.id) || added.contains(creature.id)
                        Button {
                            do {
                                try add(creature)
                                added.insert(creature.id)
                                errorMessage = nil
                            } catch {
                                errorMessage = error.localizedDescription
                            }
                        } label: {
                            HStack {
                                CreatureRow(creature: creature, isEdited: false, isCustom: false)
                                    .foregroundStyle(Theme.ink)
                                Spacer()
                                Image(systemName: isIn ? "checkmark.circle.fill" : "plus.circle")
                                    .foregroundStyle(Theme.inkSoft)
                            }
                            .contentShape(Rectangle())
                        }
                        .disabled(isIn)
                        .accessibilityIdentifier("npcPicker.\(creature.id)")
                    }
                    if let errorMessage {
                        Text(errorMessage).foregroundStyle(Theme.crimson)
                    }
                } footer: {
                    Text("Tap an NPC to add them to your story. Add their role and notes after.")
                }
            }
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search NPCs")
            .navigationTitle("Library NPCs")
            .navigationBarTitleDisplayMode(.inline)
            .parchmentScreen()
            .toolbar {
                ToolbarItem(placement: .pinnedConfirmation) {
                    Button("Done", systemImage: "checkmark") { dismiss() }
                        .accessibilityIdentifier("npcPicker.done")
                }
            }
            .task { await model.creatureLibrary.refresh() }
        }
    }
}

struct PlotThreadRow: View {
    let thread: PlotThread

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(thread.title).font(.serifBold(.headline))
                Spacer()
                if let session = thread.plannedSession {
                    Text("Session \(session)").font(.serif(.caption)).foregroundStyle(Theme.inkSoft)
                }
            }
            if !thread.notes.isEmpty {
                Text(thread.notes).font(.serif(.subheadline)).foregroundStyle(Theme.ink).lineLimit(3)
            }
        }
        .padding(.vertical, 2)
    }
}

struct PlotThreadEditor: View {
    @Environment(\.dismiss) private var dismiss
    let original: PlotThread
    let sessions: [Int]
    let save: (PlotThread) throws -> Void

    @State private var title: String
    @State private var notes: String
    @State private var status: PlotThreadStatus
    @State private var session: Int
    @State private var errorMessage: String?

    init(thread: PlotThread, sessions: [Int], save: @escaping (PlotThread) throws -> Void) {
        self.original = thread
        self.sessions = sessions
        self.save = save
        _title = State(initialValue: thread.title)
        _notes = State(initialValue: thread.notes)
        _status = State(initialValue: thread.status)
        _session = State(initialValue: thread.plannedSession ?? 0)
    }

    var body: some View {
        NavigationStack {
            Form {
                ThemedSection {
                    TextField("Name, e.g. The duke's secret", text: $title)
                        .font(.serifBold(.body))
                        .accessibilityIdentifier("thread.title")
                    TextField("What happens, who's involved, how the party finds out", text: $notes, axis: .vertical)
                        .lineLimit(4...20)
                        .accessibilityIdentifier("thread.notes")
                }
                ThemedSection {
                    Picker("Status", selection: $status) {
                        ForEach(PlotThreadStatus.allCases) { Text($0.label).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .accessibilityIdentifier("thread.status")
                    Picker("Planned for", selection: $session) {
                        Text("Not decided").tag(0)
                        ForEach(allSessions, id: \.self) { Text("Session \($0)").tag($0) }
                    }
                    .accessibilityIdentifier("thread.session")
                }
                if let errorMessage {
                    Text(errorMessage).foregroundStyle(Theme.crimson).parchmentRow()
                }
            }
            .navigationTitle(original.title.isEmpty ? "New plot thread" : original.title)
            .navigationBarTitleDisplayMode(.inline)
            .parchmentScreen()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel", systemImage: "xmark") { dismiss() } }
                ToolbarItem(placement: .pinnedConfirmation) {
                    Button("Save", systemImage: "checkmark") { submit() }
                        .accessibilityIdentifier("thread.save")
                }
            }
        }
    }

    /// The choices, keeping a session planned earlier even if it's outside them.
    private var allSessions: [Int] {
        Array(Set(sessions + (original.plannedSession.map { [$0] } ?? []))).sorted()
    }

    private func submit() {
        var thread = original
        thread.title = title
        thread.notes = notes
        thread.status = status
        thread.plannedSession = session > 0 ? session : nil
        do {
            try save(thread)
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

// MARK: - Players

/// Every player in the campaign, each with the DM's private notes about them.
struct DMPlayersView: View {
    @Environment(AppModel.self) private var model
    let code: String

    var body: some View {
        if let campaign = model.campaigns.campaign(code: code) {
            let library = model.dungeonMasterLibrary(code: code)
            let former = library.formerPlayers(current: campaign.players)
            List {
                ThemedSection {
                    if campaign.players.isEmpty {
                        Text("No players yet. Share the join code to invite your party.")
                            .foregroundStyle(Theme.inkSoft)
                    }
                    ForEach(campaign.players) { player in
                        NavigationLink {
                            DMPlayerNotesView(code: code, playerID: player.id)
                        } label: {
                            HStack(spacing: 10) {
                                PictureThumbnail(picture: campaign.picture(of: player.id), systemImage: "person.crop.circle", size: 44)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(player.name).font(.serifBold(.headline))
                                    if let character = player.character {
                                        Text("\(character.name), \(character.summary)")
                                            .font(.serif(.subheadline)).foregroundStyle(Theme.inkSoft)
                                    }
                                }
                                Spacer()
                                Text(DungeonMasterLibrarySection.count(library.notes(about: player.id).count, "note"))
                                    .font(.serif(.footnote)).foregroundStyle(Theme.inkSoft)
                            }
                        }
                        .accessibilityIdentifier("dmPlayers.player.\(player.id)")
                    }
                } footer: {
                    Text("Your private notes on each player: goals, secrets, backstory hooks. Players never see them.")
                }
                if !former.isEmpty {
                    ThemedSection("Left the campaign") {
                        ForEach(former) { entry in
                            NavigationLink {
                                DMPlayerNotesView(code: code, playerID: entry.id)
                            } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(entry.notebook.playerName).font(.serifBold(.headline))
                                    if let character = entry.notebook.characterName {
                                        Text(character).font(.serif(.subheadline)).foregroundStyle(Theme.inkSoft)
                                    }
                                }
                            }
                            .accessibilityIdentifier("dmPlayers.former")
                        }
                    }
                }
            }
            .navigationTitle("Players")
            .parchmentScreen()
        } else {
            ContentUnavailableView("Campaign not found", systemImage: "person.3")
                .parchmentScreen()
        }
    }
}

/// The DM's notes about one player, newest session first.
struct DMPlayerNotesView: View {
    @Environment(AppModel.self) private var model
    let code: String
    let playerID: String

    @State private var editing: DMPageTarget?

    var body: some View {
        let campaign = model.campaigns.campaign(code: code)
        let player = campaign?.player(id: playerID)
        let library = model.dungeonMasterLibrary(code: code)
        let notebook = library.notebook(for: playerID)
        let notes = library.notes(about: playerID)
        let name = player?.name ?? notebook?.playerName ?? "Player"
        List {
            ThemedSection {
                HStack(spacing: 12) {
                    PictureThumbnail(picture: campaign?.picture(of: playerID), systemImage: "person.crop.circle", size: 56)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(name).font(.serifBold(.title3))
                        if let character = player?.character {
                            Text("\(character.name), \(character.summary)").font(.serif(.subheadline)).foregroundStyle(Theme.inkSoft)
                        } else if let character = notebook?.characterName {
                            Text(character).font(.serif(.subheadline)).foregroundStyle(Theme.inkSoft)
                        }
                    }
                }
                Button {
                    editing = DMPageTarget(page: nil)
                } label: {
                    Label("New note", systemImage: "plus")
                }
                .accessibilityIdentifier("dmPlayer.addNote")
            } footer: {
                Text("Only you can see these. New notes are marked with the session you're in.")
            }

            if notes.isEmpty {
                Text("No notes about \(name) yet.")
                    .foregroundStyle(Theme.inkSoft)
                    .parchmentRow()
            }
            ForEach(notes) { note in
                Button {
                    editing = DMPageTarget(page: note)
                } label: {
                    DMPageRow(page: note)
                }
                .buttonStyle(.plain)
                .contentShape(Rectangle())
                .parchmentRow()
                .swipeActions {
                    Button("Delete", systemImage: "trash", role: .destructive) {
                        try? model.updateDungeonMasterLibrary(code: code) { $0.deletePlayerNote(note.id, about: playerID) }
                    }
                }
                .accessibilityIdentifier("dmPlayer.note")
            }
        }
        .navigationTitle(name)
        .parchmentScreen()
        .sheet(item: $editing) { target in
            DMPageEditor(heading: target.page == nil ? "New note" : name, page: target.page,
                         placeholder: "Goals, secrets, hooks, how they're getting on…") { title, text in
                try model.savePlayerNote(id: target.page?.id, title: title, text: text, playerID: playerID, code: code)
            } delete: {
                guard let page = target.page else { return }
                try? model.updateDungeonMasterLibrary(code: code) { $0.deletePlayerNote(page.id, about: playerID) }
            }
            .dialogHost()
        }
    }
}
