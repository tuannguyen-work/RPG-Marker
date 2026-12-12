//
//  GameDetailView.swift
//  RPG Maker
//  SPDX-License-Identifier: GPL-3.0-or-later
//  Copyright (C) 2026 The RPG-Marker Authors. See AUTHORS.
//

import SwiftUI
import UniformTypeIdentifiers

/// A game's page: stats, saves and management (rename, favorite, delete).
struct GameDetailView: View {
    let gameID: GameProject.ID
    let viewModel: HomeViewModel
    let onPlay: (GameProject) -> Void

    @Environment(AppDependencies.self) private var dependencies
    @Environment(\.dismiss) private var dismiss

    @State private var sizeOnDisk: Int64?
    @State private var slots: [SaveLibrary.Slot] = []
    @State private var hasSaves = false
    @State private var exportedSaves: URL?
    @State private var isRenaming = false
    @State private var newName = ""
    @State private var isConfirmingDelete = false
    @State private var isConfirmingClearSaves = false
    @State private var favoriteBounce = 0
    @State private var isSyncing = false
    /// What the file picker is open for; one picker serves saves, patches and translation tables.
    @State private var picker: FilePurpose?
    @State private var patchProgress: Double?
    @State private var translation: TranslationState = .none
    @State private var patchPassword: PatchPasswordRequest?
    @State private var translatesWhilePlaying = false
    /// "" = let the translator tell.
    @State private var gameLanguage = ""
    @State private var snapshots: [SaveSnapshots.Snapshot] = []
    @State private var snapshotToRestore: SaveSnapshots.Snapshot?

    private enum FilePurpose: Identifiable {
        case saves, patch, translation
        var id: Self { self }
        var types: [UTType] {
            switch self {
            case .saves: [.zip, .data]
            case .patch: [.archive, .folder, .data]
            case .translation: [.json]
            }
        }
    }

    private enum TranslationState: Equatable {
        case none
        /// A table added through the app, with its number of lines.
        case added(lines: Int)
        /// A ManualTransFile.json that came with the game.
        case included(lines: Int)
    }

    private struct PatchPasswordRequest: Equatable {
        var group: ArchiveVolumes.Group
        var isRetry: Bool
    }

    private var game: GameProject? {
        viewModel.projects.first { $0.id == gameID }
    }

