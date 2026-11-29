import SwiftUI
import CrusadersKit

/// What the DM is doing with the campaign's own items.
enum CampaignItemRoute: Identifiable {
    /// Picking a Library or campaign item to copy.
    case template
    /// Making or changing an item. `simple` items only have a name, description and value.
    case edit(EquipmentItem, isNew: Bool, simple: Bool)

    var id: String {
        switch self {
        case .template: return "template"
        case .edit(let item, _, _): return "edit-\(item.id)"
        }
    }
}

/// The DM's list of items made for this campaign, in the Inventory tab, with buttons to make more.
/// These items are saved in this campaign only, never in Library > Items.
struct CampaignItemsSection: View {
    let campaign: Campaign
    /// Shown as a sheet by the campaign screen itself: a sheet on a List row only works while that row is on screen.
    @Binding var route: CampaignItemRoute?

    var body: some View {
        let items = campaign.customItems
        ThemedSection {
            if items.isEmpty {
                Text("No items of your own yet.")
                    .foregroundStyle(Theme.inkSoft)
            }
            ForEach(items) { item in
                Button {
                    route = .edit(item, isNew: false, simple: CustomItems.isSimple(item))
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.name).foregroundStyle(Theme.ink)
                        let summary = item.summary
                        Text(summary.isEmpty ? item.category.title : summary)
                            .font(.serif(.caption))
                            .foregroundStyle(Theme.inkSoft)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .accessibilityIdentifier("campaignItems.row")
            }
            // Plain rows rather than a menu, so every way of making an item is in plain sight.
            newItemButton("New simple item (name, description, value)", systemImage: "diamond",
                          id: "campaignItems.newSimple") {
                route = .edit(CustomItems.simple(), isNew: true, simple: true)
            }
            newItemButton("New item copied from another", systemImage: "doc.on.doc", id: "campaignItems.copy") {
                route = .template
            }
            newItemButton("New weapon from scratch", systemImage: "hammer", id: "campaignItems.newWeapon") {
                route = .edit(CustomItems.blankWeapon(), isNew: true, simple: false)
            }
            newItemButton("New armour from scratch", systemImage: "shield", id: "campaignItems.newArmour") {
                route = .edit(CustomItems.blankArmour(), isNew: true, simple: false)
            }
            newItemButton("New other item with stats", systemImage: "sparkles", id: "campaignItems.newOther") {
                route = .edit(EquipmentItem(id: CustomItems.newID(), name: "", category: .gear,
                                            group: CustomItems.defaultGroup), isNew: true, simple: false)
            }
        } header: {
            Text("Campaign items")
        } footer: {
            Text("Items you make here belong to this campaign only, not the Library. Give them to characters with Add item.")
        }
    }

    /// The sheet for `route`: picking an item to copy, or one of the editors.
    @ViewBuilder
    static func sheet(for route: CampaignItemRoute, campaign: Campaign, show: @escaping (CampaignItemRoute) -> Void) -> some View {
        switch route {
        case .template:
            ItemTemplatePicker(campaignItems: campaign.customItems) { template in
                show(.edit(CustomItems.copy(of: template), isNew: true, simple: false))
            }
        case .edit(let item, let isNew, let simple):
            if simple {
                SimpleItemEditor(item: item, isNew: isNew, code: campaign.joinCode)
            } else {
                CampaignItemEditor(item: item, isNew: isNew, code: campaign.joinCode)
            }
        }
    }

    private func newItemButton(_ title: String, systemImage: String, id: String,
                               action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: systemImage)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
        }
        .accessibilityIdentifier(id)
    }
}

/// A simple campaign item: a name, a description and a value, e.g.
/// Scorpion claw: "A hard and tough material a skilled craftsman can use in armour and weapons." 3 sp.
struct SimpleItemEditor: View {
    let isNew: Bool
    let code: String

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var draft: EquipmentItem
    @State private var amount: String
    @State private var coin: Coin
    @State private var errorMessage: String?
    @State private var isSaving = false
    @State private var confirmingDelete = false

