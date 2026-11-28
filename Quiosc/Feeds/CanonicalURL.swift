import Foundation

/// Dedupe key: the normalized canonical URL, never the guid.
///
/// Only known tracking parameters are dropped. Some publisher URLs are
/// path-stable; a later feed might not be, so the query is not wiped.
func canonicalArticleURL(_ raw: URL) -> URL {
    guard var parts = URLComponents(url: raw, resolvingAgainstBaseURL: false) else { return raw }
    parts.scheme = parts.scheme?.lowercased()
    parts.host = parts.host?.lowercased()
    parts.fragment = nil
    let drop: Set<String> = ["fbclid", "gclid", "mc_cid", "mc_eid", "ref", "smid"]
    parts.queryItems = parts.queryItems?.filter { item in
        let name = item.name.lowercased()
        return !name.hasPrefix("utm_") && !drop.contains(name)
    }
    if parts.queryItems?.isEmpty == true { parts.queryItems = nil }
    if parts.path.count > 1, parts.path.hasSuffix("/") {
        parts.path.removeLast()
    }
    return parts.url ?? raw
}
