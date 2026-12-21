import AppKit
import ImagenCore
import SwiftUI

/// Settings (⌘,): the output and models folders, the theme, the models on disk (with Delete), and this Mac's memory
/// with the tier to work at.
struct SettingsView: View {
    let services: AppServices
    @State private var message: String?
    @State private var deleting: ModelVariant?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: LadaGlass.Spacing.l) {
                if let message {
                    Text(message)
                        .font(LadaGlass.Typography.body)
                        .foregroundStyle(LadaGlass.Colors.badText)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.updatesFrequently)
                }
                folders
                LGSettingsSection("Appearance") {
                    LGSettingsRow("Theme") {
                        Picker("Theme", selection: Binding(get: { services.settings.appearance },
                                                           set: { services.setAppearance($0) })) {
                            Text("Dark").tag(Appearance.dark)
                            Text("Light").tag(Appearance.light)
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .fixedSize()
                    }
                }
                models
                thisMac
            }
            .padding(LadaGlass.Spacing.xl)
        }
        .frame(width: 520)
        .frame(minHeight: 640)
        .lgBackdrop()
        .lgCompact()
        // SwiftUI titles it "<process name> Settings"; the process is "Imagen" under `swift run`.
        .background(WindowReader { $0?.title = "Settings" })
        .onAppear {
            services.refreshInstalled()
        }
        .confirmationDialog(deleting.map { StudioState.deleteQuestion($0.displayName) } ?? "",
                            isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                            presenting: deleting) { variant in
            Button("Delete", role: .destructive) { apply { try services.delete(variant) } }
            Button("Cancel", role: .cancel) {}
        }
    }

    // MARK: - Sections

    private var folders: some View {
        LGSettingsSection("Folders") {
            LGSettingsRow("Output folder", description: Self.display(services.settings.outputFolder)) {
                Button("Choose…") {
                    if let url = Self.chooseFolder("Choose where finished images are saved",
                                                   from: services.settings.outputFolder) {
                        apply { try services.setOutputFolder(url) }
                    }
                }
                .buttonStyle(.lg(.secondary))
                .accessibilityLabel("Choose the output folder")
            }
            LGSettingsRow("Models folder", description: modelFolderDescription) {
                Button("Choose…") {
                    if let url = Self.chooseFolder("Choose where models are kept", from: services.store.root) {
                        apply { try services.setModelFolder(url) }
                    }
                }
                .buttonStyle(.lg(.secondary))
                .disabled(services.modelFolderFromEnvironment || services.isBusy)
                .accessibilityLabel("Choose the models folder")
            }
        }
    }

    private var modelFolderDescription: String {
        let path = Self.display(services.store.root)
        if services.modelFolderFromEnvironment { return "\(path)\nSet by \(AppSettings.modelsRootVariable)." }
        if services.isBusy { return "\(path)\nCan't change while an image is being made or models are being checked." }
        return "\(path)\nModels already in a new folder are used; nothing is moved."
    }

    private var models: some View {
        LGSettingsSection("Models on disk",
                          footer: services.isBusy
                              ? "Models can't be deleted while an image is being made or models are being checked." : nil) {
            if services.installed.isEmpty {
                LGSettingsRow("No models yet",
                              description: "imagen downloads a model the first time it needs one, after asking.") {
                    EmptyView()
                }
            }
            ForEach(services.installed) { variant in
                LGSettingsRow(variant.displayName,
                              description: StudioState.modelSizeText(total: services.size(of: variant),
                                                                     freed: services.freedSize(of: variant))) {
                    Button("Delete…") { deleting = variant }
                        .buttonStyle(.lg(.danger))
                        .disabled(services.isBusy)
                        .accessibilityLabel("Delete \(variant.displayName)")
                }
            }
        }
    }

    private var thisMac: some View {
        LGSettingsSection("This Mac") {
            LGSettingsRow(StudioState.memoryLine(physicalMemory: services.physicalMemory),
                          description: "The tier decides which model and image sizes imagen uses.") {
                EmptyView()
            }
            LGSettingsRow("Tier", description: "Applies to the next image. A model that isn't on this Mac yet is "
                              + "downloaded only after asking.") {
                Picker("Tier", selection: Binding(get: { services.settings.chosenTier },
                                                  set: { services.setChosenTier($0) })) {
                    ForEach(AppSettings.tierChoices, id: \.self) { choice in
                        Text(StudioState.tierChoiceName(choice, physical: services.physicalTier)).tag(choice)
                    }
                }
                .labelsHidden()
                .fixedSize()
                .disabled(services.physicalTier == .unsupported)
            }
            if let warning = StudioState.tierWarning(chosen: services.settings.chosenTier,
                                                     physical: services.physicalTier) {
                Text(warning)
                    .font(LadaGlass.Typography.body)
                    .foregroundStyle(LadaGlass.Colors.warnText)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: - Helpers

    /// Runs a change and shows its message if it was refused (the old value stays).
    private func apply(_ change: () throws -> Void) {
        do {
            try change()
            message = nil
        } catch let error as SettingsError {
            message = StudioState.message(for: error)
        } catch {
            message = StudioState.settingFailedMessage
        }
    }

    private static func display(_ url: URL) -> String {
        (url.path as NSString).abbreviatingWithTildeInPath
    }

    private static func chooseFolder(_ message: String, from current: URL) -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.directoryURL = current
        panel.message = message
        panel.prompt = "Choose"
        return panel.runModal() == .OK ? panel.url : nil
    }
}
