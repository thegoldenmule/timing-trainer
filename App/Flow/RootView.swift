import SwiftUI

@MainActor
struct RootView: View {
    @State private var model = AppModel()
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        let session = model.session
        ZStack {
            Palette.background.ignoresSafeArea()

            switch session.phase {
            case .home:
                HomeView(session: session, showingHistory: $model.showingHistory)
                    .transition(.slideUp)
            case .permissionDenied:
                MicDeniedView(session: session)
                    .transition(.slideUp)
            case .calibrating:
                CalibrateView(session: session)
                    .transition(.slideUp)
            case .live:
                if let live = session.liveSession {
                    LiveView(live: live, mode: session.lastConfig?.mode ?? .standard) {
                        Task { await session.stop() }
                    }
                    .transition(.slideUp)
                }
            case .summary(let summary):
                SummaryView(summary: summary) { session.dismissSummary() }
                    .transition(.slideUp)
            }
        }
        .animation(.cardIn, value: session.phase)
        .preferredColorScheme(.dark)
        .fullScreenCover(isPresented: $model.showingHistory) {
            HistoryView(history: model.history) { model.showingHistory = false }
        }
        .task { await model.history.load() }
        .onChange(of: scenePhase) { _, newPhase in
            switch newPhase {
            case .background:
                Task { await session.handleBackgrounded() }
            case .active:
                Task { await session.recheckPermission() }
            default:
                break
            }
        }
    }
}

extension AnyTransition {
    /// Wrapped-style: cards slide up and fade in.
    static var slideUp: AnyTransition {
        .asymmetric(
            insertion: .move(edge: .bottom).combined(with: .opacity),
            removal: .opacity
        )
    }
}
