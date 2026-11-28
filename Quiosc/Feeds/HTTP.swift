import Foundation

enum QuioscHTTP {
    /// A personal reader, not a browser. Do not spoof Safari or Googlebot.
    static let userAgent = "Quiosc/1.0 (personal RSS reader; +quiosc)"

    static func makeSession() -> URLSession {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 10
        config.requestCachePolicy = .reloadRevalidatingCacheData
        // A dead radio must not hang the pull-to-refresh spinner.
        config.waitsForConnectivity = false
        config.httpAdditionalHeaders = ["User-Agent": userAgent]
        return URLSession(configuration: config)
    }

    /// Thumbnails go through `URLCache`, never SwiftData. The cap is the point.
    static func configureImageCache() {
        URLCache.shared = URLCache(memoryCapacity: 50 * 1024 * 1024, diskCapacity: 100 * 1024 * 1024, directory: nil)
    }

    /// GET that maps every failure to a `SourceError` without the URL, so a
    /// key in the query string never reaches an error string.
    static func get(_ url: URL, session: URLSession) async throws -> (Data, Int) {
        do {
            let (data, response) = try await session.data(from: url)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard (200..<300).contains(status) else { throw SourceError.http(status) }
            return (data, status)
        } catch let error as SourceError {
            throw error
        } catch let error as URLError {
            throw SourceError.network(error.code.rawValue)
        } catch {
            throw SourceError.network(-1)
        }
    }
}

/// Missing, empty, or still containing `$` (an unresolved `$(...)`) means no
/// key, and that adapter stays off. Never log the value.
enum APIKeys {
    static func value(_ name: String, in info: [String: Any]? = Bundle.main.infoDictionary) -> String? {
        guard let raw = info?[name] as? String else { return nil }
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.isEmpty || value.contains("$") { return nil }
        return value
    }

    static var guardian: String? { value("GUARDIAN_API_KEY") }
    static var nyt: String? { value("NYT_API_KEY") }
}
