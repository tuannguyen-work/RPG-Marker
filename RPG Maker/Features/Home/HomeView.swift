//
//  HomeView.swift
//  RPG Maker
//  SPDX-License-Identifier: GPL-3.0-or-later
//  Copyright (C) 2026 The RPG-Marker Authors. See AUTHORS.
//

import SwiftUI
import UniformTypeIdentifiers

struct HomeView: View {
    @State var viewModel: HomeViewModel
    @Environment(AppDependencies.self) private var dependencies
    @State private var isFilePickerPresented = false
    @State private var gamePendingDeletion: GameProject?
    @State private var playingGame: GameProject?
    #if DEBUG
    private static var didReplay = false
    #endif
    @State private var unsupportedGame: GameProject?
    @State private var isSettingsPresented = false
    @State private var detailGame: GameProject?
    /// Started from the detail sheet: presented once the sheet is gone.
    @State private var pendingPlay: GameProject?
    @State private var isSyncingSaves = false
    @State private var isHelpPresented = false
    @State private var helpTopic: GuideTopic?
    /// The game in the player, kept after it closes so its new saves can be uploaded.
    @State private var sessionGame: GameProject?
    @Namespace private var transition

    private let columns = [GridItem(.adaptive(minimum: 150), spacing: 14)]

    /// Any file can be picked: the parts of a split archive have endings like ".001" and ".r00",
    /// which no archive type covers. A file that isn't a game gets a clear message instead.
    private static let importableTypes: [UTType] = [.archive, .folder, .data]

