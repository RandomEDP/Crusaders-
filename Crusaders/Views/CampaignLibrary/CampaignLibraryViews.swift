import SwiftUI
import CrusadersKit

/// The "Campaign library" part of a character's profile: maps, creatures, characters and notes.
/// Only shown when the character sheet is opened from a campaign the character plays in.
struct CampaignLibrarySection: View {
    @Environment(AppModel.self) private var model
    let characterID: PlayerCharacter.ID
    let code: String

    var body: some View {
        if let campaign = model.libraryCampaign(for: characterID, code: code) {
            let library = model.campaignLibrary(for: characterID, code: code)
            ThemedSection {
                NavigationLink {
                    WorldMapsView(owner: .character(characterID, code: code))
                } label: {
                    row("Maps", systemImage: "map", detail: count(library.maps.count, "map"))
                }
                .accessibilityIdentifier("library.maps")
                ForEach(LibraryShelf.allCases) { shelf in
                    NavigationLink {
                        LibraryShelfView(characterID: characterID, code: code, shelf: shelf)
                    } label: {
                        row(shelf.label, systemImage: Self.icon(shelf), detail: detail(shelf, library: library, campaign: campaign))
                    }
                    .accessibilityIdentifier("library.\(shelf.rawValue)")
                }
            } header: {
                Text("Campaign library")
            } footer: {
                Text("What \(model.character(id: characterID)?.name ?? "your character") knows of \(campaign.name)'s world. Only you can see it.")
            }
        }
    }

    static func icon(_ shelf: LibraryShelf) -> String {
        switch shelf {
        case .creatures: return "pawprint"
        case .characters: return "person.2"
        case .notes: return "note.text"
        }
    }

    private func detail(_ shelf: LibraryShelf, library: CampaignLibrary, campaign: Campaign) -> String {
        switch shelf {
        case .creatures: return count(library.creatures.count, "creature")
        case .characters: return count(library.characters.count, "character")
        case .notes:
            guard let limits = model.libraryLimits(for: characterID, code: code) else { return "" }
            let left = library.notesWordsLeft(inSession: campaign.currentSession, limits: limits)
            return "Session \(campaign.currentSession): \(left) words left"
        }
    }

    private func count(_ number: Int, _ noun: String) -> String {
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

// MARK: - Creatures, characters and notes

/// One written section: creatures, characters or notes, newest session first for notes.
struct LibraryShelfView: View {
    @Environment(AppModel.self) private var model
    let characterID: PlayerCharacter.ID
    let code: String
    let shelf: LibraryShelf

    @State private var editing: EditorTarget?

    struct EditorTarget: Identifiable {
        let id = UUID()
        var entry: LibraryEntry?
    }

    var body: some View {
        let library = model.campaignLibrary(for: characterID, code: code)
        let entries = sorted(library.entries(shelf))
        let session = model.currentSession(code: code)
        List {
            ThemedSection {
                if let limits = model.libraryLimits(for: characterID, code: code) {
                    Text(limits.explanation(for: shelf))
                        .font(.serif(.footnote))
                        .accessibilityIdentifier("library.limit")
                    if shelf == .notes {
                        let left = library.notesWordsLeft(inSession: session, limits: limits)
                        Label("Session \(session): \(left) of \(limits.notesWordsPerSession) words left",
                              systemImage: "hourglass")
                            .font(.serifBold(.subheadline))
                            .accessibilityIdentifier("library.wordsLeft")
                    }
                }
                Button {
                    editing = EditorTarget(entry: nil)
                } label: {
                    Label(addTitle, systemImage: "plus")
                }
                .accessibilityIdentifier("library.add")
            }

            if entries.isEmpty {
                Text(emptyText)
                    .foregroundStyle(Theme.inkSoft)
                    .parchmentRow()
            }
            ForEach(entries) { entry in
                Button {
                    editing = EditorTarget(entry: entry)
                } label: {
                    LibraryEntryRow(entry: entry, shelf: shelf)
                }
                .buttonStyle(.plain)
                .contentShape(Rectangle())
                .parchmentRow()
                .swipeActions {
                    Button("Delete", systemImage: "trash", role: .destructive) {
                        try? model.updateCampaignLibrary(for: characterID, code: code) { library, _ in
                            library.deleteEntry(id: entry.id, from: shelf)
                        }
                    }
                }
                .accessibilityIdentifier("library.entry")
            }
        }
        .navigationTitle(shelf.label)
        .parchmentScreen()
        .sheet(item: $editing) { target in
            LibraryEntryEditor(characterID: characterID, code: code, shelf: shelf, entry: target.entry)
                .dialogHost()
        }
    }

    private var addTitle: String {
        switch shelf {
        case .creatures: return "Add a creature"
        case .characters: return "Add a character"
        case .notes: return "Write a note"
        }
    }

    private var emptyText: String {
        switch shelf {
        case .creatures: return "No creatures yet. Add the ones you meet, with what you learn about them."
        case .characters: return "No characters yet. Add the people you meet on your travels."
        case .notes: return "No notes yet. Write down what you want to remember."
        }
    }

    private func sorted(_ entries: [LibraryEntry]) -> [LibraryEntry] {
        switch shelf {
        case .notes:
            return entries.sorted { ($0.session, $0.updatedAt) > ($1.session, $1.updatedAt) }
        case .creatures, .characters:
            return entries.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
        }
    }
}

struct LibraryEntryRow: View {
    let entry: LibraryEntry
    let shelf: LibraryShelf

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(heading)
                    .font(.serifBold(.headline))
                Spacer()
                Text(shelf == .notes ? "Session \(entry.session)" : "\(entry.wordCount) words")
                    .font(.serif(.caption))
                    .foregroundStyle(Theme.inkSoft)
            }
            if !entry.text.isEmpty {
                Text(entry.text)
                    .font(.serif(.subheadline))
                    .foregroundStyle(Theme.ink)
                    .lineLimit(3)
            }
        }
        .padding(.vertical, 2)
    }

    private var heading: String {
        if !entry.title.isEmpty { return entry.title }
        return "Note"
    }
}

