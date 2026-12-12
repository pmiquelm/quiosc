import SwiftData
import SwiftUI

/// All articles, newest first, tie-break on URL. Read items stay visible
/// unless the Unread filter is on.
///
/// The list itself is `TodayList`, which only redraws when the stories or
/// what it is given change: a refresh touches every feed's status several
/// times, and the toolbar and search box redraw this view, and none of that
/// should filter every stored story again.
struct TodayView: View {
    @EnvironmentObject private var coordinator: RefreshCoordinator
    @EnvironmentObject private var limits: LimitsController

    private static let failing: Predicate<FeedSource> = #Predicate<FeedSource> { $0.enabled == true && $0.lastError != nil }
    private static let disabled: Predicate<FeedSource> = #Predicate<FeedSource> { $0.enabled == false }

    @Query(filter: TodayView.disabled)
    private var disabledFeeds: [FeedSource]

    @Query(filter: TodayView.failing)
    private var failingFeeds: [FeedSource]

    @AppStorage(FilterSettings.unreadOnlyKey) private var unreadOnly = false
    @AppStorage(FilterSettings.todayExcludedKey) private var excludedRaw = ""
    @AppStorage(FilterSettings.mutedWordsKey) private var mutedRaw = ""
    @AppStorage(FilterSettings.todayMaxDaysKey) private var maxDays = FilterSettings.defaultMaxDays
    @AppStorage(FilterSettings.hideNewYorkerExtrasKey) private var hideNewYorkerExtras = true

    @State private var searchText = ""
    /// `searchText` once typing pauses, so each key does not search every story.
    @State private var query = ""

    var body: some View {
        TodayList(
            settings: TodayList.Settings(
                unreadOnly: unreadOnly,
                excludedRaw: excludedRaw,
                mutedRaw: mutedRaw,
                maxDays: maxDays,
                hideNewYorkerExtras: hideNewYorkerExtras,
                disabledSources: Set(disabledFeeds.map(\.url)),
                search: query
            ),
            accessRevoked: limits.accessRevoked,
            feedErrors: FeedErrorBanner.lines(failingFeeds),
            isRefreshing: coordinator.isRefreshing,
            refresh: { [coordinator] in await coordinator.refreshAll() }
        )
        .equatable()
        .refreshable { await coordinator.refreshAll() }
        .searchable(text: $searchText, prompt: "Headline, writer, section")
        .task(id: searchText) {
            if searchText.isEmpty {
                query = ""
                return
            }
            do { try await Task.sleep(for: .milliseconds(250)) } catch { return }
            query = searchText
        }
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

private struct TodayList: View, Equatable {
    struct Settings: Equatable {
        var unreadOnly: Bool
        var excludedRaw: String
        var mutedRaw: String
        var maxDays: Int
        var hideNewYorkerExtras: Bool
        var disabledSources: Set<String>
        var search: String
    }

    let settings: Settings
    let accessRevoked: Bool
    let feedErrors: [String]
    let isRefreshing: Bool
    let refresh: () async -> Void

    @Query(sort: Article.newestFirst)
    private var articles: [Article]

    nonisolated static func == (a: TodayList, b: TodayList) -> Bool {
        a.settings == b.settings && a.accessRevoked == b.accessRevoked
            && a.feedErrors == b.feedErrors && a.isRefreshing == b.isRefreshing
    }

    /// Settings › Papers and Today. Read stays visible unless Unread is on.
    /// While searching: every stored story that matches, ignoring Today's filters.
    private func visible() -> [Article] {
        let search = ArticleSearch(settings.search)
        if !search.isEmpty {
            return articles.filter(search.matches)
        }
        let filter = StoryFilter(
            excludedFromToday: FilterSettings.decodePapers(settings.excludedRaw),
            disabledSources: settings.disabledSources,
            mutedWords: FilterSettings.decodeWords(settings.mutedRaw),
            todayMaxDays: settings.maxDays,
            hideNewYorkerExtras: settings.hideNewYorkerExtras
        )
        let now = Date()
        let unreadOnly = settings.unreadOnly
        return articles.filter { article in
            (!unreadOnly || !article.isRead) && filter.allows(article, in: .today, now: now)
        }
    }

    var body: some View {
        // Once per redraw: the list and the empty-state checks share it.
        let shown = visible()
        List {
            if accessRevoked {
                Label("Screen Time access was turned off. The limit is not running.", systemImage: "exclamationmark.triangle")
                    .font(.footnote)
                    .foregroundStyle(.orange)
            }
            FeedErrorBanner(lines: feedErrors)
            ForEach(shown) { article in
                NavigationLink(value: article) {
                    ArticleRow(article: article)
                }
                .saveSwipeAction(for: article)
            }
        }
        .listStyle(.plain)
        .overlay {
            if shown.isEmpty, !articles.isEmpty, !settings.search.isEmpty {
                ContentUnavailableView.search(text: settings.search)
            } else if shown.isEmpty, !articles.isEmpty {
                ContentUnavailableView(
                    settings.unreadOnly ? "All read" : "Nothing matches your filters",
                    systemImage: "line.3.horizontal.decrease.circle",
                    description: Text("Change what Today shows in Settings.")
                )
            } else if articles.isEmpty {
                ContentUnavailableView {
                    Label("No papers yet", systemImage: "newspaper")
                } description: {
                    Text(isRefreshing ? "Fetching today’s papers…" : "Pull down or tap Refresh.")
                } actions: {
                    Button("Refresh") { Task { await refresh() } }
                        .disabled(isRefreshing)
                }
            }
        }
    }
}

/// Per-paper error, without hiding sibling papers.
struct FeedErrorBanner: View {
    let lines: [String]

    static func lines(_ feeds: [FeedSource]) -> [String] {
        feeds.map { "\($0.publication?.shortName ?? "?") · \($0.sectionName): \($0.lastError ?? "")" }
    }

    var body: some View {
        if !lines.isEmpty {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                    Text(line)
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
