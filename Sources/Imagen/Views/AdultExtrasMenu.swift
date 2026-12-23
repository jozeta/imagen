import ImagenCore
import SwiftUI

/// Beside the Style menu while an Adult style is chosen: saved characters (put first in the description) and Details
/// phrases (added at its end), plus the way to make and change characters; where Z-Image Base makes the image, the
/// Avoid choices for its negative prompt.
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
            if state.avoidApplies {
                // Z-Image Base only: fixed choices for its negative prompt, never free text.
                Section("Avoid") {
                    ForEach(AvoidChoice.allCases, id: \.self) { choice in
                        Toggle(choice.title, isOn: Binding(get: { state.avoid.contains(choice) },
                                                           set: { _ in state.toggleAvoid(choice) }))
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