/// Writes or changes one entry, with a live word count against the limit.
struct LibraryEntryEditor: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let characterID: PlayerCharacter.ID
    let code: String
    let shelf: LibraryShelf
    let entry: LibraryEntry?

    @State private var title: String
    @State private var text: String
    @State private var errorMessage: String?

    init(characterID: PlayerCharacter.ID, code: String, shelf: LibraryShelf, entry: LibraryEntry?) {
        self.characterID = characterID
        self.code = code
        self.shelf = shelf
        self.entry = entry
        _title = State(initialValue: entry?.title ?? "")
        _text = State(initialValue: entry?.text ?? "")
    }

    var body: some View {
        NavigationStack {
            Form {
                ThemedSection {
                    TextField(shelf.titleLabel, text: $title)
                        .font(.serifBold(.body))
                        .accessibilityIdentifier("libraryEditor.title")
                    TextField(placeholder, text: $text, axis: .vertical)
                        .lineLimit(6...20)
                        .accessibilityIdentifier("libraryEditor.text")
                } footer: {
                    Text(wordCountText)
                        .foregroundStyle(isOverLimit ? Theme.crimson : Theme.inkSoft)
                        .accessibilityIdentifier("libraryEditor.words")
                }
                if let errorMessage {
                    Text(errorMessage)
                        .foregroundStyle(Theme.crimson)
                        .parchmentRow()
                        .accessibilityIdentifier("libraryEditor.error")
                }
            }
            .navigationTitle(entry == nil ? newTitle : "Edit")
            .navigationBarTitleDisplayMode(.inline)
            .parchmentScreen()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel", systemImage: "xmark") { dismiss() } }
                ToolbarItem(placement: .pinnedConfirmation) {
                    Button("Save", systemImage: "checkmark") { save() }
                        .disabled(isOverLimit)
                        .accessibilityIdentifier("libraryEditor.save")
                }
            }
        }
    }

    private var newTitle: String {
        switch shelf {
        case .creatures: return "New creature"
        case .characters: return "New character"
        case .notes: return "New note"
        }
    }

    private var placeholder: String {
        switch shelf {
        case .creatures: return "What do you know about it?"
        case .characters: return "Who are they? Where did you meet them?"
        case .notes: return "What do you want to remember?"
        }
    }

    private var words: Int { WordCount.count(text) }

    /// Most words this entry can have.
    private var limit: Int? {
        guard let limits = model.libraryLimits(for: characterID, code: code) else { return nil }
        if let fixed = limits.words(for: shelf) { return fixed }
        // Notes: an earlier session's note can't grow; this session's share what's left.
        let session = model.currentSession(code: code)
        if let entry, entry.session != session { return entry.wordCount }
        let library = model.campaignLibrary(for: characterID, code: code)
        let usedByOthers = library.notesWords(inSession: session) - (entry?.wordCount ?? 0)
        return max(0, limits.notesWordsPerSession - usedByOthers)
    }

    private var isOverLimit: Bool { limit.map { words > $0 } ?? false }

    private var wordCountText: String {
        guard let limit else { return "\(words) words" }
        if shelf == .notes, let entry, entry.session != model.currentSession(code: code) {
            return "\(words) of \(limit) words. Notes from session \(entry.session) can be corrected but not made longer."
        }
        return shelf == .notes ? "\(words) of \(limit) words left this session" : "\(words) of \(limit) words"
    }

    private func save() {
        do {
            try model.saveLibraryEntry(id: entry?.id, title: title, text: text, in: shelf,
                                       characterID: characterID, code: code)
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
