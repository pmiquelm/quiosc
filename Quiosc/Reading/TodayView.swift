import SwiftData
import SwiftUI

/// All articles, newest first, tie-break on URL. Read items stay visible
/// unless the Unread filter is on.
struct TodayView: View {
    @EnvironmentObject private var coordinator: RefreshCoordinator
    @EnvironmentObject private var limits: LimitsController

    private static let failing: Predicate<FeedSource> = #Predicate<FeedSource> { $0.enabled == true && $0.lastError != nil }

    @Query(sort: Article.newestFirst)
    private var articles: [Article]

    @Query private var feeds: [FeedSource]

    @Query(filter: TodayView.failing)
    private var failingFeeds: [FeedSource]

    @AppStorage(FilterSettings.unreadOnlyKey) private var unreadOnly = false
    @AppStorage(FilterSettings.todayExcludedKey) private var excludedRaw = ""
    @AppStorage(FilterSettings.mutedWordsKey) private var mutedRaw = ""
    @AppStorage(FilterSettings.todayMaxDaysKey) private var maxDays = FilterSettings.defaultMaxDays
    @AppStorage(FilterSettings.hideNewYorkerExtrasKey) private var hideNewYorkerExtras = true

    @State private var searchText = ""

    /// Settings › Papers and Today. Read stays visible unless Unread is on.
    /// While searching: every stored story that matches, ignoring Today's filters.
    private var visible: [Article] {
        let search = ArticleSearch(searchText)
        if !search.isEmpty {
            return articles.filter(search.matches)
        }
        let filter = StoryFilter(
            excludedFromToday: FilterSettings.decodePapers(excludedRaw),
            disabledSources: Set(feeds.filter { !$0.enabled }.map(\.url)),
            mutedWords: FilterSettings.decodeWords(mutedRaw),
            todayMaxDays: maxDays,
            hideNewYorkerExtras: hideNewYorkerExtras
        )
        let now = Date()
        return articles.filter { article in
            (!unreadOnly || !article.isRead) && filter.allows(article, in: .today, now: now)
        }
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
            if visible.isEmpty, !articles.isEmpty, !searchText.isEmpty {
                ContentUnavailableView.search(text: searchText)
            } else if visible.isEmpty, !articles.isEmpty {
                ContentUnavailableView(
                    unreadOnly ? "All read" : "Nothing matches your filters",
                    systemImage: "line.3.horizontal.decrease.circle",
                    description: Text("Change what Today shows in Settings.")
                )
            } else if articles.isEmpty {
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
        .searchable(text: $searchText, prompt: "Headline, writer, section")
        .autocorrectionDisabled()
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