    var body: some View {
        NavigationStack {
            Group {
                if let game {
                    content(game)
                } else {
                    Color.clear
                }
            }
            .background { AppBackground(style: .pattern) }
            .navigationTitle(game?.name ?? "")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .toast(Binding(get: { viewModel.toast }, set: { viewModel.toast = $0 }))
        .tint(Theme.Colors.ember)
        .preferredColorScheme(.dark)
        .task(id: gameID) { await refresh() }
        .onChange(of: game == nil) { _, isGone in
            if isGone { dismiss() }
        }
    }

    private func content(_ game: GameProject) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.Spacing.lg) {
                    header(game)
                    actions(game)
                    stats(game)
                    saves(game)
                    snapshotsPanel(game).id("snapshots")
                    translationPanel(game).id("translation")
                    manage(game).id("manage")
                }
                .padding(20)
            }
            #if DEBUG
            // `-detailSection snapshots`: scroll to a section once the screen has loaded (for screenshots).
            .task {
                let arguments = ProcessInfo.processInfo.arguments
                guard let index = arguments.firstIndex(of: "-detailSection"), arguments.indices.contains(index + 1) else { return }
                try? await Task.sleep(for: .seconds(1.5))
                proxy.scrollTo(arguments[index + 1], anchor: .top)
            }
            #endif
        }
        .alert("Rename Game", isPresented: $isRenaming) {
            TextField("Name", text: $newName)
                .submitLabel(.done)
            Button("Cancel", role: .cancel) {}
            Button("Save") {
                Task { await viewModel.rename(game, to: newName) }
            }
        }
        .confirmationDialog("Delete this game?", isPresented: $isConfirmingDelete, titleVisibility: .visible) {
            Button("Delete \(game.name)", role: .destructive) {
                Task { await viewModel.delete(game) }
            }
        } message: {
            Text(CloudSaves.isEnabled && CloudSaves.isAccountAvailable
                 ? "The game files are removed from this device. Its saves stay in iCloud and come back if you import the game again."
                 : "The game files and its saves are removed from this device. Export the saves first to keep them.")
        }
        .fileImporter(
            isPresented: Binding(get: { picker != nil }, set: { if !$0 { picker = nil } }),
            allowedContentTypes: picker?.types ?? [.data],
            allowsMultipleSelection: true
        ) { [purpose = picker] result in
            guard case .success(let urls) = result, !urls.isEmpty, let purpose else { return }
            Task {
                switch purpose {
                case .saves: await importSaves(game, from: urls)
                case .patch: await applyPatch(game, group: urls.count > 1
                                                 ? (ArchiveVolumes.groups(of: urls).first ?? ArchiveVolumes.group(around: urls[0]))
                                                 : ArchiveVolumes.group(around: urls[0]), password: nil)
                case .translation: await addTranslation(game, from: urls[0])
                }
            }
        }
        .alert(
            patchPassword?.isRetry == true ? Text("Wrong Password") : Text("Password Required"),
            isPresented: Binding(get: { patchPassword != nil }, set: { if !$0 { patchPassword = nil } }),
            presenting: patchPassword
        ) { request in
            SecureField("Password", text: $newName)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            Button("Import") {
                let password = newName
                newName = ""
                patchPassword = nil
                Task { await applyPatch(game, group: request.group, password: password) }
            }
            Button("Cancel", role: .cancel) { newName = "" }
        } message: { request in
            Text(request.isRetry ? "That password didn't work. Check it and try again." : "This archive is protected with a password.")
        }
        .confirmationDialog(
            "Restore this snapshot?",
            isPresented: Binding(get: { snapshotToRestore != nil }, set: { if !$0 { snapshotToRestore = nil } }),
            titleVisibility: .visible,
            presenting: snapshotToRestore
        ) { snapshot in
            Button("Restore") { Task { await restore(snapshot, of: game) } }
            Button("Delete Snapshot", role: .destructive) {
                SaveSnapshots(game: game, directories: dependencies.directories).delete(snapshot)
                Task { await refreshLocal() }
            }
        } message: { _ in
            Text("The game's saves go back to how they were then. Your current saves are kept as a new snapshot first, so you can undo this.")
        }
        .confirmationDialog("Delete all saves?", isPresented: $isConfirmingClearSaves, titleVisibility: .visible) {
            Button("Delete Saves", role: .destructive) {
                Task { await clearSaves(game) }
            }
        } message: {
            Text("Progress in \(game.name) will be lost on this device and in iCloud. This can't be undone.")
        }
    }

    // MARK: - Sections

    private func header(_ game: GameProject) -> some View {
        GameCover(game: game)
            .aspectRatio(16 / 10, contentMode: .fit)
            .frame(maxWidth: .infinity)
            .overlay(alignment: .bottomLeading) {
                VStack(alignment: .leading, spacing: 6) {
                    EngineBadge(engine: game.engine)
                    Text(game.name)
                        .font(Theme.Fonts.title)
                        .foregroundStyle(Theme.Colors.textPrimary)
                        .lineLimit(2)
                        .shadow(color: .black.opacity(0.8), radius: 4)
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background {
                    LinearGradient(colors: [.clear, .black.opacity(0.75)], startPoint: .top, endPoint: .bottom)
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                }
            }
            .padding(6)
            .pixelFrame(.window)
    }

    private func actions(_ game: GameProject) -> some View {
        HStack(spacing: 12) {
            Button {
                onPlay(game)
            } label: {
                Label(game.playTime > 0 ? "Resume" : "Play", systemImage: "play.fill")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.pixel)

            Button {
                favoriteBounce += 1
                Task { await viewModel.toggleFavorite(game) }
            } label: {
                Image(systemName: game.isFavorite ? "star.fill" : "star")
                    .foregroundStyle(game.isFavorite ? Theme.Colors.gold : Theme.Colors.textPrimary)
                    .symbolEffect(.bounce, value: favoriteBounce)
                    .contentTransition(.symbolEffect(.replace))
            }
            .buttonStyle(.pixelSecondary)
            .accessibilityLabel(game.isFavorite ? "Remove from Favorites" : "Add to Favorites")
            .sensoryFeedback(.success, trigger: favoriteBounce)
        }
    }

    private func stats(_ game: GameProject) -> some View {
        Panel(title: "Details") {
            StatRow(label: "Play Time", value: game.formattedPlayTime)
            StatRow(label: "Last Played", value: game.lastPlayedAt.map { $0.formatted(.relative(presentation: .named)) } ?? L("Never"))
            StatRow(label: "Added", value: game.addedAt.formatted(date: .abbreviated, time: .omitted))
            StatRow(label: "Engine", value: game.engine.displayName)
            StatRow(label: "Size", value: sizeOnDisk.map { $0 > 0 ? DirectorySize.formatted($0) : "—" } ?? "…")
        }
    }

    private func saves(_ game: GameProject) -> some View {
        Panel(title: "Saves") {
            if slots.isEmpty {
                Text(hasSaves ? "Game settings only, no save files yet." : "No saves yet. Your progress appears here after you save in the game.")
                    .font(Theme.Fonts.caption)
                    .foregroundStyle(Theme.Colors.textSecondary)
            } else {
                ForEach(slots) { slot in
                    StatRow(
                        label: "File \(slot.number)",
                        value: slot.modifiedAt?.formatted(date: .abbreviated, time: .shortened) ?? ""
                    )
                    .transition(.opacity.combined(with: .move(edge: .leading)))
                }
            }

            HStack(spacing: 10) {
                Button {
                    picker = .saves
                } label: {
                    Label("Import", systemImage: "square.and.arrow.down")
                        .frame(maxWidth: .infinity)
                }
                if hasSaves, let exportedSaves {
                    ShareLink(item: exportedSaves) {
                        Label("Export", systemImage: "square.and.arrow.up")
                            .frame(maxWidth: .infinity)
                    }
                }
                if hasSaves {
                    Button(role: .destructive) {
                        isConfirmingClearSaves = true
                    } label: {
                        Image(systemName: "trash")
                            .foregroundStyle(Theme.Colors.ember)
                    }
                    .accessibilityLabel("Delete Saves")
                }
            }
            .buttonStyle(.pixelCompact)
            .padding(.top, 4)

            if CloudSaves.isEnabled && CloudSaves.isAccountAvailable {
                HStack(spacing: 6) {
                    Image(systemName: isSyncing ? "arrow.triangle.2.circlepath.icloud" : "checkmark.icloud")
                        .symbolEffect(.pulse, isActive: isSyncing)
                        .contentTransition(.symbolEffect(.replace))
                    Text(isSyncing ? "Syncing with iCloud…" : "Saved in iCloud")
                }
                .font(Theme.Fonts.caption)
                .foregroundStyle(Theme.Colors.textSecondary)
                .animation(.default, value: isSyncing)
            }
        }
        .animation(.snappy, value: slots)
    }

    private func snapshotsPanel(_ game: GameProject) -> some View {
        Panel(title: "Snapshots") {
            if snapshots.isEmpty {
                Text("A snapshot is a copy of this game's saves that you can go back to. Take one here or from the pause menu.")
                    .font(Theme.Fonts.caption)
                    .foregroundStyle(Theme.Colors.textSecondary)
            } else {
                ForEach(snapshots) { snapshot in
                    Button {
                        snapshotToRestore = snapshot
                    } label: {
                        SnapshotRow(snapshot: snapshot)
                    }
                    .buttonStyle(.pressable)
                }
            }
            if hasSaves {
                Button {
                    Task { await takeSnapshot(of: game) }
                } label: {
                    Label("New Snapshot", systemImage: "camera")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.pixelCompact)
                .padding(.top, 4)
            }
        }
        .animation(.snappy, value: snapshots)
    }

    private func translationPanel(_ game: GameProject) -> some View {
        Panel(title: "Translation") {
            if game.engine.runtime == .easyRPG {
                Text("Translating while playing isn't available for 2000 and 2003 games yet.")
                    .font(Theme.Fonts.caption)
                    .foregroundStyle(Theme.Colors.textSecondary)
            } else {
                Toggle(isOn: $translatesWhilePlaying) {
                    Text("Translate While Playing")
                        .font(Theme.Fonts.headline)
                        .foregroundStyle(Theme.Colors.textPrimary)
                }
                .tint(Theme.Colors.ember)
                .onChange(of: translatesWhilePlaying) { _, value in TranslationSettings.setEnabled(value, for: game.id) }
                if translatesWhilePlaying {
                    HStack {
                        Text("Game's Language")
                            .font(Theme.Fonts.caption)
                            .foregroundStyle(Theme.Colors.textSecondary)
                        Spacer()
                        Picker("Game's Language", selection: $gameLanguage) {
                            Text("Detect").tag("")
                            ForEach(TranslationSettings.languages, id: \.self) { code in
                                Text(verbatim: TranslationSettings.name(of: code)).tag(code)
                            }
                        }
                        .labelsHidden()
                        .tint(Theme.Colors.gold)
                    }
                    .onChange(of: gameLanguage) { _, value in TranslationSettings.setSourceLanguage(value.isEmpty ? nil : value, for: game.id) }
                    Text("Text is translated into \(TranslationSettings.name(of: TranslationSettings.targetLanguage)) as the game shows it: first as a caption, and in the game itself the next time. Choose the translator in Settings.")
                        .font(Theme.Fonts.caption)
                        .foregroundStyle(Theme.Colors.textSecondary)
                }
                Divider().overlay(Theme.Colors.textSecondary.opacity(0.3))
            }
            Group {
                switch translation {
                case .none:
                    Text("Add a translation table (ManualTransFile.json, made with MTool on a computer) to read this game in another language.")
                case .added(let lines):
                    Text("Translation table added: \(lines) lines. It is used the next time you start the game.")
                case .included(let lines):
                    Text("This game came with a translation table: \(lines) lines.")
                }
            }
            .font(Theme.Fonts.caption)
            .foregroundStyle(Theme.Colors.textSecondary)

            HStack(spacing: 10) {
                Button {
                    picker = .translation
                } label: {
                    Label(translation == .none ? "Add Translation File" : "Replace Translation File", systemImage: "character.book.closed")
                        .frame(maxWidth: .infinity)
                }
                if case .added = translation {
                    Button(role: .destructive) {
                        TranslationTable.remove(for: game, directories: dependencies.directories)
                        viewModel.toast = .info(L("Translation removed"))
                        Task { await refreshLocal() }
                    } label: {
                        Image(systemName: "trash")
                            .foregroundStyle(Theme.Colors.ember)
                    }
                    .accessibilityLabel("Remove Translation")
                }
            }
            .buttonStyle(.pixelCompact)
            .padding(.top, 4)
        }
        .animation(.snappy, value: translation)
    }

    private func manage(_ game: GameProject) -> some View {
        Panel(title: "Manage") {
            Button {
                picker = .patch
            } label: {
                ManageRow(title: "Apply a Patch", systemImage: "bandage")
            }
            .disabled(patchProgress != nil)
            if let patchProgress {
                ProgressView(value: patchProgress)
                    .tint(Theme.Colors.ember)
                    .accessibilityLabel("Import progress")
            } else {
                Text("Add a translation patch, a fix or a newer version over this game. Your saves are kept.")
                    .font(Theme.Fonts.caption)
                    .foregroundStyle(Theme.Colors.textSecondary)
            }
            Divider().overlay(Theme.Colors.textSecondary.opacity(0.3))
            Button {
                newName = game.name
                isRenaming = true
            } label: {
                ManageRow(title: "Rename", systemImage: "pencil")
            }
            Divider().overlay(Theme.Colors.textSecondary.opacity(0.3))
            Button {
                isConfirmingDelete = true
            } label: {
                ManageRow(title: "Delete Game", systemImage: "trash", isDestructive: true)
            }
        }
        .buttonStyle(.pressable)
    }

    // MARK: - Data

    /// Shows what is on this device right away, then again after merging with iCloud.
    private func refresh() async {
        await refreshLocal()
        guard let game, CloudSaves.isEnabled, CloudSaves.isAccountAvailable else { return }
        isSyncing = true
        await dependencies.cloudSaves.sync(game)
        isSyncing = false
        await refreshLocal()
    }

    private func refreshLocal() async {
        guard let game else { return }
        let directories = dependencies.directories
        let library = SaveLibrary(game: game, directories: directories)
        let result = await Task.detached(priority: .utility) {
            let size = DirectorySize.bytes(at: directories.gameDirectory(for: game.id))
                + DirectorySize.bytes(at: directories.saveDirectory(for: game.id))
            let slots = library.slots()
            let hasSaves = library.hasSaves
            let archive = hasSaves ? try? library.exportArchive() : nil
            let lines = TranslationTable.load(for: game, directories: directories).count
            let isAdded = FileManager.default.fileExists(atPath: TranslationTable.installedFile(for: game, directories: directories).path)
            let translation: TranslationState = lines == 0 ? .none : (isAdded ? .added(lines: lines) : .included(lines: lines))
            let snapshots = SaveSnapshots(game: game, directories: directories).list()
            return (size, slots, hasSaves, archive, translation, snapshots)
        }.value
        sizeOnDisk = result.0
        slots = result.1
        hasSaves = result.2
        exportedSaves = result.3
        translation = result.4
        snapshots = result.5
        translatesWhilePlaying = TranslationSettings.isEnabled(for: game.id)
        gameLanguage = TranslationSettings.sourceLanguage(for: game.id) ?? ""
    }

    private func takeSnapshot(of game: GameProject) async {
        let directories = dependencies.directories
        let saved = await Task.detached { (try? SaveSnapshots(game: game, directories: directories).create()) != nil }.value
        viewModel.toast = saved ? .success(L("Snapshot saved")) : .error(L("Save in the game first"))
        await refreshLocal()
    }

    private func restore(_ snapshot: SaveSnapshots.Snapshot, of game: GameProject) async {
        let directories = dependencies.directories
        let result = await Task.detached { Result { try SaveSnapshots(game: game, directories: directories).restore(snapshot) } }.value
        switch result {
        case .success: viewModel.toast = .success(L("Snapshot restored"))
        case .failure(let error): viewModel.toast = .error(error.localizedDescription)
        }
        await refreshLocal()
    }

    private func addTranslation(_ game: GameProject, from file: URL) async {
        let directories = dependencies.directories
        let result = await Task.detached { Result { try TranslationTable.install(from: file, for: game, directories: directories) } }.value
        switch result {
        case .success(let lines):
            viewModel.toast = .success(L("Translation added: \(lines) lines"))
            await refreshLocal()
        case .failure(let error):
            viewModel.toast = .error(error.localizedDescription)
        }
    }

    private func applyPatch(_ game: GameProject, group: ArchiveVolumes.Group, password: String?) async {
        let directories = dependencies.directories
        patchProgress = 0
        let result = await Task.detached {
            Result {
                try GamePatcher.apply(group, password: password, to: game, directories: directories) { value in
                    Task { @MainActor in if patchProgress != nil { patchProgress = value } }
                }
            }
        }.value
        patchProgress = nil
        switch result {
        case .success(let outcome):
            let files = outcome.replaced + outcome.added
            if files > 0 {
                viewModel.toast = .success(files == 1 ? L("Patch applied: 1 file") : L("Patch applied: \(files) files"))
            } else if let lines = outcome.translationLines {
                viewModel.toast = .success(L("Translation added: \(lines) lines"))
            }
            await refreshLocal()
        case .failure(GameImporter.ImportError.passwordRequired):
            patchPassword = PatchPasswordRequest(group: group, isRetry: false)
        case .failure(GameImporter.ImportError.wrongPassword):
            try? await Task.sleep(for: .milliseconds(700))
            patchPassword = PatchPasswordRequest(group: group, isRetry: true)
        case .failure(let error):
            viewModel.toast = .error(error.localizedDescription)
        }
    }

    private func clearSaves(_ game: GameProject) async {
        let library = SaveLibrary(game: game, directories: dependencies.directories)
        let cloud = dependencies.cloudSaves
        await Task.detached {
            library.removeAll()
            cloud.removeAll(for: game)
        }.value
        viewModel.toast = .info(L("Saves deleted"))
        await refreshLocal()
    }

    private func importSaves(_ game: GameProject, from urls: [URL]) async {
        let library = SaveLibrary(game: game, directories: dependencies.directories)
        let result = await Task.detached { Result { try library.importSaves(from: urls) } }.value
        switch result {
        case .success(let count):
            viewModel.toast = .success(count == 1 ? L("Imported 1 save file") : L("Imported \(count) save files"))
            await refresh()
        case .failure(let error):
            viewModel.toast = .error(error.localizedDescription)
        }
    }
}

