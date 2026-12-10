import Foundation

struct MediaRef: Equatable {
    var url: String
    var width: Int
    var medium: String?
    var type: String?
}

/// One `<item>` as it appears in the XML, before any copyright filtering.
/// `content:encoded` is not captured at all.
struct RawFeedItem: Equatable {
    var title = ""
    var link = ""
    var guid = ""
    var guidIsPermaLink = true
    var pubDate = ""
    var dcDate = ""
    var descriptionHTML = ""
    var creator = ""
    var subtitle = ""
    var categories: [String] = []
    var media: [MediaRef] = []
    var thumbnail: String?
}

/// `XMLParser` RSS 2.0 reader. Namespaces are not processed, so element
/// names arrive as written: "media:content", "dc:creator".
final class RSSParser: NSObject, XMLParserDelegate {
    private var items: [RawFeedItem] = []
    private var current: RawFeedItem?
    private var text = ""

    static func parse(_ data: Data) throws -> [RawFeedItem] {
        let delegate = RSSParser()
        let parser = XMLParser(data: data)
        parser.shouldProcessNamespaces = false
        parser.shouldResolveExternalEntities = false
        parser.delegate = delegate
        guard parser.parse() else { throw SourceError.badPayload }
        return delegate.items
    }

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes: [String: String] = [:]
    ) {
        text = ""
        switch elementName {
        case "item":
            current = RawFeedItem()
        case "media:content":
            if let url = attributes["url"] {
                current?.media.append(MediaRef(
                    url: url,
                    width: Int(attributes["width"] ?? "") ?? 0,
                    medium: attributes["medium"],
                    type: attributes["type"]
                ))
            }
        case "media:thumbnail":
            if let url = attributes["url"], current?.thumbnail == nil {
                current?.thumbnail = url
            }
        case "enclosure":
            // Substack's only image. A fallback, after any media:content.
            if let url = attributes["url"], attributes["type"]?.hasPrefix("image") == true,
               current?.thumbnail == nil {
                current?.thumbnail = url
            }
        case "guid":
            current?.guidIsPermaLink = (attributes["isPermaLink"] ?? "true").lowercased() != "false"
        default:
            break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        text += string
    }

    func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) {
        text += String(data: CDATABlock, encoding: .utf8) ?? ""
    }

    func parser(
        _ parser: XMLParser,
        didEndElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?
    ) {
        defer { text = "" }
        guard current != nil else { return }
        let value = text
        switch elementName {
        case "item":
            if let item = current { items.append(item) }
            current = nil
        case "title": current?.title = value
        case "link": current?.link = value.trimmingCharacters(in: .whitespacesAndNewlines)
        case "guid": current?.guid = value.trimmingCharacters(in: .whitespacesAndNewlines)
        case "pubDate": current?.pubDate = value
        case "dc:date": current?.dcDate = value
        case "description": current?.descriptionHTML = value
        case "dc:creator":
            if current?.creator.isEmpty == true { current?.creator = value }
        case "subtitle": current?.subtitle = value
        case "category":
            let c = value.trimmingCharacters(in: .whitespacesAndNewlines)
            if !c.isEmpty { current?.categories.append(c) }
        default:
            break
        }
    }
}
