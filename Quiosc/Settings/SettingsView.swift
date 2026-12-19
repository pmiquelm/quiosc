import SwiftData
import SwiftUI

/// The fourth tab. What each paper sends, how Today is filtered, offline
/// reading, and (one level down) the Screen Time limits.
struct SettingsView: View {
    @Query(sort: \FeedSource.sortOrder) private var feeds: [FeedSource]
    @AppStorage(FilterSettings.todayExcludedKey) private var excludedRaw = ""
    @AppStorage(FilterSettings.mutedWordsKey) private var mutedRaw = ""
    @AppStorage(FilterSettings.todayMaxDaysKey) private var maxDays = FilterSettings.defaultMaxDays
    @AppStorage(FilterSettings.hideNewYorkerExtrasKey) private var hideNewYorkerExtras = true
    @AppStorage(FilterSettings.unreadOnlyKey) private var unreadOnly = false
    @AppStorage(ReaderSettings.enabledKey) private var readerOn = false
    @AppStorage(ReaderSettings.savedCopiesKey) private var savedCopiesInReader = true

    var body: some View {
        Form {
            Section {
                ForEach(PublicationID.papersOrder, id: \.self) { publication in
                    NavigationLink {
                        PaperSettingsView(publication: publication)
                    } label: {
                        LabeledContent(publication.displayName, value: summary(for: publication))
                    }
                }
            } header: {
                Text("Papers")
            } footer: {
                Text("Pick the sections each paper sends, and whether it appears in Today.")
            }

            Section {
                Picker("Show stories from", selection: $maxDays) {
                    ForEach(FilterSettings.dayChoices, id: \.self) { days in
                        Text(dayLabel(days)).tag(days)
                    }
                }
                Toggle("Unread only", isOn: $unreadOnly)
                Toggle("Hide New Yorker podcasts, cartoons and humor", isOn: $hideNewYorkerExtras)
                NavigationLink {
                    MutedWordsView()
                } label: {
                    LabeledContent("Muted words", value: mutedSummary)
                }
            } header: {
                Text("Today")
            } footer: {
                Text("Muted words hide matching headlines everywhere, including each paper’s page. Saved stories always stay in Today.")
            }

            Section {
                Toggle("Reader", isOn: $readerOn)
                Toggle("Saved copies in Reader", isOn: $savedCopiesInReader)
            } header: {
                Text("Reading")
            } footer: {
                Text("With Reader on, stories that open as a web page show just the article, typeset like Guardian and Ara stories, after the page loads with your login. A page with no article to show (a login form, a paywall) appears as it is. The Reader button at the top of a story turns the same switch on and off. “Saved copies in Reader” shows stories saved on the phone as Reader even with Reader off; there, the button switches that one story.")
            }

            ReadingOfflineSection()

            Section("Screen Time") {
                NavigationLink {
                    LimitsView()
                } label: {
                    Label("Limits and shield", systemImage: "hourglass")
                }
            }

            Section {
                NavigationLink {
                    DiagnosticsView()
                } label: {
                    Label("Diagnostics", systemImage: "stethoscope")
                }
            } footer: {
                Text("What the app has been doing, to copy and send when something isn’t working.")
            }
        }
        .navigationTitle("Settings")
    }

    private func summary(for publication: PublicationID) -> String {
        let mine = feeds.filter { $0.publication == publication }
        let on = mine.filter(\.enabled).count
        let inToday = !FilterSettings.decodePapers(excludedRaw).contains(publication)
        if on == 0 { return "Off" }
        return "\(on) of \(mine.count)" + (inToday ? "" : " · not in Today")
    }

    private var mutedSummary: String {
        let count = FilterSettings.decodeWords(mutedRaw).count
        return count == 0 ? "None" : "\(count)"
    }

    private func dayLabel(_ days: Int) -> String {
        switch days {
        case 1: "Last 24 hours"
        case 7: "Last week"
        case 14: "Last 2 weeks (all)"
        default: "Last \(days) days"
        }
    }
}

/// One paper: in Today or not, and every section feed with its live status.
struct PaperSettingsView: View {
    let publication: PublicationID
    @EnvironmentObject private var coordinator: RefreshCoordinator
    @Query private var feeds: [FeedSource]
    @AppStorage(FilterSettings.todayExcludedKey) private var excludedRaw = ""
    @AppStorage(FilterSettings.hideNewYorkerExtrasKey) private var hideNewYorkerExtras = true
    @State private var changed = false

