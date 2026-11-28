import SwiftUI

struct ArticleRow: View {
    let article: Article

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
                Text(article.publishedAt, format: .relative(presentation: .named))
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
    /// Swipe left on a row to save or unsave it without opening the story.
    /// Same `isSaved` flag as the reader's bookmark button.
    func saveSwipeAction(for article: Article) -> some View {
        swipeActions(edge: .trailing, allowsFullSwipe: true) {
            Button {
                withAnimation { article.isSaved.toggle() }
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

    private var tint: Color {
        switch publication {
        case .economist: Color(red: 0.89, green: 0.07, blue: 0.04)
        case .newYorker: Color(white: 0.2)
        case .nyt: Color(white: 0.1)
        case .guardian: Color(red: 0.02, green: 0.16, blue: 0.39)
        case .ara: Color(red: 0.80, green: 0.10, blue: 0.20)
        case nil: .secondary
        }
    }
}
