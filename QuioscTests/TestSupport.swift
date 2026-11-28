import Foundation
import XCTest
@testable import Quiosc

final class Fixture {
    static func data(_ name: String, _ ext: String) throws -> Data {
        let url = try XCTUnwrap(
            Bundle(for: Fixture.self).url(forResource: name, withExtension: ext),
            "Missing fixture \(name).\(ext)"
        )
        return try Data(contentsOf: url)
    }

    static func rss(_ name: String, publication: PublicationID, chip: String? = nil) throws -> [ArticleDraft] {
        let items = try RSSParser.parse(data(name, "xml"))
        return RSSMapper.drafts(
            from: items,
            publication: publication,
            feedURL: URL(string: "https://example.com/feed")!,
            chip: chip,
            fetchedAt: Date(timeIntervalSince1970: 1_793_000_000)
        )
    }
}

/// A source with canned output, for refresh isolation tests.
struct StubSource: ArticleSource {
    let id: String
    let publication: PublicationID
    var mergePolicy: MergePolicy = .feed
    var drafts: [ArticleDraft] = []
    var error: SourceError?

    func fetch(since: Date?) async throws -> [ArticleDraft] {
        if let error { throw error }
        return drafts
    }
}

func makeDraft(
    _ url: String,
    publication: PublicationID = .guardian,
    title: String = "Title",
    standfirst: String = "Standfirst",
    publishedAt: Date = Date(),
    guardianBody: String? = nil,
    araBody: String? = nil
) -> ArticleDraft {
    ArticleDraft(
        canonicalURL: URL(string: url)!,
        publication: publication,
        title: title,
        standfirst: standfirst,
        publishedAt: publishedAt,
        section: nil,
        byline: nil,
        thumbnailURL: nil,
        guardianBodyHTML: guardianBody,
        araBodyHTML: araBody,
        feedURL: nil
    )
}
