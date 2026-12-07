//
//  RootView.swift
//  RPG Maker
//  SPDX-License-Identifier: GPL-3.0-or-later
//  Copyright (C) 2026 The RPG-Marker Authors. See AUTHORS.
//

import SwiftUI

struct RootView: View {
    @Environment(AppDependencies.self) private var dependencies
    @AppStorage("hasCompletedOnboarding") private var hasCompletedOnboarding = false
    @State private var showsSplash = true
    @State private var language = AppLanguage.current

    var body: some View {
        NavigationStack {
            HomeView(viewModel: HomeViewModel(
                repository: dependencies.projectRepository,
                importer: dependencies.gameImporter
            ))
        }
        // A new language rebuilds the screens, so text made outside views is redone too.
        .id(language)
        .environment(\.locale, language.locale)
        .environment(\.layoutDirection, language.isRightToLeft ? .rightToLeft : .leftToRight)
        .onReceive(NotificationCenter.default.publisher(for: AppLanguage.didChange)) { _ in
            language = AppLanguage.current
        }
        .tint(Theme.Colors.ember)
        .preferredColorScheme(.dark)
        .overlay {
            if showsSplash {
                SplashView { showsSplash = false }
            }
        }
        // The introduction waits for the splash, so it doesn't cover it.
        .fullScreenCover(isPresented: Binding(
            get: { !hasCompletedOnboarding && !showsSplash },
            set: { hasCompletedOnboarding = !$0 }
        )) {
            OnboardingView { hasCompletedOnboarding = true }
                .environment(\.locale, language.locale)
                .environment(\.layoutDirection, language.isRightToLeft ? .rightToLeft : .leftToRight)
                .preferredColorScheme(.dark)
        }
    }
}

#Preview {
    RootView()
        .environment(AppDependencies.preview)
}