    init(item: EquipmentItem, isNew: Bool, code: String) {
        self.isNew = isNew
        self.code = code
        _draft = State(initialValue: item)
        _amount = State(initialValue: item.cost.map { String($0.amount) } ?? "")
        _coin = State(initialValue: item.cost?.coin ?? .sp)
    }

    var body: some View {
        NavigationStack {
            Form {
                if let errorMessage {
                    ThemedSection {
                        Text(errorMessage)
                            .foregroundStyle(Theme.crimson)
                            .accessibilityIdentifier("simpleItem.error")
                    }
                }
                ThemedSection("Name") {
                    TextField("e.g. Scorpion claw", text: $draft.name)
                        .accessibilityIdentifier("simpleItem.name")
                }
                ThemedSection("Picture") {
                    PictureField(picture: $draft.picture, systemImage: draft.category.systemImage, identifier: "simpleItem")
                }
                ThemedSection("Description") {
                    TextField("What it is and what it's good for", text: $draft.description, axis: .vertical)
                        .lineLimit(3...8)
                        .accessibilityIdentifier("simpleItem.description")
                }
                ThemedSection {
                    TextField("Amount (blank for no value)", text: $amount)
                        .keyboardType(.numberPad)
                        .accessibilityIdentifier("simpleItem.amount")
                    Picker("Coin", selection: $coin) {
                        ForEach(Coin.allCases) { Text($0.title).tag($0) }
                    }
                    .accessibilityIdentifier("simpleItem.coin")
                } header: {
                    Text("Value")
                } footer: {
                    Text("1 gold = 100 silver, 1 silver = 100 copper.")
                }
                if !isNew {
                    ThemedSection {
                        Button("Delete item", role: .destructive) { confirmingDelete = true }
                            .accessibilityIdentifier("simpleItem.delete")
                    }
                }
            }
            .navigationTitle(isNew ? "New item" : "Edit \(draft.name)")
            .parchmentScreen()
            .navigationBarTitleDisplayMode(.inline)
            .disabled(isSaving)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                        .accessibilityIdentifier("simpleItem.save")
                }
            }
            .themedDialog(isPresented: $confirmingDelete) {
                ThemedDialog(title: "Delete \(draft.name)?", message: "Characters who have it keep it by name.", systemImage: "trash",
                             buttons: [DialogButton(title: "Delete item", role: .destructive) { delete() }])
            }
        }
    }

    private func save() {
        let trimmed = amount.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty {
            draft.cost = nil
        } else if let value = Int(trimmed) {
            draft.cost = Cost(amount: value, coin: coin)
        } else {
            errorMessage = "Enter the value as a whole number, like 3."
            return
        }
        isSaving = true
        Task {
            defer { isSaving = false }
            do {
                try await model.saveCustomItem(draft, inCampaign: code)
                dismiss()
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    private func delete() {
        isSaving = true
        Task {
            defer { isSaving = false }
            do {
                try await model.deleteCustomItem(draft.id, inCampaign: code)
                dismiss()
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
}

/// A campaign item with stats and uses, like a sword or armour: copied from another item or made from scratch.
/// Everything a Library item has can be set, plus a magic bonus.
struct CampaignItemEditor: View {
    let isNew: Bool
    let code: String

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var draft: EquipmentItem
    @State private var errorMessage: String?
    @State private var isSaving = false
    @State private var confirmingDelete = false

    init(item: EquipmentItem, isNew: Bool, code: String) {
        self.isNew = isNew
        self.code = code
        _draft = State(initialValue: item)
    }

    var body: some View {
        let template = draft.basedOn.flatMap { model.itemLibrary.catalog.item(id: $0) }
        NavigationStack {
            Form {
                if let errorMessage {
                    ThemedSection {
                        Text(errorMessage)
                            .foregroundStyle(Theme.crimson)
                            .accessibilityIdentifier("campaignItemEditor.error")
                    }
                }

                ThemedSection {
                    TextField("Name", text: $draft.name)
                        .accessibilityIdentifier("campaignItemEditor.name")
                    Picker("Category", selection: $draft.category) {
                        ForEach(ItemCategory.allCases) { Text($0.title).tag($0) }
                    }
                    TextField("Sub-heading (e.g. Martial Melee)", text: $draft.group)
                        .accessibilityIdentifier("campaignItemEditor.group")
                } header: {
                    Text("Basics")
                } footer: {
                    if let template {
                        Text("Copied from \(template.name), and keeps its magic and proficiency.")
                    } else {
                        Text("Simple or Martial in the sub-heading decides weapon proficiency, and Ranged makes it use Dexterity.")
                    }
                }

                ThemedSection("Picture") {
                    PictureField(picture: $draft.picture, systemImage: draft.category.systemImage,
                                 identifier: "campaignItemEditor")
                }

                ThemedSection("Value and weight") {
                    Toggle("Has a value", isOn: hasCost)
                    if draft.cost != nil {
                        TextField("Amount", text: costAmount)
                            .keyboardType(.numberPad)
                            .accessibilityIdentifier("campaignItemEditor.costAmount")
                        Picker("Coin", selection: costCoin) {
                            ForEach(Coin.allCases) { Text($0.title).tag($0) }
                        }
                    }
                    TextField("Weight (lb)", text: weight)
                        .keyboardType(.decimalPad)
                }

                ThemedSection {
                    Picker("Rarity", selection: $draft.rarity) {
                        Text("Not magic").tag(Rarity?.none)
                        ForEach(Rarity.allCases) { Text($0.title).tag(Rarity?.some($0)) }
                    }
                    Toggle("Requires attunement", isOn: $draft.requiresAttunement)
                    Stepper(magicBonusText, value: magicBonus, in: CustomItems.magicBonusRange)
                        .accessibilityIdentifier("campaignItemEditor.bonus")
                } header: {
                    Text("Magic")
                } footer: {
                    Text("The bonus adds to attack and damage rolls for a weapon, or to Armor Class for armour and shields.")
                }

                ThemedSection {
                    Toggle("Weapon stats", isOn: hasWeapon)
                        .accessibilityIdentifier("campaignItemEditor.hasWeapon")
                    if let weapon = Binding($draft.weapon) {
                        WeaponFields(weapon: weapon)
                    }
                }

                ThemedSection {
                    Toggle("Armour stats", isOn: hasArmour)
                        .accessibilityIdentifier("campaignItemEditor.hasArmour")
                    if let armour = Binding($draft.armour) {
                        ArmourFields(armour: armour)
                    }
                }

                ThemedSection("Description") {
                    TextEditor(text: $draft.description)
                        .frame(minHeight: 120)
                        .accessibilityIdentifier("campaignItemEditor.description")
                }

                if !isNew {
                    ThemedSection {
                        Button("Delete item", role: .destructive) { confirmingDelete = true }
                            .accessibilityIdentifier("campaignItemEditor.delete")
                    }
                }
            }
            .navigationTitle(isNew ? "New item" : "Edit \(draft.name)")
            .parchmentScreen()
            .navigationBarTitleDisplayMode(.inline)
            .disabled(isSaving)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                        .accessibilityIdentifier("campaignItemEditor.save")
                }
            }
            .themedDialog(isPresented: $confirmingDelete) {
                ThemedDialog(title: "Delete \(draft.name)?", message: "Characters who have it keep it by name, but it stops working as a weapon or armour.", systemImage: "trash",
                             buttons: [DialogButton(title: "Delete item", role: .destructive) { delete() }])
            }
        }
    }

    private func save() {
        isSaving = true
        Task {
            defer { isSaving = false }
            do {
                try await model.saveCustomItem(draft, inCampaign: code)
                dismiss()
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    private func delete() {
        isSaving = true
        Task {
            defer { isSaving = false }
            do {
                try await model.deleteCustomItem(draft.id, inCampaign: code)
                dismiss()
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    // MARK: Bindings for optional values

    private var magicBonusText: String {
        switch draft.magicBonus ?? 0 {
        case 0: return "Magic bonus: none"
        case let bonus where bonus > 0: return "Magic bonus: +\(bonus)"
        case let bonus: return "Magic bonus: −\(-bonus)"
        }
    }

    private var magicBonus: Binding<Int> {
        Binding(get: { draft.magicBonus ?? 0 }, set: { draft.magicBonus = $0 == 0 ? nil : $0 })
    }

    private var hasCost: Binding<Bool> {
        Binding(get: { draft.cost != nil }, set: { draft.cost = $0 ? (draft.cost ?? Cost(amount: 1, coin: .gp)) : nil })
    }

    private var costAmount: Binding<String> {
        Binding(
            get: { draft.cost.map { String($0.amount) } ?? "" },
            set: { if let amount = Int($0) { draft.cost?.amount = amount } }
        )
    }

    private var costCoin: Binding<Coin> {
        Binding(get: { draft.cost?.coin ?? .gp }, set: { draft.cost?.coin = $0 })
    }

    private var weight: Binding<String> {
        Binding(
            get: { draft.weight.map { $0.formatted(.number.precision(.fractionLength(0...2))) } ?? "" },
            set: { text in
                let trimmed = text.trimmingCharacters(in: .whitespaces)
                draft.weight = trimmed.isEmpty ? nil : (Double(trimmed.replacingOccurrences(of: ",", with: ".")) ?? draft.weight)
            }
        )
    }

    private var hasWeapon: Binding<Bool> {
        Binding(
            get: { draft.weapon != nil },
            set: { draft.weapon = $0 ? (draft.weapon ?? WeaponStats(damage: "1d6", damageType: .slashing)) : nil }
        )
    }

    private var hasArmour: Binding<Bool> {
        Binding(
            get: { draft.armour != nil },
            set: { draft.armour = $0 ? (draft.armour ?? ArmourStats(kind: .light, baseArmorClass: 11, addsDexterity: true)) : nil }
        )
    }
}

/// The DM picks an item to copy: one of this campaign's own, or any Library item.
struct ItemTemplatePicker: View {
    let campaignItems: [EquipmentItem]
    let pick: (EquipmentItem) -> Void

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    var body: some View {
        let matches: (EquipmentItem) -> Bool = { query.isEmpty || $0.name.localizedCaseInsensitiveContains(query) }
        let own = campaignItems.filter(matches)
        let library = model.itemLibrary.catalog.items.filter(matches)
        NavigationStack {
            List {
                ThemedSection {
                    EmptyView()
                } footer: {
                    Text("Pick an item to start from. You can change everything about the copy, and the original stays as it is.")
                }
                if !own.isEmpty {
                    ThemedSection("This campaign's items") {
                        ForEach(own) { row($0) }
                    }
                }
                ThemedSection("Library") {
                    ForEach(library) { row($0) }
                }
            }
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search items")
            .navigationTitle("Copy an item")
            .parchmentScreen()
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
    }

    private func row(_ item: EquipmentItem) -> some View {
        Button {
            pick(item)
        } label: {
            HStack {
                Text(item.name).foregroundStyle(Theme.ink)
                Spacer()
                Text(item.category.title).font(.serif(.caption)).foregroundStyle(Theme.inkSoft)
            }
            .contentShape(Rectangle())
        }
        .accessibilityIdentifier("templatePicker.item.\(item.id)")
    }
}

/// Under a campaign item in an inventory: its stats or value, and its description.
struct CustomItemDetail: View {
    let item: EquipmentItem

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            if item.picture != nil {
                PictureThumbnail(picture: item.picture, systemImage: item.category.systemImage, size: 40)
            }
            VStack(alignment: .leading, spacing: 2) {
                if !item.summary.isEmpty {
                    Text(item.summary)
                }
                if !item.description.isEmpty {
                    Text(item.description).lineLimit(4)
                }
            }
        }
        .font(.serif(.caption))
        .foregroundStyle(Theme.inkSoft)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("inventory.detail.\(item.id)")
    }
}
