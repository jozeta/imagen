import AppKit
import ImagenCore
import SwiftUI

/// Settings (⌘,): General (the output and models folders, the theme, the Hugging Face account) and Models (this Mac's
/// memory and tier, and every model with Download and Remove).
struct SettingsView: View {
    let services: AppServices
    @Bindable var navigation: SettingsNavigation

    var body: some View {
        TabView(selection: $navigation.tab) {
            GeneralSettingsView(services: services)
                .tabItem { Label("General", systemImage: "gearshape") }
                .tag(SettingsNavigation.Tab.general)
            ModelsSettingsView(services: services) { navigation.tab = .general }
                .tabItem { Label("Models", systemImage: "square.stack.3d.down.right") }
                .tag(SettingsNavigation.Tab.models)
        }
        .onAppear { services.refreshInstalled() }
        // The Keychain is read here, off the main actor, never at launch.
        .task { await services.account.refresh() }
    }
}

/// Settings → General: where images and models go, the theme and the optional Hugging Face account.
private struct GeneralSettingsView: View {
    let services: AppServices
    @State private var message: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: LadaGlass.Spacing.l) {
                if let message { SettingsMessage(text: message) }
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
                AccountSettingsSection(account: services.account)
                AdultContentSettingsSection(services: services)
            }
            .padding(LadaGlass.Spacing.xl)
        }
        .frame(width: 560, height: 560)
        .lgBackdrop()
        .lgCompact()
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
        if services.isBusy {
            return "\(path)\nCan't change while an image is being made, a model downloads or models are being checked."
        }
        return "\(path)\nModels already in a new folder are used; nothing is moved."
    }

    // MARK: - Helpers

    private func apply(_ change: () throws -> Void) {
        message = SettingsChange.apply(change)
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

/// Runs a settings change; returns the message to show if it was refused (the old value stays), else nil.
@MainActor
enum SettingsChange {
    static func apply(_ change: () throws -> Void) -> String? {
        do {
            try change()
            return nil
        } catch let error as SettingsError {
            return StudioState.message(for: error)
        } catch {
            return StudioState.settingFailedMessage
        }
    }
}

/// The message line at the top of a Settings tab.
struct SettingsMessage: View {
    let text: String

    var body: some View {
        Text(text)
            .font(LadaGlass.Typography.body)
            .foregroundStyle(LadaGlass.Colors.badText)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.updatesFrequently)
    }
}
