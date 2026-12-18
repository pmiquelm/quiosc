import SwiftUI
import UIKit
import WebKit

/// A web story with the app-wide Reader switch (`ReaderSettings`).
///
/// Off: the publisher's own page, as before. On: the same screen shows a
/// typeset copy of the page that is open (`ReaderExtractor`), made again each
/// time a page finishes loading. The page stays loaded underneath, so the
/// toolbar button switches between the two views without reloading; nothing
/// is presented on top. When a page has no article to read (a paywall
/// teaser, a login form, an index page), the page itself shows, with a short
/// note, so the owner can log in; the next page that loads is tried again.
struct ReadableWebView: View {
    let url: URL
    /// The story this screen was opened for, if any. Fills in a title or a
    /// paper name the page did not give.
    var article: Article? = nil
    var archiveFile: URL? = nil
    var onLeaveLivePage: ((WKWebView) -> Void)? = nil
    var startFraction: Double? = nil
    var onScrollFraction: ((Double) -> Void)? = nil
    /// Resume mid-story in the Reader view: the paragraph at the top of the screen.
    var startParagraph: Int? = nil
    var onParagraph: ((Int) -> Void)? = nil
    /// Usage: told which view shows the story, so it can measure words read.
    var tracker: ReadingTracker? = nil

    @AppStorage(ReaderSettings.enabledKey) private var readerOn = false
    @AppStorage(ReaderSettings.savedCopiesKey) private var savedCopiesInReader = true
    /// The Reader button pressed on a saved copy: this screen only.
    @State private var readerHere: Bool?
    @State private var handle = WebViewHandle()
    @State private var readerHandle = WebViewHandle()
    @State private var phase: Phase = .pageLoading
    @State private var page: ReaderExtractor.Page?
    @State private var extraction: Task<Void, Never>?
    /// The page is taking long: show it rather than a spinner.
    @State private var waitedTooLong = false
    @State private var showNoReader = false
    @State private var linkURL: URL?
    /// The Reader copy's page, made once per extracted page rather than on
    /// every redraw (it holds the whole story, and the reader compares it).
    @State private var readerHTML = ReaderHTMLCache()

    private enum Phase {
        case pageLoading, pageLoaded, extracting, extracted
    }

    /// Reader for this screen: the app-wide switch, or a saved copy of the
    /// story with "Saved copies in Reader" on (owner request 2026-12-01: the
    /// saved page itself looks dated), unless the button said otherwise here
    /// or the story is a page the owner shared.
    private var readerShown: Bool {
        readerHere ?? (readerOn || (savedCopiesInReader && isSavedCopyOnScreen && !isSharedPage))
    }

    private var isSavedCopyOnScreen: Bool { handle.showingSavedCopy && isStoryOnScreen }

    /// A page the owner shared shows as the whole page, pictures and all
    /// (owner request 2026-12-18); the Reader button still switches it.
    private var isSharedPage: Bool { article?.publication == .adHoc }

    private var showsReader: Bool { readerShown && page != nil }
    private var showsCover: Bool { readerShown && page == nil && phase != .extracted && !waitedTooLong }

