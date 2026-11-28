import SwiftData
import SwiftUI

/// Saved rows, newest published first — the same order as the other lists.
struct SavedView: View {
    private static let savedOnly: Predicate<Article> = #Predicate<Article> { $0.isSaved == true }

    @Query(filter: SavedView.savedOnly, sort: Article.newestFirst)
    private var articles: [Article]

    var body: some View {
        List(articles) { article in
            NavigationLink(value: article) {
                ArticleRow(article: article)
            }
            .saveSwipeAction(for: article)
        }
        .listStyle(.plain)
        .overlay {
            if articles.isEmpty {
                ContentUnavailableView(
                    "Nothing saved",
                    systemImage: "bookmark",
                    description: Text("Saved stories are kept past the 14-day cleanup.")
                )
            }
        }
        .navigationTitle("Saved")
        .articleDestinations()
    }
}
