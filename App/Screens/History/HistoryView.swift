import SwiftUI
import TimingCore

/// Saved sessions, newest first. Tap a card for its full summary; long-press
/// to delete. A privacy policy link sits at the foot. Presented full screen
/// from Home.
struct HistoryView: View {
    let history: HistoryStoreModel
    let onClose: () -> Void

    @State private var path: [UUID] = []

    var body: some View {
        NavigationStack(path: $path) {
            ZStack {
                Palette.background.ignoresSafeArea()
                VStack(spacing: 0) {
                    if history.isLoaded && history.sessions.isEmpty {
                        emptyState
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        list
                    }
                    privacyLink
                }
            }
            .navigationDestination(for: UUID.self) { id in
                if let summary = history.sessions.first(where: { $0.id == id }) {
                    SummaryView(summary: summary, animateIn: false)
                        .toolbarBackground(.hidden, for: .navigationBar)
                } else {
                    // Deleted while open.
                    Palette.background.ignoresSafeArea()
                }
            }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(action: onClose) {
                        Image(systemName: "xmark")
                            .font(.system(size: 16, weight: .bold))
                            .foregroundStyle(Palette.textSecondary)
                            .frame(width: 44, height: 44)
                    }
                    .accessibilityLabel("Close")
                }
                ToolbarItem(placement: .principal) {
                    Eyebrow("HISTORY")
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.hidden, for: .navigationBar)
        }
        .tint(Palette.textPrimary)
        .preferredColorScheme(.dark)
        .task { await history.load() }
    }

    private var list: some View {
        ScrollView {
            LazyVStack(spacing: 12) {
                ForEach(history.sessions) { summary in
                    Button {
                        path.append(summary.id)
                    } label: {
                        HistoryCard(summary: summary)
                    }
                    .buttonStyle(.plain)
                    .contextMenu {
                        Button(role: .destructive) {
                            withAnimation(.cardIn) { history.delete(id: summary.id) }
                        } label: {
                            Label("Delete", systemImage: "trash")
                        }
                    }
                    .transition(.opacity.combined(with: .move(edge: .leading)))
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
        .scrollIndicators(.hidden)
    }

    private var emptyState: some View {
        VStack(spacing: 16) {
            Image(systemName: "music.note.list")
                .font(.system(size: 48, weight: .bold))
                .foregroundStyle(Palette.surfaceRaised)
            Eyebrow("NO SESSIONS YET")
        }
        .accessibilityElement(children: .combine)
    }

    private static let privacyURL = URL(string: "https://thegoldenmule.com/timing-trainer/privacy.html")!

    private var privacyLink: some View {
        Link(destination: Self.privacyURL) {
            Eyebrow("Privacy policy")
                .padding(.horizontal, 20)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .accessibilityLabel("Privacy policy")
        .accessibilityHint("Opens in your browser")
    }
}

#Preview("With sessions") {
    HistoryView(history: .preview(PreviewFixtures.all)) {}
}

#Preview("Empty") {
    HistoryView(history: .preview([])) {}
}