    var body: some View {
        ZStack {
            PublisherWebView(
                url: url,
                archiveFile: archiveFile,
                onLeaveLivePage: onLeaveLivePage,
                startFraction: startFraction,
                onScrollFraction: onScrollFraction,
                handle: handle,
                keepsBarVisible: showsReader || showsCover,
                isCovered: showsReader,
                onPageStarted: pageStarted,
                onPageFinished: pageFinished,
                onPageFailed: pageFailed
            )
            .ignoresSafeArea(edges: .bottom)
            .accessibilityHidden(showsReader || showsCover)

            if readerShown, let page {
                NativeReaderView(
                    html: readerHTML.html(for: page, article: article),
                    startParagraph: startParagraph,
                    onParagraph: onParagraph,
                    handle: readerHandle
                ) { link in
                    linkURL = link
                }
                .id(page.id)
                .ignoresSafeArea(edges: .bottom)
                .readerBackdrop()
            } else if showsCover {
                cover
            }
        }
        .overlay(alignment: .bottom) {
            if showNoReader {
                Text("No Reader view for this page")
                    .font(.footnote)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(.regularMaterial, in: Capsule())
                    .padding(.bottom, 24)
                    .transition(.opacity)
                    .allowsHitTesting(false)
            }
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                // The page that is open, which may be a link followed from the story.
                OpenOutsideButton(url: handle.webView?.url ?? url)
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    if isSavedCopyOnScreen, savedCopiesInReader || readerHere != nil {
                        // A saved copy: this screen only, the app-wide switch stays.
                        readerHere = !readerShown
                    } else {
                        readerOn.toggle()
                    }
                } label: {
                    Label("Reader", systemImage: readerShown ? "doc.plaintext.fill" : "doc.plaintext")
                }
                .accessibilityValue(readerShown ? Text("On") : Text("Off"))
            }
        }
        .onChange(of: readerShown) { _, on in
            if on {
                // Turned on after the page loaded (or after a page with nothing to read): try now.
                if page == nil, phase == .pageLoaded || phase == .extracted { extract() }
                // Made with Reader off, for the word count: the page is still playing.
                if page != nil { handle.webView?.pauseAllMediaPlayback(completionHandler: nil) }
            } else {
                withAnimation { showNoReader = false }
            }
        }
        .onAppear(perform: updateTracker)
        .onChange(of: page?.id) { _, _ in updateTracker() }
        .onChange(of: readerShown) { _, _ in updateTracker() }
        .navigationDestination(item: $linkURL) { link in
            ReadableWebView(url: link)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar(.hidden, for: .tabBar)
        }
    }

    private var cover: some View {
        ZStack {
            Color(uiColor: NativeReaderPage.background)
            ProgressView("Loading")
        }
        .ignoresSafeArea(edges: .bottom)
        .readerBackdrop()
        .task {
            // A slow page (or one that never finishes) is shown as it is.
            try? await Task.sleep(for: .seconds(8))
            if !Task.isCancelled { waitedTooLong = true }
        }
    }

    private func pageStarted() {
        extraction?.cancel()
        extraction = nil
        page = nil
        waitedTooLong = false
        phase = .pageLoading
    }

    private func pageFinished() {
        phase = .pageLoaded
        if readerShown || (tracker != nil && isStoryOnScreen) { extract() }
        if let article, isStoryOnScreen, let webView = handle.webView {
            Task { @MainActor in
                if let facts = await ReadTime.pageFacts(in: webView) { article.apply(facts) }
            }
        }
    }

    /// The Usage tab measures words read on the Reader copy of the story, so
    /// the copy is made even with Reader off (it is not shown then).
    private var isStoryOnScreen: Bool {
        guard let story = article?.url, let shown = handle.webView?.url else { return false }
        return isStory(shown, story)
    }

    private func isStory(_ shown: URL, _ story: URL) -> Bool {
        let shown = canonicalArticleURL(shown)
        return PrefetchSettings.siteKey(shown) == PrefetchSettings.siteKey(story) && shown.path == story.path
    }

    /// Which view the owner is reading, for the tracker. A page followed from
    /// the story, in the same view, is not the story and counts no words.
    private func updateTracker() {
        guard let tracker else { return }
        guard let story = article?.url, let page, let shown = page.url, isStory(shown, story) else {
            // Still watch the view that is on screen, for the idle check.
            tracker.show(.page(readerShown && page != nil ? readerHandle : handle))
            return
        }
        tracker.show(readerShown ? .document(readerHandle) : .live(handle, page))
    }

    /// The Safari-sheet button on the page itself takes over from here.
    private func pageFailed() {
        extraction?.cancel()
        extraction = nil
        page = nil
        phase = .extracted
    }

    private func extract() {
        guard let webView = handle.webView else {
            phase = .extracted
            return
        }
        extraction?.cancel()
        phase = .extracting
        extraction = Task { @MainActor in
            var result = await ReaderExtractor.extract(from: webView)
            if result == nil {
                // Some pages fill in the story just after they report loaded.
                try? await Task.sleep(for: .milliseconds(1500))
                guard !Task.isCancelled else { return }
                result = await ReaderExtractor.extract(from: webView)
            }
            guard !Task.isCancelled else { return }
            page = result
            phase = .extracted
            if result != nil {
                // The page keeps running underneath; keep it quiet.
                if readerShown { webView.pauseAllMediaPlayback(completionHandler: nil) }
            } else if readerShown {
                Diagnostics.shared.log(.reader, "no Reader view for \(Diagnostics.short(webView.url)) (title \"\((webView.title ?? "").prefix(60))\")")
                flashNoReader()
            }
        }
    }

    private func flashNoReader() {
        withAnimation { showNoReader = true }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(3))
            withAnimation { showNoReader = false }
        }
    }
}

final class ReaderHTMLCache {
    private var pageID: UUID?
    private var html = ""

    func html(for page: ReaderExtractor.Page, article: Article?) -> String {
        if pageID != page.id {
            pageID = page.id
            html = NativeReaderPage.html(for: page, article: article)
        }
        return html
    }
}

/// Owner request 2026-11-28: leave Quiosc for the publisher's own app, or
/// its website in Safari when that app is not installed. Only on this tap.
struct OpenOutsideButton: View {
    /// Read when tapped, so a web view that moved on gives its current page.
    let url: () -> URL?

    init(url: @autoclosure @escaping () -> URL?) {
        self.url = url
    }

    var body: some View {
        Button {
            if let target = url() { OpenOutside.open(target) }
        } label: {
            Label("Open in the paper’s app", systemImage: "arrow.up.forward.app")
        }
    }
}

@MainActor
enum OpenOutside {
    /// The publisher's app through its universal link first; if no app
    /// claims the link, the same page in Safari.
    static func open(_ url: URL) {
        UIApplication.shared.open(url, options: [.universalLinksOnly: true]) { opened in
            if !opened { UIApplication.shared.open(url) }
        }
    }
}
