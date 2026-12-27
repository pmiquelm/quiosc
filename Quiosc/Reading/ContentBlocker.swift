import Foundation
import WebKit
import os

/// Owner decision 2026-11-28: no ads in the in-app web view or in prefetched
/// archives. This is WebKit's own content-blocker format (the same engine as
/// Safari content blockers): requests to ad networks are not made, and a few
/// common ad-slot containers are hidden with CSS. No JavaScript, nothing read
/// out of the page.
///
/// Deliberately not on the list: the publishers' own domains, paywall and
/// login vendors (Piano/Tinypass, Zephr, Poool...), and consent managers.
/// Blocking those would be a paywall bypass or break the login, which
/// DESIGN.md rules out.
@MainActor
enum ContentBlocker {
    /// Bump the suffix whenever the rules change, so WebKit recompiles.
    static let identifier = "com.miquelmir.quiosc.ads.v1"

    /// Third-party ad serving, ad exchanges, ad verification, and the
    /// "sponsored stories" widgets under articles.
    nonisolated static let adHosts: [String] = [
        "doubleclick.net",
        "googlesyndication.com",
        "googleadservices.com",
        "adservice.google.com",
        "googletagservices.com",
        "amazon-adsystem.com",
        "adnxs.com",
        "adsrvr.org",
        "criteo.com",
        "criteo.net",
        "rubiconproject.com",
        "pubmatic.com",
        "openx.net",
        "casalemedia.com",
        "indexww.com",
        "3lift.com",
        "sharethrough.com",
        "yieldmo.com",
        "teads.tv",
        "smartadserver.com",
        "adform.net",
        "bidswitch.net",
        "lijit.com",
        "sovrn.com",
        "gumgum.com",
        "media.net",
        "moatads.com",
        "adsafeprotected.com",
        "doubleverify.com",
        "taboola.com",
        "outbrain.com",
        "seedtag.com",
        "richaudience.com",
    ]

    /// Empty ad boxes left behind once their requests are blocked.
    /// Kept narrow on purpose: a broad `[class*="ad"]` would hide headings.
    nonisolated static let adSelectors: [String] = [
        "[id^=\"div-gpt-ad\"]",
        "[id^=\"google_ads_iframe\"]",
        "[data-google-query-id]",
        "ins.adsbygoogle",
        "[data-ad-slot]",
        "[id^=\"taboola-\"]",
        ".trc_related_container",
        ".OUTBRAIN",
        "[data-testid=\"StandardAd\"]",
        ".ad-slot",
        ".ad-slot-container",
        ".top-banner-ad-container",
        ".ad__slot",
        "[class*=\"AdWrapper\"]",
        "[class*=\"adComponent_advert\"]",
    ]

    /// `url-filter` for one host and any of its subdomains.
    nonisolated static func urlFilter(forHost host: String) -> String {
        let escaped = host.replacingOccurrences(of: ".", with: "\\.")
        return "^https?://([a-z0-9-]+\\.)*\(escaped)[/:]"
    }

    nonisolated static var rulesJSON: String {
        var rules: [[String: Any]] = adHosts.map { host in
            [
                "trigger": ["url-filter": urlFilter(forHost: host), "load-type": ["third-party"]],
                "action": ["type": "block"],
            ]
        }
        rules.append([
            "trigger": ["url-filter": ".*"],
            "action": ["type": "css-display-none", "selector": adSelectors.joined(separator: ", ")],
        ])
        let data = (try? JSONSerialization.data(withJSONObject: rules, options: [.sortedKeys])) ?? Data("[]".utf8)
        return String(decoding: data, as: UTF8.self)
    }

    private static var compiled: WKContentRuleList?
    private static var compiling: Task<WKContentRuleList?, Never>?

    /// Compiled once, then looked up from WebKit's store on later launches.
    static func ruleList() async -> WKContentRuleList? {
        if let compiled { return compiled }
        if let compiling { return await compiling.value }
        let task = Task { @MainActor () -> WKContentRuleList? in
            let store: WKContentRuleListStore? = WKContentRuleListStore.default()
            guard let store else { return nil }
            // Compiled on an earlier launch: WebKit keeps it on disk under this
            // identifier (which changes with the rules), so use that copy.
            let stored: WKContentRuleList? = await withCheckedContinuation { continuation in
                store.lookUpContentRuleList(forIdentifier: identifier) { list, _ in
                    continuation.resume(returning: list)
                }
            }
            if let stored { return stored }
            return await withCheckedContinuation { continuation in
                store.compileContentRuleList(forIdentifier: identifier, encodedContentRuleList: rulesJSON) { list, error in
                    if error != nil {
                        Logger.reading.error("content blocker failed to compile")
                        Diagnostics.shared.log(.page, "ad blocker rules failed to compile")
                    }
                    continuation.resume(returning: list)
                }
            }
        }
        compiling = task
        let list = await task.value
        compiled = list
        compiling = nil
        return list
    }

    // MARK: Text only

    nonisolated static let textOnlyIdentifier = "com.miquelmir.quiosc.textonly.v1"

    /// Everything but the page itself, for counting the words of a saved copy:
    /// nothing is fetched from the network for it.
    nonisolated static let textOnlyRulesJSON = """
    [
      {"trigger": {"url-filter": ".*", "resource-type": ["image", "style-sheet", "script", "font", "raw", "svg-document", "media", "popup"]},
       "action": {"type": "block"}},
      {"trigger": {"url-filter": ".*", "resource-type": ["document"], "load-context": ["child-frame"]},
       "action": {"type": "block"}}
    ]
    """

    static func textOnlyRuleList() async -> WKContentRuleList? {
        let store: WKContentRuleListStore? = WKContentRuleListStore.default()
        guard let store else { return nil }
        return await withCheckedContinuation { continuation in
            store.compileContentRuleList(forIdentifier: textOnlyIdentifier, encodedContentRuleList: textOnlyRulesJSON) { list, _ in
                continuation.resume(returning: list)
            }
        }
    }

    /// Call before the first load so the first page is already clean.
    static func install(in controller: WKUserContentController) async {
        if let list = await ruleList() {
            controller.add(list)
        }
    }

    /// Already compiled: install now, synchronously.
    static func installIfReady(in controller: WKUserContentController) -> Bool {
        guard let compiled else { return false }
        controller.add(compiled)
        return true
    }
}
