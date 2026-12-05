import SwiftUI
import UIKit
import CrusadersKit

/// One campaign chat: the party chat, or a private chat between the DM and one player.
/// The DM can also narrate: send a line as the story, with no name, e.g. "You hear a voice in your head call your name."
struct CampaignChatView: View {
    let code: String
    let channel: ChatChannel
    /// True when shown beside another view (the campaign screen on a big display), so it sets no title of its own.
    var isEmbedded = false

    /// How often an open chat checks for new messages.
    static let refreshInterval: Duration = .seconds(10)

    @Environment(AppModel.self) private var model
    @Environment(\.dialogs) private var dialogs
    @State private var sending = false
    @State private var startingSession = false
    @State private var errorMessage: String?

    var body: some View {
        let manager = model.campaigns
        if let campaign = manager.campaign(code: code), campaign.canUse(channel, memberID: manager.me.id) {
            let me = manager.me
            let messages = model.chat.messages(in: channel, campaign: campaign, viewer: me)
            ScrollViewReader { proxy in
                List {
                    ThemedSection {
                        Label(campaign.chatAudience(channel, for: me.id),
                              systemImage: channel == .party ? "person.3" : "lock")
                            .font(.serif(.footnote))
                            .foregroundStyle(Theme.inkSoft)
                            .accessibilityIdentifier("chat.audience")
                        sessionRow(campaign: campaign, isDM: campaign.role(of: me.id) == .dungeonMaster)
                        if let problem = model.chat.problem(in: channel, campaign: campaign) {
                            Text(problem)
                                .font(.serif(.footnote))
                                .foregroundStyle(Theme.crimson)
                                .accessibilityIdentifier("chat.problem")
                        }
                    }

                    if messages.isEmpty {
                        Text("No messages yet.")
                            .foregroundStyle(Theme.inkSoft)
                            .parchmentRow()
                    }
                    ForEach(campaign.chatTimeline(messages)) { item in
                        switch item {
                        case .message(let message):
                            Group {
                                if let map = message.sharedMap {
                                    SharedMapRow(message: message, map: map, code: code,
                                                 isMine: message.senderID == me.id)
                                } else {
                                    ChatMessageRow(message: message, isMine: message.senderID == me.id)
                                }
                            }
                            .id(message.id)
                            .parchmentRow()
                        case .sessionDivider(let start):
                            SessionDividerRow(start: start)
                                .parchmentRow()
                        }
                    }
                }
                .onChange(of: messages.last?.id) {
                    if let last = messages.last?.id {
                        withAnimation { proxy.scrollTo(last, anchor: .bottom) }
                    }
                }
            }
            .safeAreaInset(edge: .bottom) {
                composer(campaign: campaign, me: me)
            }
            .chatTitle(isEmbedded ? nil : campaign.chatTitle(channel, for: me.id))
            .parchmentScreen()
            .refreshable {
                await model.chat.load(channel, campaign: campaign, viewer: me)
                model.updateSharedMapCopies(code: code)
            }
            .task(id: channel) {
                while !Task.isCancelled {
                    await model.chat.load(channel, campaign: campaign, viewer: me)
                    // Maps the player already added follow the DM's newest version by themselves.
                    model.updateSharedMapCopies(code: code)
                    try? await Task.sleep(for: Self.refreshInterval)
                }
            }
        } else {
            ContentUnavailableView("Chat not available", systemImage: "lock",
                                   description: Text(ChatError.notAllowed.localizedDescription))
                .parchmentScreen()
        }
    }

    /// The session counter, and for the DM the "New session" button.
    @ViewBuilder
    private func sessionRow(campaign: Campaign, isDM: Bool) -> some View {
        HStack {
            Label("Session \(campaign.currentSession)", systemImage: "calendar")
                .font(.serifBold(.subheadline))
                .accessibilityIdentifier("chat.session")
            Spacer()
            if isDM {
                Button {
                    confirmNewSession(campaign)
                } label: {
                    Label("New session", systemImage: "plus.circle")
                        .font(.serif(.subheadline))
                }
                .buttonStyle(.bordered)
                .disabled(startingSession)
                .accessibilityIdentifier("chat.newSession")
            }
        }
    }