    var body: some View {
        Group {
            if viewModel.projects.isEmpty && !viewModel.isLoading && viewModel.importState == nil {
                EmptyLibraryView {
                    isFilePickerPresented = true
                } onHelp: {
                    showHelp(.importing)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                library
            }
        }
        .background { AppBackground(style: .sky) }
        .navigationTitle("Library")
        .searchable(text: $viewModel.searchText, prompt: "Search Games")
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button("Settings", image: .iconSettings) {
                    isSettingsPresented = true
                }
            }
            ToolbarItem(placement: .topBarLeading) {
                Button("Guide", image: .iconHelp) {
                    showHelp(nil)
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                sortMenu
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button("Import Game", image: .iconAdd) {
                    isFilePickerPresented = true
                }
                .disabled(viewModel.importState != nil)
            }
        }
        .sheet(isPresented: $isSettingsPresented) {
            SettingsView()
        }
        .sheet(isPresented: $isHelpPresented) {
            HelpSheet(initialTopic: helpTopic)
        }
        .sheet(item: $detailGame, onDismiss: {
            if let game = pendingPlay {
                pendingPlay = nil
                play(game)
            }
        }) { game in
            GameDetailView(gameID: game.id, viewModel: viewModel) { game in
                pendingPlay = game
                detailGame = nil
            }
            .zoomTransition(sourceID: game.id, in: transition)
        }
        .toast($viewModel.toast)
        .overlay(alignment: .top) {
            if isSyncingSaves {
                SyncingBadge()
                    .padding(.top, 8)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .animation(.spring(response: 0.4, dampingFraction: 0.8), value: isSyncingSaves)
        .fileImporter(isPresented: $isFilePickerPresented, allowedContentTypes: Self.importableTypes,
                      allowsMultipleSelection: true) { result in
            guard case .success(let urls) = result, !urls.isEmpty else { return }
            importGames(from: urls)
        }
        .modifier(ArchivePasswordPrompt(viewModel: viewModel) { group, password in
            importGame(from: group, password: password)
        })
        // "Open in…" / share sheet from Files and other apps.
        .onOpenURL { url in
            guard url.isFileURL else { return }
            importGame(from: url)
        }
        .overlay {
            if let state = viewModel.importState {
                ImportStatusView(state: state) {
                    viewModel.importState = nil
                } onHelp: {
                    viewModel.importState = nil
                    showHelp(.troubleshooting)
                }
            }
        }
        .confirmationDialog(
            "Delete this game?",
            isPresented: Binding(get: { gamePendingDeletion != nil }, set: { if !$0 { gamePendingDeletion = nil } }),
            presenting: gamePendingDeletion
        ) { game in
            Button("Delete \(game.name)", role: .destructive) {
                Task { await viewModel.delete(game) }
            }
        } message: { _ in
            Text("The game files and its saves are removed from this device. Export the saves from the game's details first to keep them.")
        }
        .alert(
            "Not playable yet",
            isPresented: Binding(get: { unsupportedGame != nil }, set: { if !$0 { unsupportedGame = nil } }),
            presenting: unsupportedGame
        ) { _ in
            Button("OK", role: .cancel) {}
        } message: { game in
            Text("RPG Maker \(game.engine.displayName) games will be playable in a future update. MV and MZ games can be played now.")
        }
        .fullScreenCover(item: $playingGame, onDismiss: {
            Task { await viewModel.load() }
            if let game = sessionGame {
                sessionGame = nil
                Task { await dependencies.cloudSaves.sync(game, timeout: .seconds(30)) }
                #if DEBUG
                // `-replayOnce`, or `-thenPlay <part of a name>`: after the game quits, start it again or
                // another one, once (tests running a second game in one process).
                let arguments = ProcessInfo.processInfo.arguments
                var next: GameProject?
                if let index = arguments.firstIndex(of: "-thenPlay"), arguments.indices.contains(index + 1) {
                    next = viewModel.projects.first { $0.name.localizedCaseInsensitiveContains(arguments[index + 1]) }
                } else if arguments.contains("-replayOnce") {
                    next = game
                }
                if let next, !Self.didReplay {
                    Self.didReplay = true
                    Task {
                        try? await Task.sleep(for: .seconds(2))
                        play(next)
                    }
                }
                #endif
            }
        }) { game in
            switch game.engine.runtime {
            case .web:
                PlayerView(viewModel: PlayerViewModel(
                    game: game,
                    directories: dependencies.directories,
                    repository: dependencies.projectRepository
                ))
            case .rgss:
                RGSSPlayerView(game: game, directories: dependencies.directories, repository: dependencies.projectRepository)
            case .easyRPG:
                EasyRPGPlayerView(game: game, directories: dependencies.directories, repository: dependencies.projectRepository)
            }
        }
        .task {
            await viewModel.load()
            #if DEBUG
            // Launch with `-autoplay` (first playable game) or `-autoplay <part of a name>`.
            let arguments = ProcessInfo.processInfo.arguments
            isSettingsPresented = arguments.contains("-showSettings")
            if arguments.contains("-showDetail") { detailGame = viewModel.continueGame ?? viewModel.projects.first }
            // `-importAndPlay <path to a ZIP>`: import a game from the Mac (simulator), or from the app's
            // Documents folder when the path is relative (a device), and start it.
            if let index = arguments.firstIndex(of: "-importAndPlay"), arguments.indices.contains(index + 1) {
                let path = arguments[index + 1]
                let url = path.hasPrefix("/") ? URL(filePath: path) : URL.documentsDirectory.appending(path: path)
                let name = url.deletingPathExtension().lastPathComponent
                var game = viewModel.projects.first { $0.name == name }
                if game == nil { game = await viewModel.importGame(from: url) }
                if let game { play(game) }
            }
            if let index = arguments.firstIndex(of: "-showGuide") {
                showHelp(arguments.indices.contains(index + 1) ? GuideTopic(rawValue: arguments[index + 1]) : nil)
            }
            // `-selectLanguage ja`: pick a language 2 s after launch, as the Language screen does.
            if let index = arguments.firstIndex(of: "-selectLanguage"), arguments.indices.contains(index + 1),
               let language = AppLanguage(rawValue: arguments[index + 1]), AppLanguage.current != language {
                try? await Task.sleep(for: .seconds(2))
                AppLanguage.select(language)
            }
            // `-applyPatch <part of a name> <path>` (may be given several times): apply a patch or a
            // translation table to a game, as Apply a Patch in its details does. Runs before `-autoplay`.
            for index in arguments.indices where arguments[index] == "-applyPatch" && arguments.indices.contains(index + 2) {
                guard let game = viewModel.projects.first(where: { $0.name.localizedCaseInsensitiveContains(arguments[index + 1]) }) else { continue }
                let group = ArchiveVolumes.group(around: URL(filePath: arguments[index + 2]))
                let directories = dependencies.directories
                let result = await Task.detached {
                    Result { try GamePatcher.apply(group, password: nil, to: game, directories: directories) { _ in } }
                }.value
                print("[PATCH] \(game.name) <- \(group.first.lastPathComponent): \(result)")
            }
            // `-restoreLatestSnapshot <part of a name>`: restore the game's newest manual snapshot, as its
            // details screen does.
            if let index = arguments.firstIndex(of: "-restoreLatestSnapshot"), arguments.indices.contains(index + 1),
               let game = viewModel.projects.first(where: { $0.name.localizedCaseInsensitiveContains(arguments[index + 1]) }) {
                let store = SaveSnapshots(game: game, directories: dependencies.directories)
                if let snapshot = store.list().first(where: { $0.kind == .manual }) {
                    print("[SNAPSHOT] restore \(snapshot.id): \(Result { try store.restore(snapshot) })")
                }
            }
            if let index = arguments.firstIndex(of: "-autoplay") {
                let name = arguments.indices.contains(index + 1) ? arguments[index + 1] : ""
                if let game = viewModel.projects.first(where: {
                    $0.engine.isPlayable && (name.isEmpty || $0.name.localizedCaseInsensitiveContains(name))
                }) {
                    play(game)
                }
            }
            #endif
        }
    }

    private func play(_ game: GameProject) {
        guard game.engine.isPlayable else {
            unsupportedGame = game
            return
        }
        guard !isSyncingSaves else { return }
        Task {
            // Pull saves made on other devices first; the badge only shows when it takes a moment.
            let badge = Task {
                try await Task.sleep(for: .milliseconds(400))
                isSyncingSaves = true
            }
            await dependencies.cloudSaves.sync(game, timeout: .seconds(6))
            badge.cancel()
            isSyncingSaves = false
            sessionGame = game
            playingGame = game
        }
    }

    private func showHelp(_ topic: GuideTopic?) {
        helpTopic = topic
        isHelpPresented = true
    }

    private func importGame(from url: URL) {
        importGame(from: ArchiveVolumes.group(around: url), password: nil)
    }

    private func importGame(from group: ArchiveVolumes.Group, password: String?) {
        Task {
            // A game played before on this or another device gets its iCloud saves back.
            if let game = await viewModel.importGame(from: group, password: password) {
                await dependencies.cloudSaves.sync(game)
            }
        }
    }

    /// Several picked files: the parts of one split archive, or several games.
    private func importGames(from urls: [URL]) {
        guard urls.count > 1 else { return importGame(from: urls[0]) }
        Task {
            for group in ArchiveVolumes.groups(of: urls) {
                guard let game = await viewModel.importGame(from: group) else { break }
                await dependencies.cloudSaves.sync(game)
            }
        }
    }

    private var sortMenu: some View {
        Menu {
            Picker("Sort By", selection: $viewModel.sort.animation(.snappy)) {
                ForEach(LibrarySort.allCases) { sort in
                    Label(sort.title, systemImage: sort.systemImage).tag(sort)
                }
            }
        } label: {
            Label("Sort", image: .iconSort)
        }
        .disabled(viewModel.projects.count < 2)
    }

    private var library: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Spacing.lg) {
                if let game = viewModel.continueGame, !viewModel.isNarrowed {
                    ContinueCard(game: game) {
                        play(game)
                    }
                    .transition(.move(edge: .top).combined(with: .opacity))
                }

                if !viewModel.projects.isEmpty {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack(alignment: .firstTextBaseline) {
                            Text(viewModel.isNarrowed ? "Results" : "All Games")
                                .font(Theme.Fonts.title)
                                .foregroundStyle(Theme.Colors.textPrimary)
                            Spacer()
                            Text("\(viewModel.visibleProjects.count)")
                                .font(Theme.Fonts.pixelLabel)
                                .foregroundStyle(Theme.Colors.textSecondary)
                                .contentTransition(.numericText())
                        }
                        if viewModel.availableFilters.count > 1 {
                            LibraryFilterBar(filters: viewModel.availableFilters, selection: $viewModel.filter)
                                .padding(.horizontal, -20)
                        }
                    }

                    let games = viewModel.visibleProjects
                    if games.isEmpty {
                        noResults
                    } else {
                        LazyVGrid(columns: columns, spacing: 16) {
                            ForEach(games) { game in
                                card(for: game)
                                    .transition(.scale(scale: 0.85).combined(with: .opacity))
                            }
                        }
                    }
                }
            }
            .padding(20)
            .animation(.spring(response: 0.4, dampingFraction: 0.85), value: viewModel.visibleProjects.map(\.id))
            .animation(.spring(response: 0.4, dampingFraction: 0.85), value: viewModel.isNarrowed)
        }
        .scrollDismissesKeyboard(.immediately)
        .refreshable { await viewModel.load() }
    }

    private func card(for game: GameProject) -> some View {
        Button {
            play(game)
        } label: {
            GameCard(game: game, isHighlighted: game.id == viewModel.continueGame?.id)
        }
        .buttonStyle(.pressable)
        .matchedTransitionSourceIfAvailable(id: game.id, in: transition)
        .overlay(alignment: .bottomTrailing) {
            Button {
                detailGame = game
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(Theme.Colors.textSecondary)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.pressable)
            .padding(.trailing, 2)
            .padding(.bottom, 6)
            .accessibilityLabel("Details for \(game.name)")
        }
        .contextMenu {
            Button("Play", systemImage: "play.fill") {
                play(game)
            }
            Button(game.isFavorite ? "Remove from Favorites" : "Add to Favorites",
                   systemImage: game.isFavorite ? "star.slash" : "star") {
                Task { await viewModel.toggleFavorite(game) }
            }
            Button("Details", systemImage: "info.circle") {
                detailGame = game
            }
            Divider()
            Button("Delete", systemImage: "trash", role: .destructive) {
                gamePendingDeletion = game
            }
        } preview: {
            GameCard(game: game)
                .frame(width: 220)
                .environment(dependencies)
        }
    }

    private var noResults: some View {
        VStack(spacing: 10) {
            Image(systemName: viewModel.filter == .favorites && viewModel.searchText.isEmpty ? "star" : "magnifyingglass")
                .font(.system(size: 32, weight: .bold))
                .foregroundStyle(Theme.Colors.textSecondary)
            Text("No games found")
                .font(Theme.Fonts.headline)
                .foregroundStyle(Theme.Colors.textPrimary)
            Text("Try a different name or filter.")
                .font(Theme.Fonts.caption)
                .foregroundStyle(Theme.Colors.textSecondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 40)
        .transition(.opacity)
    }
}

