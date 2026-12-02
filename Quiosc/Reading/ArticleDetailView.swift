import SwiftUI
import WebKit

/// Tapping a row stays inside Quiosc. Guardian/Ara with a stored body open
/// the native reader; everything else opens the publisher's own logged-in
/// page in the in-app web view, shown as a Reader view when Reader is on.
/// The only way out is the "Open in the paper’s app" button.
struct ArticleDetailView: View {
    @Bindable var article: Article
    @State private var linkURL: URL?
    /// Read once, so saving the place while scrolling does not redraw this view.
    @State private var startParagraph: Int?
    @State private var startFraction: Double?
    /// Usage: words read and time on this story.
    @StateObject private var tracker: ReadingTracker
    @State private var nativeHandle = WebViewHandle()
    @Environment(\.scenePhase) private var scenePhase

    init(article: Article) {
        _article = Bindable(article)
        _startParagraph = State(initialValue: article.readingParagraph)
        _startFraction = State(initialValue: article.readingFraction)
        _tracker = StateObject(wrappedValue: ReadingTracker(article: article))
    }

    var body: some View {
        content
            .navigationTitle(article.publication?.shortName ?? "")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(.hidden, for: .tabBar)
            .toolbar {
                // Web stories get this button, and Reader, from ReadableWebView.
                if article.nativeBodyHTML != nil, let url = article.url {
                    ToolbarItem(placement: .topBarTrailing) {
                        OpenOutsideButton(url: url)
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        article.isSaved.toggle()
                        if article.isSaved { ArchivePrefetcher.saveSoon() }
                    } label: {
                        Label(article.isSaved ? "Unsave" : "Save", systemImage: article.isSaved ? "bookmark.fill" : "bookmark")
                    }
                }
            }
            .navigationDestination(item: $linkURL) { url in
                ReadableWebView(url: url)
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar(.hidden, for: .tabBar)
            }
            .onAppear {
                if !article.isRead { article.isRead = true }
                // Web stories tell the tracker what is on screen from ReadableWebView.
                if article.nativeBodyHTML != nil { tracker.show(.document(nativeHandle)) }
                tracker.resume()
                // iOS may have purged Caches; forget a path whose file is gone.
                if article.archivePath != nil, ArticleArchive.existingFile(for: article) == nil {
                    article.archivePath = nil
                }
            }
            // Also when a link followed from the story covers it.
            .onDisappear { tracker.pause() }
            .onChange(of: scenePhase) { _, phase in
                if phase != .active { ReadingLog.shared.saveNow() }
            }
    }

    @ViewBuilder
    private var content: some View {
        if let bodyHTML = article.nativeBodyHTML {
            NativeReaderView(
                html: NativeReaderPage.html(for: article, bodyHTML: bodyHTML),
                startParagraph: startParagraph,
                onParagraph: { [article] in article.readingParagraph = $0 },
                handle: nativeHandle
            ) { url in
                linkURL = url
            }
            .ignoresSafeArea(edges: .bottom)
            .readerBackdrop()
        } else if let url = article.url {
            ReadableWebView(
                url: url,
                article: article,
                archiveFile: ArticleArchive.existingFile(for: article),
                onLeaveLivePage: archiveOnLeave,
                startFraction: startFraction,
                onScrollFraction: { [article] in article.readingFraction = $0 },
                startParagraph: startParagraph,
                onParagraph: { [article] in article.readingParagraph = $0 },
                tracker: tracker
            )
        } else {
            ContentUnavailableView("This story has no link", systemImage: "link")
        }
    }

    /// Leaving a live page: the owner has now opened this site in Quiosc, so
    /// its stories may be prefetched. Save this visit (cookie banner already
    /// answered) so the next open is instant and offline.
    private func archiveOnLeave(_ webView: WKWebView) {
        if let url = article.url {
            // Static, not @EnvironmentObject: this runs as the view is torn down.
            ArchivePrefetcher.current?.siteWasOpened(url)
        }
        // Only if the story itself is still on screen, not a link followed from it.
        guard PrefetchSettings.enabled,
              let shown = webView.url.map(canonicalArticleURL),
              let story = article.url,
              PrefetchSettings.siteKey(shown) == PrefetchSettings.siteKey(story),
              shown.path == story.path
        else { return }
        let article = article
        webView.createWebArchiveData { result in
            _ = webView // keep the view alive until the archive is written
            guard case .success(let data) = result, !data.isEmpty else { return }
            Task { @MainActor in
                try? ArticleArchive.write(data, for: article)
            }
        }
    }
}
