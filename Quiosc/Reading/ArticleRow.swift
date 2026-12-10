import SwiftUI
import UIKit

struct ArticleRow: View {
    let article: Article
    /// Progress and reading speed, for the read time.
    @ObservedObject private var log = ReadingLog.shared

    /// "6 min", or "2/6 min" with a bar once the story is under way.
    private var readTime: (label: String, progress: Double?)? {
        let entry = log.entry(for: article.canonicalURL)
        let words = article.wordCount ?? entry?.totalWords
        let total = ReadTime.totalMinutes(publisherMinutes: article.publisherMinutes, words: words, wordsPerMinute: log.wordsPerMinute)
        let finished = entry?.isFinished ?? false
        guard let label = ReadTime.label(total: total, progress: entry?.progress, finished: finished) else { return nil }
        return (label, ReadTime.isUnderway(progress: entry?.progress, finished: finished) ? entry?.progress : nil)
    }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Circle()
                .fill(article.isRead ? Color.clear : Color.accentColor)
                .frame(width: 8, height: 8)
                .padding(.top, 6)

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    SourceBadge(publication: article.publication)
                    if let section = article.section, !section.isEmpty {
                        Text(section)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    if article.archivePath != nil {
                        Image(systemName: "arrow.down.circle")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .accessibilityLabel("On this phone")
                    }
                    if article.isSaved {
                        Image(systemName: "bookmark.fill")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                Text(article.title)
                    .font(.headline)
                    .foregroundStyle(article.isRead ? .secondary : .primary)
                    .lineLimit(3)
                if !article.standfirst.isEmpty {
                    Text(article.standfirst)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                HStack(spacing: 6) {
                    Text(article.publishedAt, format: .relative(presentation: .named))
                    if let readTime {
                        Text("·")
                        if let progress = readTime.progress {
                            ProgressView(value: progress)
                                .frame(width: 36)
                                .tint(.secondary)
                                .accessibilityHidden(true)
                        }
                        Text(readTime.label)
                            .monospacedDigit()
                    }
                }
                .font(.caption2)
                .foregroundStyle(.tertiary)
            }

            if let thumb = article.thumbnailURL.flatMap(URL.init(string:)) {
                AsyncImage(url: thumb) { image in
                    image.resizable().scaledToFill()
                } placeholder: {
                    Color.secondary.opacity(0.1)
                }
                .frame(width: 64, height: 64)
                .clipShape(RoundedRectangle(cornerRadius: 6))
            }
        }
        .padding(.vertical, 4)
    }
}

extension View {
    /// Swipe right on a row to save or unsave it without opening the story.
    /// Same `isSaved` flag as the reader's bookmark button.
    func saveSwipeAction(for article: Article) -> some View {
        swipeActions(edge: .leading, allowsFullSwipe: true) {
            Button {
                withAnimation { article.isSaved.toggle() }
                if article.isSaved { ArchivePrefetcher.saveSoon() }
            } label: {
                Label(
                    article.isSaved ? "Unsave" : "Save",
                    systemImage: article.isSaved ? "bookmark.slash" : "bookmark"
                )
            }
            .tint(article.isSaved ? .gray : .orange)
        }
    }
}

struct SourceBadge: View {
    let publication: PublicationID?

    var body: some View {
        Text(publication?.shortName ?? "?")
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(tint.opacity(0.15), in: Capsule())
            .foregroundStyle(tint)
    }

    /// House colours in light mode; lighter versions in dark mode, where the
    /// near-black NYT / New Yorker and the Guardian navy would vanish.
    private var tint: Color {
        switch publication {
        case .economist: .adaptive(light: (0.89, 0.07, 0.04), dark: (1.00, 0.42, 0.36))
        case .newYorker: .adaptive(light: (0.20, 0.20, 0.20), dark: (0.88, 0.88, 0.88))
        case .nyt: .adaptive(light: (0.10, 0.10, 0.10), dark: (0.94, 0.94, 0.94))
        case .guardian: .adaptive(light: (0.02, 0.16, 0.39), dark: (0.48, 0.68, 1.00))
        case .ara: .adaptive(light: (0.80, 0.10, 0.20), dark: (1.00, 0.45, 0.50))
        case .constructionPhysics: .adaptive(light: (0.00, 0.45, 0.45), dark: (0.35, 0.85, 0.85))
        case nil: .secondary
        }
    }
}

private extension Color {
    typealias RGB = (Double, Double, Double)

    static func adaptive(light: RGB, dark: RGB) -> Color {
        Color(uiColor: UIColor { traits in
            let c = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(red: c.0, green: c.1, blue: c.2, alpha: 1)
        })
    }
}
