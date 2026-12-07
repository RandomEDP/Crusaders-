import SwiftUI
import CrusadersKit

/// A creature's full stat block.
struct CreatureDetailView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let creatureID: String
    @State private var isEditing = false

    var body: some View {
        let library = model.creatureLibrary
        Group {
            if let creature = library.catalog.creature(id: creatureID) {
                List {
                    if creature.picture != nil {
                        ThemedSection {
                            PictureBanner(picture: creature.picture, identifier: "creature.detail.picture")
                        }
                    }
                    ThemedSection {
                        Text(creature.typeLine)
                            .font(.serifItalic(.body))
                            .accessibilityIdentifier("creature.detail.type")
                        if library.catalog.isCustom(creature.id) {
                            LabeledContent("Category", value: creature.categoryTitle)
                                .accessibilityIdentifier("creature.detail.category")
                        }
                        LabeledContent("Armour Class", value: creature.armorClassText)
                            .accessibilityIdentifier("creature.detail.ac")
                        LabeledContent("Hit Points", value: creature.hitPointsText)
                            .accessibilityIdentifier("creature.detail.hp")
                        LabeledContent("Speed", value: creature.speed)
                    }

                    ThemedSection("Abilities") {
                        AbilityGrid(creature: creature)
                    }

                    ThemedSection {
                        LabeledContent("Initiative", value: creature.initiativeText)
                            .accessibilityIdentifier("creature.detail.initiative")
                        optionalRow("Saving Throws", creature.savingThrowsText)
                            .accessibilityIdentifier("creature.detail.saves")
                        optionalRow("Skills", creature.skills)
                        optionalRow("Damage Vulnerabilities", creature.damageVulnerabilities)
                        optionalRow("Damage Resistances", creature.damageResistances)
                        optionalRow("Damage Immunities", creature.damageImmunities)
                        optionalRow("Condition Immunities", creature.conditionImmunities)
                        LabeledContent("Senses", value: creature.senses)
                        LabeledContent("Languages", value: creature.languages)
                        LabeledContent("Challenge", value: "\(creature.challengeRatingText) (\(creature.experience.formatted()) XP)")
                            .accessibilityIdentifier("creature.detail.cr")
                        LabeledContent("Proficiency Bonus", value: AbilityScores.signed(creature.proficiencyBonus))
                    }

                    if let progression = creature.mount {
                        MountLevelsSection(progression: progression)
                    }

                    FeatureSection(title: "Traits", features: creature.traits)
                    FeatureSection(title: "Actions", features: creature.actions)
                    FeatureSection(title: "Bonus Actions", features: creature.bonusActionList)
                    FeatureSection(title: "Reactions", features: creature.reactions)
                    FeatureSection(title: "Legendary Actions", features: creature.legendaryActions)

                    if let description = creature.description {
                        ThemedSection("Description") {
                            Text(description)
                        }
                    }

                    if library.catalog.isCustom(creature.id) {
                        ThemedSection {
                            Label("Added by the creator", systemImage: "star.circle")
                                .foregroundStyle(Theme.inkSoft)
                                .accessibilityIdentifier("creature.detail.custom")
                        }
                    } else if library.catalog.isEdited(creature.id) {
                        ThemedSection {
                            Label("Edited by the creator", systemImage: "pencil.circle")
                                .foregroundStyle(Theme.inkSoft)
                                .accessibilityIdentifier("creature.detail.edited")
                        }
                    }
                }
                .navigationTitle(creature.name)
                .parchmentScreen()
                .toolbar {
                    if library.isCreator {
                        Button("Edit", systemImage: "pencil") { isEditing = true }
                            .accessibilityIdentifier("creature.edit")
                    }
                }
                .sheet(isPresented: $isEditing) {
                    CreatureEditorView(creature: creature, isNew: false, onDelete: { dismiss() })
                        .dialogHost()
                }
            } else {
                ContentUnavailableView("Creature not found", systemImage: "questionmark.square.dashed")
                    .parchmentScreen()
            }
        }
        .navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder
    private func optionalRow(_ title: String, _ value: String?) -> some View {
        if let value {
            LabeledContent(title, value: value)
        }
    }
}

/// STR, DEX, CON, INT, WIS, CHA with score and modifier, three to a row so big text still fits.
private struct AbilityGrid: View {
    let creature: Creature

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 3), spacing: 12) {
            ForEach(Ability.allCases) { ability in
                VStack(spacing: 2) {
                    Text(ability.abbreviation).font(.serifBold(.subheadline))
                    Text(creature.abilityText(ability)).font(.serif(.body))
                }
                .frame(maxWidth: .infinity)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(ability.name) \(creature.abilityText(ability))")
                .accessibilityIdentifier("creature.detail.\(ability.rawValue)")
            }
        }
        .padding(.vertical, 4)
    }
}

/// A mount's levels on its Library sheet: the XP gauge it starts with (level 1, no XP yet) and the XP each
/// level needs. A mount the party has shows its own XP on its page in the campaign.
private struct MountLevelsSection: View {
    let progression: MountProgression

    var body: some View {
        let start = progression.progress(experience: 0)
        ThemedSection {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Level \(start.level)").font(.serifBold(.headline))
                    Spacer()
                    Text("Max \(progression.maxLevel)").font(.serif(.subheadline)).foregroundStyle(Theme.inkSoft)
                }
                ProgressView(value: start.fraction)
                    .tint(Theme.crimson)
                    .accessibilityLabel("XP gauge")
                    .accessibilityValue(start.text)
                Text(start.text)
                    .font(.serif(.subheadline))
                    .foregroundStyle(Theme.inkSoft)
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("creature.detail.mountLevel")
            ForEach(Array(progression.milestones.enumerated()), id: \.offset) { index, xp in
                LabeledContent("Level \(index + 2)", value: "\(xp.formatted()) XP")
            }
        } header: {
            Text("Mount levels")
        } footer: {
            Text("Mounts start at level 1. In a campaign the DM adds XP on the mount's page and its gauge fills toward each level.")
        }
    }
}

private struct FeatureSection: View {
    let title: String
    let features: [CreatureFeature]

    var body: some View {
        if !features.isEmpty {
            ThemedSection(title) {
                ForEach(Array(features.enumerated()), id: \.offset) { _, feature in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(feature.nameWithUses).font(.serifBold(.headline))
                        // An attack always shows its line (to hit, reach, damage), with its effect underneath.
                        if !feature.statBlockLine.isEmpty {
                            Text(feature.statBlockLine).font(.serif(.body))
                        }
                        if !feature.effectText.isEmpty {
                            Text(feature.effectText)
                                .font(.serifItalic(.body))
                                .accessibilityIdentifier("creature.detail.effect.\(feature.name)")
                        }
                        if let effect = feature.hitEffect {
                            Text(effect.summary)
                                .font(.serifItalic(.body))
                                .foregroundStyle(Theme.crimson)
                                .accessibilityIdentifier("creature.detail.hitEffect.\(feature.name)")
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
        }
    }
}
