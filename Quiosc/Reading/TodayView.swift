import SwiftData
import SwiftUI

/// All articles, newest first, tie-break on URL. Read items stay visible
/// unless the Unread filter is on.
struct TodayView: View {
    @EnvironmentObject private var coordinator: RefreshCoordinator
    @EnvironmentObject private var limits: LimitsController

    private static let shownByDefault: Predicate<Article> = #Predicate<Article> { $0.isHiddenByDefault == false }
    private static let failing: Predicate<FeedSource> = #Predicate<FeedSource> { $0.enabled == true && $0.lastError != nil }

    @Query(filter: TodayView.shownByDefault, sort: Article.newestFirst)
    private var articles: [Article]

    @Query(filter: TodayView.failing)
    private var failingFeeds: [FeedSource]

    @State private var unreadOnly = false

    private var visible: [Article] {
        unreadOnly ? articles.filter { !$0.isRead } : articles
    }

    var body: some View {
        List {
            if limits.accessRevoked {
                Label("Screen Time access was turned off. The limit is not running.", systemImage: "exclamationmark.triangle")
                    .font(.footnote)
                    .foregroundStyle(.orange)
            }
            FeedErrorBanner(feeds: failingFeeds)
            ForEach(visible) { article in
                NavigationLink(value: article) {
                    ArticleRow(article: article)
                }
                .saveSwipeAction(for: article)
            }
        }
        .listStyle(.plain)
        .overlay {
            if articles.isEmpty {
                ContentUnavailableView {
                    Label("No papers yet", systemImage: "newspaper")
                } description: {
                    Text(coordinator.isRefreshing ? "Fetching today’s papers…" : "Pull down or tap Refresh.")
                } actions: {
                    Button("Refresh") { Task { await coordinator.refreshAll() } }
                        .disabled(coordinator.isRefreshing)
                }
            }
        }
        .refreshable { await coordinator.refreshAll() }
        .navigationTitle("Today")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Toggle(isOn: $unreadOnly) {
                    Label("Unread", systemImage: unreadOnly ? "circle.inset.filled" : "circle")
                }
                .toggleStyle(.button)
            }
        }
        .articleDestinations()
    }
}

/// Per-paper error, without hiding sibling papers.
struct FeedErrorBanner: View {
    let feeds: [FeedSource]

    var body: some View {
        if !feeds.isEmpty {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(feeds) { feed in
                    Text("\(feed.publication?.shortName ?? "?") · \(feed.sectionName): \(feed.lastError ?? "")")
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
    }
}

extension View {
    /// Shared destinations for every list that shows article rows.
    func articleDestinations() -> some View {
        navigationDestination(for: Article.self) { article in
            ArticleDetailView(article: article)
        }
    }
}