    init(publication: PublicationID) {
        self.publication = publication
        let raw = publication.rawValue
        _feeds = Query(filter: #Predicate<FeedSource> { $0.publicationRaw == raw }, sort: \FeedSource.sortOrder)
    }

    var body: some View {
        Form {
            Section {
                Toggle("Show in Today", isOn: inTodayBinding)
                if publication == .newYorker {
                    Toggle("Hide podcasts, cartoons and humor", isOn: $hideNewYorkerExtras)
                }
            } footer: {
                Text("Off: this paper still has its own page under Papers, but stays out of Today.")
            }

            Section {
                ForEach(feeds) { feed in
                    Toggle(isOn: Binding(
                        get: { feed.enabled },
                        set: { feed.enabled = $0; changed = true }
                    )) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(feed.sectionName)
                            if let status = status(of: feed) {
                                Text(status.text)
                                    .font(.caption)
                                    .foregroundStyle(status.failing ? .red : .secondary)
                            }
                        }
                    }
                }
                Button("Turn all sections on") { setAll(true) }
                Button("Turn all sections off", role: .destructive) { setAll(false) }
            } header: {
                Text("Sections")
            } footer: {
                Text(sectionsFooter)
            }
        }
        .navigationTitle(publication.shortName)
        .onDisappear {
            // New sections fill in now, not at the next foreground refresh.
            if changed { Task { await coordinator.refreshAll() } }
        }
    }

    private var inTodayBinding: Binding<Bool> {
        Binding(
            get: { !FilterSettings.decodePapers(excludedRaw).contains(publication) },
            set: { on in
                var set = FilterSettings.decodePapers(excludedRaw)
                if on { set.remove(publication) } else { set.insert(publication) }
                excludedRaw = FilterSettings.encode(set)
            }
        )
    }

    private func setAll(_ on: Bool) {
        for feed in feeds where feed.enabled != on { feed.enabled = on }
        changed = true
    }

    private func status(of feed: FeedSource) -> (text: String, failing: Bool)? {
        let verified = FeedCatalog.definition(for: feed.url)?.verified ?? true
        if feed.enabled, let error = feed.lastError {
            return ("Not working: \(error)", true)
        }
        if let last = feed.lastSuccessAt {
            return ("Working · updated \(last.formatted(.relative(presentation: .named)))", false)
        }
        if !verified { return ("New, not checked yet", false) }
        return feed.enabled ? ("Waiting for the next refresh", false) : nil
    }

    private var sectionsFooter: String {
        switch publication {
        case .newYorker:
            "“Everything” already includes every section. To read only some, turn it off and pick sections."
        case .nyt:
            "“Home Page” is the Times’ front page, from every section."
        case .guardian:
            "“International” is the Guardian’s front page. With a Guardian API key, each section on uses one API call per refresh (500 a day)."
        case .ara:
            "“Últimes” is every new story, from every section."
        case .economist:
            "Each section is a part of the weekly paper."
        case .constructionPhysics:
            "Every post: the essays and the weekly Reading List."
        case .claudeDev:
            "Every post: articles, videos and build logs from Anthropic’s developers."
        case .adHoc:
            "Pages shared to Quiosc from other apps."
        }
    }
}

struct MutedWordsView: View {
    @AppStorage(FilterSettings.mutedWordsKey) private var mutedRaw = ""
    @State private var draft = ""

    private var words: [String] { FilterSettings.decodeWords(mutedRaw) }

    var body: some View {
        List {
            Section {
                HStack {
                    TextField("Word or phrase", text: $draft)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .onSubmit(add)
                    Button("Add", action: add)
                        .disabled(draft.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            } footer: {
                Text("Hides stories whose headline or summary contains it as a whole word, ignoring case and accents. “Trump” hides “Trump’s”; “war” does not hide “award”.")
            }
            if !words.isEmpty {
                Section("Muted") {
                    ForEach(words, id: \.self) { Text($0) }
                        .onDelete { offsets in
                            var list = words
                            list.remove(atOffsets: offsets)
                            mutedRaw = FilterSettings.encodeWords(list)
                        }
                }
            }
        }
        .navigationTitle("Muted words")
    }

    private func add() {
        let word = draft.trimmingCharacters(in: .whitespaces)
        guard !word.isEmpty else { return }
        var list = words
        if !list.contains(where: { $0.caseInsensitiveCompare(word) == .orderedSame }) { list.append(word) }
        mutedRaw = FilterSettings.encodeWords(list)
        draft = ""
    }
}
