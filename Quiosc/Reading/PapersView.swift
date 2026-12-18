import SwiftData
import SwiftUI

struct PapersView: View {
    @Query private var feeds: [FeedSource]

    var body: some View {
        List(PublicationID.allOrder, id: \.self) { publication in
            NavigationLink(value: publication) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(publication.displayName).font(.headline)
                    if publication == .adHoc {
                        Text("Pages you shared to Quiosc")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    let failing = feeds.filter { $0.publication == publication && $0.enabled && $0.lastError != nil }
                    if !failing.isEmpty {
                        Text("\(failing.count) feed(s) failing")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .navigationTitle("Papers")
        .navigationDestination(for: PublicationID.self) { publication in
            PaperView(publication: publication)
        }
        .articleDestinations()
    }
}

/// One paper. The New Yorker gets a toggle for its hidden groups, off by default.
struct PaperView: View {
    let publication: PublicationID
    @State private var showHidden = false

    var body: some View {
        PaperArticleList(publication: publication, showHidden: showHidden)
            .id(showHidden)
            .navigationTitle(publication.shortName)
            .toolbar {
                if publication == .newYorker {
                    ToolbarItem(placement: .topBarTrailing) {
                        Toggle("Podcasts, cartoons, humor", isOn: $showHidden)
                            .toggleStyle(.button)
                            .font(.caption)
                    }
                }
            }
    }
}

private struct PaperArticleList: View {
    @EnvironmentObject private var coordinator: RefreshCoordinator
    @Query private var articles: [Article]
    @Query private var feeds: [FeedSource]
    @Query(filter: #Predicate<FeedSource> { $0.enabled == false }) private var disabledFeeds: [FeedSource]
    @AppStorage(FilterSettings.mutedWordsKey) private var mutedRaw = ""
    @Environment(\.modelContext) private var context
    private let isAdHoc: Bool

    /// A paper's own page skips turned-off sections and muted words, but not
    /// the Today-only filters (age, left out of Today).
    private var visible: [Article] {
        let filter = StoryFilter(
            disabledSources: Set(disabledFeeds.map(\.url)),
            mutedWords: FilterSettings.decodeWords(mutedRaw)
        )
        return articles.filter { filter.allows($0, in: .paper) }
    }

    init(publication: PublicationID, showHidden: Bool) {
        isAdHoc = publication == .adHoc
        let raw = publication.rawValue
        let sort = Article.newestFirst
        if showHidden {
            _articles = Query(filter: #Predicate<Article> { $0.publicationRaw == raw }, sort: sort)
        } else {
            _articles = Query(filter: #Predicate<Article> { $0.publicationRaw == raw && $0.isHiddenByDefault == false }, sort: sort)
        }
        _feeds = Query(filter: #Predicate<FeedSource> { $0.publicationRaw == raw && $0.enabled == true && $0.lastError != nil })
    }

    var body: some View {
        // Once per redraw: the list and the empty check share it.
        let shown = visible
        List {
            FeedErrorBanner(lines: FeedErrorBanner.lines(feeds))
            ForEach(shown) { article in
                NavigationLink(value: article) {
                    ArticleRow(article: article)
                }
                .saveSwipeAction(for: article)
                .swipeActions(edge: .trailing) {
                    if isAdHoc {
                        Button("Delete", systemImage: "trash", role: .destructive) {
                            delete(article)
                        }
                    }
                }
            }
        }
        .listStyle(.plain)
        .overlay {
            if shown.isEmpty, isAdHoc {
                ContentUnavailableView(
                    "No shared pages",
                    systemImage: "square.and.arrow.up",
                    description: Text("In Safari or any app, tap Share, then Quiosc. The page is saved here and in Saved.")
                )
            } else if shown.isEmpty {
                ContentUnavailableView("Nothing from this paper yet", systemImage: "newspaper")
            }
        }
        .refreshable { await coordinator.refreshAll() }
    }

    /// Shared pages have no feed to bring them back, so they can be removed.
    private func delete(_ article: Article) {
        if let path = article.archivePath { ArticleArchive.remove(relativePath: path) }
        context.delete(article)
        try? context.save()
    }
}
