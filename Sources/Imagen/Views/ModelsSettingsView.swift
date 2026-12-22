import AppKit
import ImagenCore
import SwiftUI

/// Settings → Models: this Mac's memory and the tier imagen works at, then every model in a table: what it is for,
/// the features it turns on, its size, the memory it is meant for, and Download (with progress and Cancel) or Remove.
struct ModelsSettingsView: View {
    let services: AppServices
    /// Shows Settings → General (signing in to Hugging Face).
    let openGeneral: () -> Void
    @State private var message: String?
    @State private var removing: ModelRow?
    @State private var confirmingDownload: ModelRow?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: LadaGlass.Spacing.l) {
                if let message { SettingsMessage(text: message) }
                thisMac
                LGSettingsSection("Models", footer: footer) {
                    ModelTableView(services: services, rows: services.modelRows, physicalMemory: services.physicalMemory,
                                   recommendedLabel: recommendedLabel, download: startDownload, remove: { removing = $0 },
                                   openGeneral: openGeneral)
                }
            }
            .padding(LadaGlass.Spacing.xl)
        }
        .frame(width: 900, height: 600)
        .lgBackdrop()
        .lgCompact()
        .onAppear { services.refreshInstalled() }
        .confirmationDialog(removing.map {
                                StudioState.removeQuestion($0.variant.displayName, freedBytes: freed($0),
                                                           alsoRemoves: services.twinNames(of: $0.variant))
                            } ?? "",
                            isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
                            titleVisibility: .visible, presenting: removing) { row in
            Button("Remove", role: .destructive) { apply { try services.delete(row.variant) } }
            Button("Cancel", role: .cancel) {}
        }
        .confirmationDialog("Download \(confirmingDownload?.variant.displayName ?? "the model") anyway?",
                            isPresented: Binding(get: { confirmingDownload != nil },
                                                 set: { if !$0 { confirmingDownload = nil } }),
                            titleVisibility: .visible, presenting: confirmingDownload) { row in
            Button("Download") { apply { try services.download(row.variant) } }
            Button("Cancel", role: .cancel) {}
        } message: { row in
            Text(StudioState.moreMemoryWarning(row.variant, physicalMemory: services.physicalMemory))
        }
    }

    private var thisMac: some View {
        LGSettingsSection("This Mac") {
            LGSettingsRow(StudioState.memoryLine(physicalMemory: services.physicalMemory),
                          description: "imagen picks the model and the image size from this Mac's memory: Small "
                              + "16–23 GB, Medium 24–47 GB, Large 48–63 GB, Extra large 64 GB or more.") {
                EmptyView()
            }
            LGSettingsRow("Tier", description: "Applies to the next image. A higher tier than this Mac's makes larger "
                              + "images if memory allows.") {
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

    private var footer: String {
        var lines = ["Models download from Hugging Face only when you press Download, and each file is checked "
                     + "before use. Features without a model are greyed out."]
        if services.isJobRunning {
            lines.append("Models can't be downloaded or removed while an image is being made or models are being "
                         + "checked.")
        } else if !services.downloads.isEmpty {
            lines.append("Models can't be removed while a model downloads.")
        }
        return lines.joined(separator: " ")
    }

    private var recommendedLabel: String {
        services.tier == services.physicalTier ? "Recommended for this Mac" : "Recommended for the chosen tier"
    }

    private func freed(_ row: ModelRow) -> Int64 {
        if case let .remove(freed) = row.action { return freed }
        return 0
    }

    private func startDownload(_ row: ModelRow) {
        if row.badges.contains(.needsMoreMemory) {
            confirmingDownload = row
        } else {
            apply { try services.download(row.variant) }
        }
    }

    private func apply(_ change: () throws -> Void) {
        message = SettingsChange.apply(change)
    }
}

/// The models table: a header, then one row per model. Each row reads as one VoiceOver element, with its button
/// after it.
private struct ModelTableView: View {
    let services: AppServices
    let rows: [ModelRow]
    let physicalMemory: UInt64
    let recommendedLabel: String
    let download: (ModelRow) -> Void
    let remove: (ModelRow) -> Void
    let openGeneral: () -> Void

    enum Column {
        static let model: CGFloat = 230
        static let usedFor: CGFloat = 120
        static let features: CGFloat = 150
        static let size: CGFloat = 100
        static let memory: CGFloat = 90
        static let action: CGFloat = 110
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            // Grouped by what the models are used for, smallest recommended memory first.
            ForEach(ModelTable.groups(rows), id: \.title) { group in
                Text(group.title)
                    .font(LadaGlass.Typography.subtitle)
                    .foregroundStyle(LadaGlass.Colors.text)
                    .padding(.top, LadaGlass.Spacing.m)
                    .padding(.bottom, LadaGlass.Spacing.xs)
                    .accessibilityAddTraits(.isHeader)
                ForEach(group.rows) { row in
                    Divider().opacity(0.6)
                    ModelRowView(services: services, row: row, recommendedLabel: recommendedLabel,
                                 download: download, remove: remove, openGeneral: openGeneral)
                }
            }
        }
    }

    private var header: some View {
        HStack(alignment: .bottom, spacing: LadaGlass.Spacing.m) {
            heading("Model", width: Column.model)
            heading("Used for", width: Column.usedFor)
            heading("Features", width: Column.features)
            heading("Size", width: Column.size)
            heading("Recommended memory", width: Column.memory)
            heading("", width: Column.action)
        }
        .padding(.bottom, LadaGlass.Spacing.xs)
        .accessibilityHidden(true)
    }

    private func heading(_ title: String, width: CGFloat) -> some View {
        Text(title)
            .font(LadaGlass.Typography.label)
            .foregroundStyle(LadaGlass.Colors.muted)
            .textCase(.uppercase)
            .fixedSize(horizontal: false, vertical: true)
            .frame(width: width, alignment: .leading)
    }
}

private struct ModelRowView: View {
    let services: AppServices
    let row: ModelRow
    let recommendedLabel: String
    let download: (ModelRow) -> Void
    let remove: (ModelRow) -> Void
    let openGeneral: () -> Void

    private typealias Column = ModelTableView.Column

    var body: some View {
        VStack(alignment: .leading, spacing: LadaGlass.Spacing.xs) {
            cells
            linksLine
        }
        .padding(.vertical, LadaGlass.Spacing.s)
    }

    /// The row's cells (one VoiceOver element) and its action button.
    private var cells: some View {
        HStack(alignment: .top, spacing: LadaGlass.Spacing.m) {
            HStack(alignment: .top, spacing: LadaGlass.Spacing.m) {
                nameCell
                    .frame(width: Column.model, alignment: .leading)
                cell(row.usedFor, width: Column.usedFor)
                cell(row.featuresText, width: Column.features)
                VStack(alignment: .leading, spacing: 2) {
                    Text(row.sizeText).foregroundStyle(LadaGlass.Colors.text)
                    if let detail = row.sizeDetail {
                        Text(detail).font(LadaGlass.Typography.label).foregroundStyle(LadaGlass.Colors.muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .font(LadaGlass.Typography.body)
                .frame(width: Column.size, alignment: .leading)
                VStack(alignment: .leading, spacing: 2) {
                    Text(row.recommendedMemoryText).foregroundStyle(LadaGlass.Colors.text)
                    if let note = row.memoryNote {
                        Text(note).font(LadaGlass.Typography.label).foregroundStyle(LadaGlass.Colors.muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .font(LadaGlass.Typography.body)
                .frame(width: Column.memory, alignment: .leading)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(summary)
            action
                .frame(width: Column.action, alignment: .leading)
        }
    }

    /// The licence link, and why the last download failed, with Open model page when the model's terms need
    /// accepting: under the cells and outside their combined VoiceOver element, so VoiceOver reaches the link, the text
    /// and the button.
    @ViewBuilder private var linksLine: some View {
        let failure = services.downloadFailure(for: row.variant)
        let page = services.modelPage(for: row.variant)
        let licence = LGAboutLink.isSafe(row.variant.licenceURL)
        let signIn = services.needsSignInAgain(for: row.variant)
        if licence || failure != nil || page != nil || signIn {
            HStack(alignment: .center, spacing: LadaGlass.Spacing.m) {
                if licence {
                    Link("\(row.variant.licence) licence", destination: row.variant.licenceURL)
                        .font(LadaGlass.Typography.label)
                        .help(row.variant.licenceURL.absoluteString)
                        .accessibilityLabel("\(row.variant.licence) licence of \(row.variant.displayName)")
                }
                if let failure {
                    Text(failure)
                        .font(LadaGlass.Typography.label)
                        .foregroundStyle(LadaGlass.Colors.badText)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityLabel("\(row.variant.displayName): \(failure)")
                }
                if signIn {
                    Button("Open General settings", action: openGeneral)
                        .buttonStyle(.lg(.secondary))
                        .accessibilityLabel("Open Settings → General to sign in to Hugging Face")
                }
                if let page {
                    Button("Open model page") { NSWorkspace.shared.open(page) }
                        .buttonStyle(.lg(.secondary))
                        .help(page.absoluteString)
                        .accessibilityLabel("Open the Hugging Face page of \(row.variant.displayName)")
                        .accessibilityHint("Accept the model's terms there, then download it again")
                }
            }
        }
    }

    private var nameCell: some View {
        VStack(alignment: .leading, spacing: LadaGlass.Spacing.xxs) {
            Text(row.variant.displayName)
                .font(LadaGlass.Typography.body)
                .foregroundStyle(LadaGlass.Colors.text)
            if let quality = row.variant.quality {
                // Good / Better / Best next to the models that do the same job.
                Text(String(repeating: "★", count: quality.stars) + String(repeating: "☆", count: 3 - quality.stars)
                     + " " + quality.displayName)
                    .font(LadaGlass.Typography.label)
                    .foregroundStyle(LadaGlass.Colors.muted)
                    .accessibilityLabel("Quality: \(quality.displayName)")
            }
            if !row.badges.isEmpty {
                HStack(spacing: LadaGlass.Spacing.xxs) {
                    ForEach(row.badges, id: \.self) { badge in
                        switch badge {
                        case .recommended: LGChip(recommendedLabel, status: .ok)
                        case .needsMoreMemory: LGChip("Needs more memory", status: .warn)
                        case .needsAccount: LGChip("Needs account", status: .neutral)
                        }
                    }
                }
            }
            if let better = row.betterInstalled {
                // A better installed model of the same kind is used instead: this one can go.
                Label(ModelRow.betterText(better), systemImage: "arrow.up.circle")
                    .font(LadaGlass.Typography.label)
                    .foregroundStyle(LadaGlass.Colors.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func cell(_ text: String, width: CGFloat) -> some View {
        Text(text)
            .font(LadaGlass.Typography.body)
            .foregroundStyle(LadaGlass.Colors.text)
            .fixedSize(horizontal: false, vertical: true)
            .frame(width: width, alignment: .leading)
    }

    @ViewBuilder private var action: some View {
        switch row.action {
        case .download:
            Button("Download") { download(row) }
                .buttonStyle(.lg(row.badges.contains(.recommended) ? .primary : .secondary))
                .disabled(services.isJobRunning)
                .accessibilityLabel("Download \(row.variant.displayName)")
        case let .downloading(fraction):
            VStack(alignment: .leading, spacing: LadaGlass.Spacing.xxs) {
                ProgressView(value: min(max(fraction, 0), 1))
                    .accessibilityLabel("Downloading \(row.variant.displayName)")
                    .accessibilityValue(StudioState.percentText(fraction))
                Button("Cancel") { services.cancelDownload(row.variant) }
                    .buttonStyle(.lg(.ghost))
                    .accessibilityLabel("Cancel downloading \(row.variant.displayName)")
            }
        case .remove:
            Button("Remove…") { remove(row) }
                .buttonStyle(.lg(.danger))
                .disabled(services.isBusy)
                .accessibilityLabel("Remove \(row.variant.displayName)")
        case .check:
            Button("Check") { services.checkModels() }
                .buttonStyle(.lg(row.badges.contains(.recommended) ? .primary : .secondary))
                .disabled(services.isBusy)
                .accessibilityLabel("Check \(row.variant.displayName)")
                .accessibilityHint("Checks the model files already on this Mac, then turns its features on")
        case let .usedBy(names):
            Text(ModelRow.usedByText(names))
                .font(LadaGlass.Typography.label)
                .foregroundStyle(LadaGlass.Colors.muted)
                .fixedSize(horizontal: false, vertical: true)
        case .needsAccount:
            Text(StudioState.message(for: SettingsError.needsAccount))
                .font(LadaGlass.Typography.label)
                .foregroundStyle(LadaGlass.Colors.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// The row as VoiceOver reads it.
    private var summary: String {
        var parts = [row.variant.displayName]
        for badge in row.badges {
            switch badge {
            case .recommended: parts.append(recommendedLabel)
            case .needsMoreMemory: parts.append("Needs more memory")
            case .needsAccount: parts.append("Needs a Hugging Face account")
            }
        }
        parts.append("Used for \(row.usedFor.lowercased())")
        parts.append("Features: \(row.featuresText)")
        parts.append("Size \(row.sizeText)" + (row.sizeDetail.map { ", \($0.lowercased())" } ?? ""))
        parts.append("Recommended memory \(row.recommendedMemoryText)" + (row.memoryNote.map { ", \($0.lowercased())" } ?? ""))
        parts.append("\(row.variant.licence) licence")
        if case .remove = row.action { parts.append("Installed") }
        if let better = row.betterInstalled { parts.append(ModelRow.betterText(better)) }
        if case .check = row.action { parts.append("On this Mac, not checked yet") }
        if let failure = services.downloadFailure(for: row.variant) { parts.append("Download failed: \(failure)") }
        return parts.joined(separator: ". ")
    }
}
