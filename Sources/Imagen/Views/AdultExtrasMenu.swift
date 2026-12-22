import ImagenCore
import SwiftUI

/// Beside the Style menu while an Adult style is chosen: saved characters (put first in the description) and Details
/// phrases (added at its end), plus the way to make and change characters.
struct AdultExtrasMenu: View {
    @Bindable var state: StudioState
    let services: AppServices
    @State private var editing = false

    var body: some View {
        Menu {
            Section("Characters") {
                ForEach(state.characters) { character in
                    Button(character.name) { state.useCharacter(character) }
                }
                Button("New Character…") { editing = true }
                Button("Edit Characters…") { editing = true }
                    .disabled(state.characters.isEmpty)
            }
            ForEach(PromptDetails.groups, id: \.name) { group in
                Menu(group.name) {
                    ForEach(group.phrases, id: \.self) { phrase in
                        Button(phrase) { state.addDetail(phrase) }
                    }
                }
            }
        } label: {
            Image(systemName: "text.badge.plus")
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .disabled(state.isImproving || state.isRunning)
        .help("Characters and details: add a saved character or an outfit, setting, light or framing")
        .accessibilityLabel("Characters and details")
        .sheet(isPresented: $editing) {
            CharactersSheet(services: services) { editing = false }
        }
    }
}
