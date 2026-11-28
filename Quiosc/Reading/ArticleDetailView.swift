import SwiftUI
import WebKit

/// Tapping a row stays inside Quiosc. Guardian/Ara with a stored body open
/// the native reader; everything else opens the publisher's own logged-in
/// page in the in-app web view. There is no Safari-app path.
struct ArticleDetailView: View {
    @Bindable var article: Article
    @State private var linkURL: URL?
    @State private var showReader = false
    @State private var webHandle = WebViewHandle()
    @State private var readerPage: ReaderExtractor.Page?
    @State private var extracting = false
    /// Read once, so saving the place while scrolling does not redraw this view.
    @State private var startParagraph: Int?
    @State private var startFraction: Double?

    init(article: Article) {
        _article = Bindable(article)
        _startParagraph = State(initialValue: article.readingParagraph)
        _startFraction = State(initialValue: article.readingFraction)
    }

    var body: some View {
        content
            .navigationTitle(article.publication?.shortName ?? "")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(.hidden, for: .tabBar)
            .toolbar {
                // Web stories only: Guardian and full Ara text are already clean.
                if article.url != nil, article.nativeBodyHTML == nil {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button {
                            openReader()
                        } label: {
                            Label("Reader", systemImage: "doc.plaintext")
                        }
                        .disabled(extracting)
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        article.isSaved.toggle()
                    } label: {
                        Label(article.isSaved ? "Unsave" : "Save", systemImage: article.isSaved ? "bookmark.fill" : "bookmark")
                    }
                }
            }
            .sheet(isPresented: $showReader) {
                if let url = article.url {
                    SafariSheet(url: url, reader: true)
                        .ignoresSafeArea()
                }
            }
            .sheet(item: $readerPage) { page in
                NavigationStack {
                    NativeReaderView(html: NativeReaderPage.html(for: article, extracted: page)) { url in
                        readerPage = nil
                        if url != article.url { linkURL = url }
                    }
                    .ignoresSafeArea(edges: .bottom)
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Done") { readerPage = nil }
                        }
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
            NativeReaderView(
                html: NativeReaderPage.html(for: article, bodyHTML: bodyHTML),
                startParagraph: startParagraph,
                onParagraph: { [article] in article.readingParagraph = $0 }
            ) { url in
                linkURL = url
            }
            .ignoresSafeArea(edges: .bottom)
        } else if let url = article.url {
            PublisherWebView(
                url: url,
                archiveFile: ArticleArchive.existingFile(for: article),
                onLeaveLivePage: archiveOnLeave,
                startFraction: startFraction,
                onScrollFraction: { [article] in article.readingFraction = $0 },
                handle: webHandle
            )
            .ignoresSafeArea(edges: .bottom)
        } else {
            ContentUnavailableView("This story has no link", systemImage: "link")
        }
    }

    /// PROTOTYPE: Reader on the logged-in page already open here. If the
    /// page cannot be parsed into a real article, Safari's Reader sheet as before.
    private func openReader() {
        guard let webView = webHandle.webView else {
            showReader = true
            return
        }
        extracting = true
        Task { @MainActor in
            let page = await ReaderExtractor.extract(from: webView)
            extracting = false
            if let page {
                readerPage = page
            } else {
                showReader = true
            }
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
