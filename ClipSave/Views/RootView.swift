import SwiftUI

struct RootView: View {
    @EnvironmentObject private var state: AppState

    var body: some View {
        GeometryReader { geo in
            ZStack {
                Color(nsColor: .windowBackgroundColor)
                    .opacity(0.82)
                    .ignoresSafeArea()
                if state.locked {
                    LoginView()
                } else {
                    let wide = geo.size.width >= 800
                    Group {
                        if wide {
                            NormalModeView()
                        } else {
                            MinimalModeView()
                        }
                    }
                    .onAppear {
                        state.onViewModeChanged(isWide: wide)
                    }
                    .onChange(of: wide) { _, newValue in
                        state.onViewModeChanged(isWide: newValue)
                    }
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .sheet(isPresented: $state.showSettings) {
            SettingsView()
                .environmentObject(state)
        }
        .sheet(isPresented: $state.showScriptSelector) {
            ScriptSelectorView()
                .environmentObject(state)
        }
    }
}
