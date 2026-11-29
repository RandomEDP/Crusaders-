import SwiftUI
import CrusadersKit

/// The main navigation. On a normal iPhone and on iPhone Duo's outer display it is the home screen,
/// and each section pushes on top. On a big display (iPhone Duo opened) the same list becomes a sidebar
/// with the section beside it. The selection lives in the model, so folding or unfolding keeps it.
struct HomeView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        NavigationSplitView {
            List(selection: $model.selectedDestination) {
                Image("Logo")
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: 240)
                    .shadow(color: Theme.ink.opacity(0.35), radius: 8, y: 4)
                    .frame(maxWidth: .infinity)
                    .padding(.bottom, 8)
                    .accessibilityLabel("Crusaders")
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("home.logo")
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)

                ForEach(HomeDestination.allCases) { destination in
                    NavigationLink(value: destination) {
                        HomeTile(destination: destination)
                    }
                    .accessibilityIdentifier("home.\(destination.rawValue)")
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                    .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
                }
            }
            .listStyle(.plain)
            // The logo already says "Crusaders"; the title stays for the back button and VoiceOver.
            .navigationTitle("Crusaders")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) { Color.clear.frame(width: 1, height: 1).accessibilityHidden(true) }
            }
            .parchmentScreen()
        } detail: {
            NavigationStack {
                switch model.selectedDestination {
                case .characters: CharactersView()
                case .campaigns: CampaignsView()
                case .library: LibraryView()
                case nil:
                    ContentUnavailableView("Choose a section", systemImage: "shield.lefthalf.filled",
                                           description: Text("Characters, Campaigns or the Library."))
                        .parchmentScreen()
                }
            }
            // A new section starts at its own first screen; folding or unfolding keeps the stack.
            .id(model.selectedDestination)
        }
    }
}

private struct HomeTile: View {
    let destination: HomeDestination

    var body: some View {
        HStack(spacing: 16) {
            Image(systemName: destination.systemImage)
                .font(.system(size: 30, weight: .semibold))
                .foregroundStyle(Theme.crimson)
                .frame(width: 56, height: 56)
            VStack(alignment: .leading, spacing: 4) {
                Text(destination.title)
                    .font(.gothic(.title))
                Text(destination.subtitle)
                    .font(.serif(.subheadline))
                    .foregroundStyle(Theme.inkSoft)
            }
            Spacer()
        }
        .padding()
        .frame(maxWidth: .infinity, minHeight: 96)
        .paperCard(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .contentShape(Rectangle())
    }
}

#Preview {
    HomeView().environment(AppModel()).crusadersTheme()
}
