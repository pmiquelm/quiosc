import Foundation
import CryptoKit
import ManagedSettings

/// One application token with a stable name. `Set<ApplicationToken>` has no
/// stable order, so per-app event names come from a digest of the encoded
/// token, and the list is sorted by that digest.
struct OrderedAppToken: Codable, Equatable {
    /// JSONEncoder output of the ApplicationToken.
    var tokenJSON: Data
    /// First 32 hex characters of SHA-256(tokenJSON).
    var digest: String

    static func digest(of data: Data) -> String {
        let hex = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        return String(hex.prefix(32))
    }

    static func makeList(from tokens: Set<ApplicationToken>) throws -> [OrderedAppToken] {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try tokens
            .map { token in
                let data = try encoder.encode(token)
                return OrderedAppToken(tokenJSON: data, digest: digest(of: data))
            }
            .sorted { $0.digest < $1.digest }
    }

    func token() -> ApplicationToken? {
        try? JSONDecoder().decode(ApplicationToken.self, from: tokenJSON)
    }
}
