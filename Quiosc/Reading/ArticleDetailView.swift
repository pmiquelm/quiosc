import SwiftUI
import WebKit

/// Tapping a row stays inside Quiosc. Guardian/Ara with a stored body open
/// the native reader; everything else opens the publisher's own logged-in
/// page in the in-app web view. There is no Safari-app path.
struct ArticleDetailView: View {
    @Bindable var article: Article
    @State private var linkURL: URL?

    var body: some View {
        content
            .navigationTitle(article.publication?.shortName ?? "")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(.hidden, for: .tabBar)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        article.isSaved.toggle()
                    } label: {
                        Label(article.isSaved ? "Unsave" : "Save", systemImage: article.isSaved ? "bookmark.fill" : "bookmark")
                    }
                }
            }
            .navigationDestination(item: $linkURL) { url in
                PublisherWebView(url: url)
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar(.hidden, for: .tabBar)
            }
            .onAppear {
                if !article.isRead { article.isRead = true }
                // iOS may have purged Caches; forget a path whose file is gone.
                if article.archivePath != nil, ArticleArchive.existingFile(for: article) == nil {
                    article.archivePath = nil
                }
            }
    }

    @ViewBuilder
    private var content: some View {
        if let bodyHTML = article.nativeBodyHTML {
            NativeReaderView(html: NativeReaderPage.html(for: article, bodyHTML: bodyHTML)) { url in
                linkURL = url
            }
            .ignoresSafeArea(edges: .bottom)
        } else if let url = article.url {
            PublisherWebView(
                url: url,
                archiveFile: ArticleArchive.existingFile(for: article),
                onLiveLoadFinished: archiveAfterVisit
            )
            .ignoresSafeArea(edges: .bottom)
        } else {
            ContentUnavailableView("This story has no link", systemImage: "link")
        }
    }

    /// No archive yet: save this visit so the next open is instant and offline.
    private func archiveAfterVisit(_ webView: WKWebView) {
        guard PrefetchSettings.enabled, ArticleArchive.existingFile(for: article) == nil else { return }
        let article = article
        webView.createWebArchiveData { result in
            guard case .success(let data) = result, !data.isEmpty else { return }
            Task { @MainActor in
                try? ArticleArchive.write(data, for: article)
            }
        }
    }
}