    private func confirmNewSession(_ campaign: Campaign) {
        let next = campaign.currentSession + 1
        dialogs.present(ThemedDialog(
            title: "Start session \(next)?",
            message: "A line goes under this session's messages in every chat, and everyone's notes word count starts again.",
            systemImage: "calendar.badge.plus",
            buttons: [DialogButton(title: "Start session \(next)", role: .primary, identifier: "dialog.startSession") {
                Task { await startNewSession(campaign) }
            }],
            identifier: "dialog.newSession"
        ))
    }

    private func startNewSession(_ campaign: Campaign) async {
        guard !startingSession else { return }
        startingSession = true
        defer { startingSession = false }
        do {
            try await model.startNewSession(inCampaign: campaign.joinCode)
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// The unsent message lives in the chat model, not here: folding or unfolding iPhone Duo
    /// re-lays out the screen while the app runs, and view state can be rebuilt.
    private func draftBinding(_ campaign: Campaign) -> Binding<CampaignChat.Draft> {
        Binding(
            get: { model.chat.draft(in: channel, campaign: campaign) },
            set: { model.chat.setDraft($0, in: channel, campaign: campaign) }
        )
    }

    private func composer(campaign: Campaign, me: CampaignMember) -> some View {
        let binding = draftBinding(campaign)
        let draft = binding.wrappedValue.text
        let narrate = binding.wrappedValue.narrate
        let isDM = campaign.role(of: me.id) == .dungeonMaster
        let canSend = !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !sending
        return VStack(alignment: .leading, spacing: 8) {
            if let errorMessage {
                Text(errorMessage)
                    .font(.serif(.footnote))
                    .foregroundStyle(Theme.crimson)
                    .accessibilityIdentifier("chat.error")
            }
            if isDM {
                Button {
                    binding.wrappedValue.narrate.toggle()
                } label: {
                    Label(narrate ? "Narrating: sent as the story, no name" : "Narrate",
                          systemImage: narrate ? "scroll.fill" : "scroll")
                        .font(.serif(.subheadline))
                }
                .buttonStyle(.borderless)
                .accessibilityIdentifier("chat.narrate")
                .accessibilityAddTraits(narrate ? .isSelected : [])
            }
            HStack(spacing: 8) {
                TextField(narrate ? "What do they see, hear or feel?" : "Message", text: binding.text)
                    .textFieldStyle(.roundedBorder)
                    .submitLabel(.send)
                    .onSubmit { Task { await send(campaign: campaign, me: me) } }
                    .accessibilityIdentifier("chat.field")
                Button {
                    Task { await send(campaign: campaign, me: me) }
                } label: {
                    Image(systemName: "paperplane.fill")
                        .font(.title3)
                }
                .disabled(!canSend)
                .accessibilityLabel("Send")
                .accessibilityIdentifier("chat.send")
            }
        }
        // A fixed strip we draw ourselves: keep it out of the fold and away from the cameras.
        .clearOfReservedRegions()
        .padding(.horizontal)
        .padding(.vertical, 10)
        .background(Theme.parchment.opacity(0.97))
        .overlay(alignment: .top) {
            Rectangle().fill(Theme.rule.opacity(0.5)).frame(height: 1)
        }
    }

    private func send(campaign: Campaign, me: CampaignMember) async {
        guard !sending else { return }
        sending = true
        defer { sending = false }
        let draft = model.chat.draft(in: channel, campaign: campaign)
        do {
            try await model.chat.send(draft.text, narration: draft.narrate, in: channel, campaign: campaign, as: me)
            model.chat.setDraft(.init(), in: channel, campaign: campaign)
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

/// The line the DM's "New session" draws under the last session's messages.
struct SessionDividerRow: View {
    let start: SessionStart

    var body: some View {
        HStack(spacing: 10) {
            Rectangle().fill(Theme.crimson.opacity(0.6)).frame(height: 1)
            Text(start.title)
                .font(.gothic(.headline))
                .foregroundStyle(Theme.crimson)
                .fixedSize()
            Rectangle().fill(Theme.crimson.opacity(0.6)).frame(height: 1)
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(start.title) started")
        .accessibilityIdentifier("chat.sessionDivider")
    }
}

/// One message: the sender's name and text, or narration in italics with no name.
struct ChatMessageRow: View {
    let message: ChatMessage
    let isMine: Bool

    var body: some View {
        if message.isNarration {
            VStack(alignment: .leading, spacing: 2) {
                Text("Narration")
                    .font(.serif(.caption))
                    .foregroundStyle(Theme.inkSoft)
                Text(message.text)
                    .font(.serifItalic(.body))
                    .accessibilityIdentifier("chat.narration")
            }
        } else {
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text(isMine ? "You" : message.senderName)
                        .font(.serifBold(.subheadline))
                        .foregroundStyle(isMine ? Theme.crimson : Theme.ink)
                    Spacer()
                    Text(message.sentAt, style: .time)
                        .font(.serif(.caption))
                        .foregroundStyle(Theme.inkSoft)
                }
                Text(message.text)
                    .accessibilityIdentifier("chat.message")
            }
        }
    }
}

/// A map the DM sent: its picture, and for players "Add to my maps" (or "Update my copy").
struct SharedMapRow: View {
    let message: ChatMessage
    let map: SharedMap
    let code: String
    let isMine: Bool

    @Environment(AppModel.self) private var model
    @State private var errorMessage: String?
    @State private var showingMap = false

    var body: some View {
        let status = model.status(of: map, code: code)
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(isMine ? "You" : message.senderName)
                    .font(.serifBold(.subheadline))
                    .foregroundStyle(isMine ? Theme.crimson : Theme.ink)
                Spacer()
                Text(message.sentAt, style: .time)
                    .font(.serif(.caption))
                    .foregroundStyle(Theme.inkSoft)
            }
            Label(isMine ? "You sent the map \u{201C}\(map.title)\u{201D}" : "Sent the map \u{201C}\(map.title)\u{201D}",
                  systemImage: "map")
                .font(.serif(.body))
                .accessibilityIdentifier("chat.map.title")
            if let image = UIImage(data: map.picture) {
                Button {
                    showingMap = true
                } label: {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFit()
                        .frame(maxHeight: 180)
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                        .overlay { RoundedRectangle(cornerRadius: 6).stroke(Theme.rule, lineWidth: 1) }
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Open the map \(map.title)")
                .accessibilityIdentifier("chat.map.picture")
            }
            switch status {
            case .notAdded, .updateAvailable:
                Button {
                    add()
                } label: {
                    Label(status == .notAdded ? "Add to my maps" : "Update my copy",
                          systemImage: status == .notAdded ? "plus.circle" : "arrow.triangle.2.circlepath")
                        .font(.serif(.subheadline))
                }
                .buttonStyle(.borderedProminent)
                .tint(Theme.crimson)
                .accessibilityIdentifier("chat.map.add")
            case .added:
                Label("In your maps", systemImage: "checkmark.circle")
                    .font(.serif(.subheadline))
                    .foregroundStyle(Theme.inkSoft)
                    .accessibilityIdentifier("chat.map.added")
            case .unavailable:
                EmptyView()
            }
            if let errorMessage {
                Text(errorMessage)
                    .font(.serif(.footnote))
                    .foregroundStyle(Theme.crimson)
                    .accessibilityIdentifier("chat.map.error")
            }
        }
        .fullScreenCover(isPresented: $showingMap) {
            SharedMapPreview(map: map)
        }
    }

    private func add() {
        do {
            try model.addSharedMap(map, code: code)
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

/// A sent map at full size, before it's added.
private struct SharedMapPreview: View {
    let map: SharedMap
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Group {
                if let image = UIImage(data: map.picture) {
                    ScrollView([.horizontal, .vertical]) {
                        Image(uiImage: image).resizable().scaledToFit().frame(minWidth: 320)
                    }
                }
            }
            .navigationTitle(map.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }.accessibilityIdentifier("chat.map.done")
                }
            }
            .parchmentScreen()
        }
    }
}

private extension View {
    /// The chat's title, or none when it sits beside another screen that already has one.
    @ViewBuilder
    func chatTitle(_ title: String?) -> some View {
        if let title {
            navigationTitle(title).navigationBarTitleDisplayMode(.inline)
        } else {
            self
        }
    }
}