/// Titled RPG window used for the detail sections.
private struct Panel<Content: View>: View {
    let title: LocalizedStringKey
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: Theme.Spacing.sm) {
                PixelCursor()
                Text(title)
                    .font(Theme.Fonts.pixelLabel)
                    .textCase(.uppercase)
                    .foregroundStyle(Theme.Colors.gold)
            }
            content
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .pixelFrame(.window)
    }
}

private struct StatRow: View {
    let label: LocalizedStringKey
    let value: String

    var body: some View {
        HStack {
            Text(label).foregroundStyle(Theme.Colors.textSecondary)
            Spacer()
            Text(value).foregroundStyle(Theme.Colors.textPrimary)
        }
        .font(Theme.Fonts.pixelLabel)
        .accessibilityElement(children: .combine)
    }
}

/// One save snapshot: what the game showed, when it was taken, and whether a restore made it.
private struct SnapshotRow: View {
    let snapshot: SaveSnapshots.Snapshot

    var body: some View {
        HStack(spacing: 12) {
            Group {
                if let url = snapshot.thumbnail, let image = UIImage(contentsOfFile: url.path) {
                    Image(uiImage: image)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                } else {
                    Image(systemName: "externaldrive")
                        .font(.title3)
                        .foregroundStyle(Theme.Colors.textSecondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(Theme.Colors.background.opacity(0.6))
                }
            }
            .frame(width: 72, height: 44)
            .clipShape(RoundedRectangle(cornerRadius: 4))

            VStack(alignment: .leading, spacing: 2) {
                Text(snapshot.date.formatted(date: .abbreviated, time: .shortened))
                    .font(Theme.Fonts.headline)
                    .foregroundStyle(Theme.Colors.textPrimary)
                Text(snapshot.kind == .beforeRestore ? "Before a restore" : "Snapshot")
                    .font(Theme.Fonts.caption)
                    .foregroundStyle(Theme.Colors.textSecondary)
            }
            Spacer()
            Image(systemName: "arrow.counterclockwise")
                .font(.footnote.weight(.bold))
                .foregroundStyle(Theme.Colors.textSecondary)
        }
        .padding(.vertical, 2)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

private struct ManageRow: View {
    let title: LocalizedStringKey
    let systemImage: String
    var isDestructive = false

    var body: some View {
        HStack {
            Label(title, systemImage: systemImage)
                .font(Theme.Fonts.headline)
            Spacer()
            Image(systemName: "chevron.right")
                .font(.footnote.weight(.bold))
                .foregroundStyle(Theme.Colors.textSecondary)
        }
        .foregroundStyle(isDestructive ? Theme.Colors.ember : Theme.Colors.textPrimary)
        .padding(.vertical, 6)
        .contentShape(Rectangle())
    }
}