private extension View {
    /// iOS 18 zoom from the tapped card into the sheet; the standard slide before that.
    @ViewBuilder
    func zoomTransition(sourceID: some Hashable, in namespace: Namespace.ID) -> some View {
        if #available(iOS 18.0, *) {
            navigationTransition(.zoom(sourceID: sourceID, in: namespace))
        } else {
            self
        }
    }

    @ViewBuilder
    func matchedTransitionSourceIfAvailable(id: some Hashable, in namespace: Namespace.ID) -> some View {
        if #available(iOS 18.0, *) {
            matchedTransitionSource(id: id, in: namespace)
        } else {
            self
        }
    }
}

#Preview("Library") {
    let dependencies = AppDependencies.preview
    NavigationStack {
        HomeView(viewModel: HomeViewModel(repository: dependencies.projectRepository, importer: dependencies.gameImporter))
    }
    .environment(dependencies)
    .preferredColorScheme(.dark)
}

#Preview("Empty") {
    let dependencies = AppDependencies(directories: .temporary(), projectRepository: InMemoryProjectRepository())
    NavigationStack {
        HomeView(viewModel: HomeViewModel(repository: dependencies.projectRepository, importer: dependencies.gameImporter))
    }
    .environment(dependencies)
    .preferredColorScheme(.dark)
}

