import ImagenCore
import SwiftUI

/// Make, change and delete saved characters: a name and a description of a fictional adult, checked by the content
/// limits when saved.
struct CharactersSheet: View {
    let services: AppServices
    let done: () -> Void
    @State private var chosen: UUID?
    @State private var name = ""
    @State private var description = ""
    @State private var problem: String?

    var body: some View {
        VStack(alignment: .leading, spacing: LadaGlass.Spacing.l) {
            Text("Characters")
                .font(LadaGlass.Typography.title)
                .accessibilityAddTraits(.isHeader)
            HStack(alignment: .top, spacing: LadaGlass.Spacing.l) {
                list
                form
            }
            HStack {
                Spacer()
                Button("Done", action: done)
                    .buttonStyle(.lg(.secondary))
                    .keyboardShortcut(.cancelAction)
            }
        }
        .padding(LadaGlass.Spacing.xl)
        .frame(width: 560)
        .lgBackdrop()
        .lgCompact()
    }

    private var list: some View {
        VStack(alignment: .leading, spacing: LadaGlass.Spacing.xs) {
            Button("New Character") { pick(nil) }
                .buttonStyle(.lg(chosen == nil ? .primary : .ghost))
            ScrollView {
                VStack(alignment: .leading, spacing: LadaGlass.Spacing.xs) {
                    ForEach(services.studio.characters) { character in
                        Button(character.name) { pick(character) }
                            .buttonStyle(.lg(chosen == character.id ? .primary : .ghost))
                    }
                }
            }
        }
        .frame(width: 170, height: 240, alignment: .top)
    }

    private var form: some View {
        VStack(alignment: .leading, spacing: LadaGlass.Spacing.s) {
            TextField("Name", text: $name)
                .textFieldStyle(.roundedBorder)
                .accessibilityLabel("Name")
            Text("Describe a fictional adult: build, hair, face, typical clothes.")
                .font(LadaGlass.Typography.body)
                .foregroundStyle(LadaGlass.Colors.muted)
            TextEditor(text: $description)
                .font(LadaGlass.Typography.body)
                .frame(height: 120)
                .lgSurface(cornerRadius: LadaGlass.Radius.control)
                .accessibilityLabel("Description")
            if let problem {
                Text(problem)
                    .font(LadaGlass.Typography.body)
                    .foregroundStyle(LadaGlass.Colors.warnText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                if let chosen {
                    Button("Delete") {
                        services.deleteCharacter(chosen)
                        pick(nil)
                    }
                    .buttonStyle(.lg(.ghost))
                }
                Spacer()
                Button("Save") { save() }
                    .buttonStyle(.lg(.primary))
                    .keyboardShortcut(.defaultAction)
            }
        }
    }

    private func pick(_ character: SavedCharacter?) {
        chosen = character?.id
        name = character?.name ?? ""
        description = character?.description ?? ""
        problem = nil
    }

    private func save() {
        do {
            let saved = try services.saveCharacter(name: name, description: description, replacing: chosen)
            pick(saved)
        } catch let error as SavedCharacter.Problem {
            problem = Self.message(error)
        } catch {
            problem = "This character couldn't be saved."
        }
    }

    static func message(_ problem: SavedCharacter.Problem) -> String {
        switch problem {
        case .noName: return "Give the character a name."
        case .noDescription: return "Describe the character."
        case .nameTooLong: return "Use a name of at most \(SavedCharacter.maxNameLength) characters."
        case .descriptionTooLong: return "Use at most \(SavedCharacter.maxDescriptionLength) characters."
        case .tooMany: return "You can keep up to \(SavedCharacter.maxCount) characters. Delete one to add another."
        case .refused: return "Characters must be adults. Take out anything about age or youth."
        }
    }
}
