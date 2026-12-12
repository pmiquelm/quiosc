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
    /// The typeset page, built once rather than on every redraw.
    @State private var page = NativePageCache()
    /// Where the owner is in the story, kept here while it is open.
    @State private var place = ReadingPlaceBuffer()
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
                if page.html(for: article) != nil, let url = article.url {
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
                place.attach(article)
                if !article.isRead { article.isRead = true }
                // Web stories tell the tracker what is on screen from ReadableWebView.
                if page.html(for: article) != nil { tracker.show(.document(nativeHandle)) }
                tracker.resume()
                // iOS may have purged Caches; forget a path whose file is gone.
                if article.archivePath != nil, ArticleArchive.existingFile(for: article) == nil {
                    article.archivePath = nil
                }
            }
            // Also when a link followed from the story covers it.
            .onDisappear {
                tracker.pause()
                place.flush()
            }
            .onChange(of: scenePhase) { _, phase in
                if phase != .active {
                    ReadingLog.shared.saveNow()
                    place.save()
                }
            }
    }

    @ViewBuilder
    private var content: some View {
        if let html = page.html(for: article) {
            NativeReaderView(
                html: html,
                startParagraph: startParagraph,
                onParagraph: { [place] in place.paragraph = $0 },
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
                onScrollFraction: { [place] in place.fraction = $0 },
                startParagraph: startParagraph,
                onParagraph: { [place] in place.paragraph = $0 },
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
                try? await ArticleArchive.writeInBackground(data, for: article)
            }
        }
    }
}

/// The native reader's page for one story, made the first time it is asked for.
final class NativePageCache {
    private var made = false
    private var html: String?

    func html(for article: Article) -> String? {
        if !made {
            made = true
            html = article.nativeBodyHTML.map { NativeReaderPage.html(for: article, bodyHTML: $0) }
        }
        return html
    }
}

/// Holds the reading place while the story is on screen and writes it to the
/// row when the story is left or the app goes to the background. Writing it
/// on every pause in scrolling changed the row each time, and every list
/// behind the story redrew for it.
final class ReadingPlaceBuffer {
    private weak var article: Article?
    /// After the story is left, a late report (the web view going away
    /// reports its last place) is written straight to the row.
    private var direct = false
    private var pendingParagraph: Int?
    private var pendingFraction: Double?

    var paragraph: Int? {
        get { pendingParagraph ?? article?.readingParagraph }
        set {
            pendingParagraph = newValue
            if direct { save() }
        }
    }

    var fraction: Double? {
        get { pendingFraction ?? article?.readingFraction }
        set {
            pendingFraction = newValue
            if direct { save() }
        }
    }

    func attach(_ article: Article) {
        self.article = article
        direct = false
    }

    /// Writes what is waiting, keeping the buffer for more.
    func save() {
        guard let article else { return }
        if let p = pendingParagraph, article.readingParagraph != p { article.readingParagraph = p }
        if let f = pendingFraction, article.readingFraction != f { article.readingFraction = f }
        pendingParagraph = nil
        pendingFraction = nil
    }

    /// The story left the screen.
    func flush() {
        save()
        direct = true
    }
}