/// Asks for the password of an encrypted archive, then imports it again.
private struct ArchivePasswordPrompt: ViewModifier {
    @Bindable var viewModel: HomeViewModel
    let onSubmit: (ArchiveVolumes.Group, String) -> Void
    @State private var password = ""

    func body(content: Content) -> some View {
        content.alert(
            viewModel.passwordRequest?.isRetry == true ? Text("Wrong Password") : Text("Password Required"),
            isPresented: Binding(get: { viewModel.passwordRequest != nil }, set: { if !$0 { viewModel.cancelPasswordRequest() } }),
            presenting: viewModel.passwordRequest
        ) { request in
            SecureField("Password", text: $password)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            Button("Import") {
                let entered = password
                password = ""
                viewModel.passwordRequest = nil
                onSubmit(request.group, entered)
            }
            Button("Cancel", role: .cancel) {
                password = ""
                viewModel.cancelPasswordRequest()
            }
        } message: { request in
            Text(request.isRetry ? "That password didn't work. Check it and try again." : "This archive is protected with a password.")
        }
        #if DEBUG
        // `-archivePasswords wrong,right`: answer each password prompt with the next entry, 3 s after
        // it appears (the simulator's alert can't be typed into from a script).
        .onChange(of: viewModel.passwordRequest) { _, request in
            guard let request, let index = ProcessInfo.processInfo.arguments.firstIndex(of: "-archivePasswords"),
                  ProcessInfo.processInfo.arguments.indices.contains(index + 1) else { return }
            let passwords = ProcessInfo.processInfo.arguments[index + 1].split(separator: ",").map(String.init)
            guard debugAnswers < passwords.count else { return }
            let answer = passwords[debugAnswers]
            debugAnswers += 1
            Task {
                try? await Task.sleep(for: .seconds(3))
                viewModel.passwordRequest = nil
                onSubmit(request.group, answer)
            }
        }
        #endif
    }

    #if DEBUG
    @State private var debugAnswers = 0
    #endif
}
