# Quiosc — Personal newsstand and social-app shield

| | |
|---|---|
| **Author** | [name] |
| **Date** | 2026-11-01 |
| **Status** | Draft |
| **Audience** | The implementer (including later subagents) who will build this on a Mac |
| **Product** | One-user iPhone app. Not for the App Store. |
| **Working title** | Quiosc |
| **Future project path** | A OneDrive folder on the owner's Windows PC |

This document is a plan. It does not create the Xcode project, and it does not add files under `_Fun`. `_Fun` already holds unrelated personal projects (Python, HTML, KiCad). Those are not an architecture to copy. There is no existing news code.

The behavior of Family Controls, Managed Settings, and Device Activity below is normative. Do not invent a different Screen Time mechanism while implementing.

---

## Overview

Quiosc is a native SwiftUI app for one iPhone. It is a small newsstand for five publications the owner already cares about — The Economist, The New Yorker, The New York Times, The Guardian, and Ara.cat — plus a limit, owned by this app, on social apps the owner picks (Instagram, X, and whatever else they choose in the system picker).

Reading works the way a personal RSS reader works. The app stores headlines, a short standfirst, the date, the section, the canonical URL, and a thumbnail URL. Tapping an item opens the publisher’s own page in a signed-in web view, so an existing subscription works because the owner logs in once. The Guardian is the only publication that may also render article text inside the app, and only from the Guardian Open Platform with a real developer key. With no keys at all, all five papers still appear via RSS.

The limit is not Apple’s Screen Time limit and cannot see it. When a daily budget this app monitors is reached, a Device Activity Monitor extension shields the chosen apps. The shield cannot open Quiosc. The handoff that works is a local notification posted when the shield is shown; tapping it opens Quiosc on Today via `quiosc://today`. The shield itself tells the owner to tap that notification or to open Quiosc from the Home Screen.

Fully automatic redirect — the social app closing and Quiosc appearing with no tap — is impossible with the public APIs and is a non-goal.

---

## Background & Motivation

The owner wants two things that existing apps split apart.

First, Apple News’s shape (a chronological stack, a source badge, one paper at a time) but only for this set. A general reader can subscribe to the same feeds and still does not know that these five are the product, and it cannot be the screen the phone offers when a social app is shut.

Second, a hard stop on Instagram, X, and other chosen apps that lands on those papers instead of on another scroll. Apple’s Settings > Screen Time already has app limits. A third-party app cannot read them, cannot replace Apple’s limit dialog, and cannot register a callback for “Apple’s limit was just hit.” If both are left on, the owner gets both dialogs. The usual blocker products (Opal, Brick, and the same class of apps) do not solve this by intercepting Settings. They run their own Family Controls budget and put up their own shield.

Today the owner is on Windows. An iOS app cannot be compiled, signed, or installed from that machine. Xcode on a Mac is a prerequisite for every PR, and a paid Apple Developer Program membership is a prerequisite for the shield. The project files will live in a OneDrive folder so they sync. That sync is a hazard, not a build system. See [Repository, sync, and the machine that can actually build](#repository-sync-and-the-machine-that-can-actually-build).

Pain if this is designed loosely:

- A PWA, a Python site, React Native, or Flutter does not satisfy the shield. The extensions are a native API. Cross-platform shells still need a Mac and still need Swift extension targets.
- Calling `openURL` from the shield does not work. A device test in September 2026 of `NSExtensionContext.open(url)` from Shield Action did nothing. On iOS 26.5 and later the supported response is `ShieldActionResponse.openParentalControlsApp`, which tells the system to open the app that applied the shield. Below 26.5 that case does not exist, and the handoff stays the notification.
- Usage minutes cannot be copied into the app. A “you used Instagram 47 minutes” figure computed by app code is not implementable. Do not design one.
- Opaque `ApplicationToken`s cannot be turned back into “Instagram” or a bundle id. The app cannot ship with Instagram preselected.

---

## Goals & Non-Goals

### Goals

1. Show all five publications with zero API keys, from RSS, on a phone that has no account with Quiosc.
2. Show one combined Today feed, reverse chronological, with a source badge, and a way to open each publication alone.
3. Remember read and saved state on device. Paint the cached list immediately. Refresh in the foreground. Isolate a dead feed so the other papers stay on screen.
4. Read every article inside Quiosc. Never open the Safari app as the normal path. The New York Times, The Economist, and The New Yorker open as their own logged-in page in an in-app web view. The owner signs in once per site. That page is the full article their subscription pays for.
5. Render a typeset article, not the website, when the publisher actually supplies the body: the Guardian Open Platform `body` field when a developer key is set, and the HTML Ara puts in its own RSS `description`. With an NYT key, upgrade NYT metadata only. Keys are upgrades, not a launch requirement. There is no full-text feed for the Times, the Economist, or the New Yorker, and v1 does not invent one by scraping the logged-in page.
6. Let the owner pick social apps with `FamilyActivityPicker`, set a daily minute budget (default: one shared budget), and have iOS shield those apps when the budget is reached, even if Quiosc is not running.
7. When the shield is up, post a local notification whose tap opens Today. The shield copy tells the owner to tap it or to open Quiosc from the Home Screen.
8. Give the owner an intentional 15-minute pause, capped, performed by the main app, and a debug action that applies the shield immediately.
9. Keep logs on device. No analytics SDK. A short ring buffer the extensions can write so a Settings debug screen can show the last limit event.

### Non-goals

State these in the product, not only here. The second one is the easy one to “fix” later by cheating. Do not.

- **Fully automatic redirect is a non-goal.** iOS will not launch Quiosc when a threshold fires or when a shield appears. No API does this. The owner taps a notification, or opens the app from the Home Screen. v1 does not try to be cleverer than that.
- **Reading or replacing Settings > Screen Time limits is a non-goal.** Impossible. Quiosc owns a separate budget. The Limits screen says so.
- **A minute counter the app computes** (“Instagram, 47 minutes”) is a non-goal. `DeviceActivityReport` can draw a system view, but the host cannot read the number out of it. v1 does not include a report extension.
- **Paywall bypass is a non-goal.** No archive sites, no scraping of subscriber HTML, no cookie injection, no stored subscriber tokens, no JavaScript bridge that pulls article text out of the web view, no user-agent spoof to dodge a wall.
- **Preselecting Instagram, X, or any other app by bundle id is a non-goal.** First run of Limits asks the owner to pick.
- **v1 does not include** widgets, a watch app, iCloud sync, multiple profiles, a morning digest notification, a backend, an account, or a sync service. Those are later, not scope.
- **Website blocking is a non-goal for v1.** Safari can still open instagram.com. Say that on the Limits screen.
- **Distribution is a non-goal.** No TestFlight, no App Store, no Family Controls (Distribution) request. Install from Xcode to the owner’s phone.
- **Proving the app from Windows is a non-goal.** This machine cannot compile it.

---

## Proposed Design

### System shape

Four processes on one phone. Articles never cross into the extensions. Tokens and limit settings never live only in the app process.

```mermaid
flowchart TB
  subgraph phone [iPhone]
    app[Quiosc SwiftUI app]
    db[(SwiftData article store)]
    group[(App Group UserDefaults)]
    monitor[DeviceActivityMonitor extension]
    shieldCfg[Shield Configuration extension]
    shieldAct[Shield Action extension]
    store[ManagedSettingsStore name quiosc.social]
  end
  publishers[RSS and optional Guardian and NYT APIs]
  sites[Publisher sites in WKWebView]

  app -->|read write articles| db
  app -->|fetch metadata only| publishers
  app -->|owner logs in once| sites
  app -->|selection budget flags| group
  app -->|pause off debug only| store
  monitor -->|read tokens and flags| group
  monitor -->|threshold and interval and pause end| store
  shieldCfg -->|read handoff flag write last-posted| group
  shieldCfg -->|local notification quiosc://today| app
  shieldAct -->|ShieldActionResponse.close only| store
  store -->|system shows shield| shieldCfg
  store -->|system delivers button| shieldAct
```

The monitor is called by iOS when the schedule starts and when the event threshold is reached, including when Quiosc is not running. It has a few seconds. It writes the shield and a log line and returns. It does not fetch news.

```mermaid
sequenceDiagram
  participant Owner
  participant Social as Shielded social app
  participant iOS
  participant Mon as Monitor extension
  participant Store as Named ManagedSettingsStore
  participant Group as App Group
  participant Cfg as Shield Configuration
  participant Note as Local notification
  participant App as Quiosc

  Note over Mon,Store: Earlier the same day, app not required to be running
  iOS->>Mon: eventDidReachThreshold
  Mon->>Group: latch this event, handoffArmed true, append log
  Mon->>Store: shield the latched set for this event
  Mon-->>iOS: return

  Owner->>Social: opens the app again
  iOS->>Cfg: configuration(shielding:)
  Cfg->>Group: read handoffArmed and last-posted time
  Cfg->>Note: post "Today's papers are ready" if debounce allows
  Cfg-->>iOS: title, subtitle, Close button
  iOS-->>Owner: shield over the social app
  Owner->>Note: taps the notification
  Note->>App: launch, userInfo link quiosc://today
  App-->>Owner: Today tab, cached papers
```

If notification permission was denied, or the post fails, the sequence stops at the shield. The subtitle still tells the owner to open Quiosc from the Home Screen. That fallback is the supported path, not an error state to paper over.

### Repository, sync, and the machine that can actually build

| Fact | Consequence |
|---|---|
| The authoring machine for this plan is Windows. | No `xcodebuild`, no simulator, no device install, no signing check here. |
| Compilation, signing, and install happen in Xcode on a Mac. | Every PR is authored as source, then built on the Mac. |
| Files sync through OneDrive at `_Fun\Quiosc`. | Lock and conflict risk. See below. |
| `_Fun` is a grab bag of other personal projects. | Do not import their layout, Python packaging, or HTML habits. |

**OneDrive hazards, concretely:**

- DerivedData, `xcuserdata`, and `*.xcuserstate` must not be treated as project source. Xcode’s default DerivedData location (`~/Library/Developer/Xcode/DerivedData` on the Mac) is already outside the repo. Do not set a relative DerivedData path inside the project. `.gitignore` the in-tree junk anyway, because Xcode writes `*.xcodeproj/xcuserdata/`, `project.xcworkspace/xcuserdata/`, and `*.xcuserstate` next to the project.
- `.gitignore` does not stop OneDrive. Those files are still created on the Mac and will still sync. Mitigation is operational: quit Xcode on one machine before the other opens the folder; on the Mac, mark the Quiosc folder “Always Keep on This Device” so a build does not hit dehydrated placeholders.
- Do not edit `project.pbxproj` on Windows and on the Mac in the same window of time. OneDrive conflicted copies corrupt the project in ways git only half-fixes.
- A `.git` directory inside an OneDrive folder can corrupt `index.lock` if two machines touch it. Use git (the pbxproj needs history), but commit from one machine at a time, with Xcode closed on the other. Prefer the Mac for any commit that changes the project file.
- Windows may edit the contents of Swift files that are already members of a target. Adding a new file changes `project.pbxproj` and is a Mac-side edit. Do not hand-author a pbxproj on Windows.

Suggested `.gitignore` (PR 1):

```gitignore
# Xcode user state — never sync, never commit
xcuserdata/
*.xcuserstate
*.xcscmblueprint
*.xccheckout

# Build products, in case someone overrides locations
build/
DerivedData/
.build/

# Secrets. Empty example is committed; real file is not.
Config/Secrets.xcconfig
Config/Local.xcconfig

.DS_Store
```

**What a build requires**

- Mac with Xcode 16 or newer.
- Deployment target iOS 17.0 for the app and for every extension. Mismatched extension deployment targets are a known reason a shield extension silently never runs. Set all four targets to the same iOS version.
- Swift language mode: Swift 5 in Xcode 16 for v1. The extensions are short and the strict Swift 6 checking is not worth a week. The source protocol is still `Sendable`.
- Bundle id prefix, placeholder, changeable: `com.miquelmir.quiosc`. Do not invent an Apple Team ID. Put `DEVELOPMENT_TEAM` in gitignored `Config/Local.xcconfig` so the shared project file does not grow a machine-specific team.
- Signing: Automatic. Paid Apple Developer Program team. A free personal team cannot use Family Controls. Without the entitlement, `requestAuthorization` can stay at `.notDetermined` and look like a no-op.
- The entitlement during development is `com.apple.developer.family-controls` = true, on the app and on each extension. It is available for a development install onto the owner’s phone with a paid membership. The separate Family Controls (Distribution) approval is required for TestFlight and the App Store. This app will not be submitted. Do not file that form for v1.
- Do **not** add `com.apple.developer.device-activity` or `com.apple.developer.deviceactivity.reporting` to any entitlements file. Apple DTS has said those keys are not real. Their presence breaks provisioning.
- Family Controls does not work usefully in the Simulator. PRs 5–7 are device tests. The reader UI can be looked at in the Simulator; login persistence is more trustworthy on device.

### Targets

| Target | Bundle id | Role |
|---|---|---|
| Quiosc | `com.miquelmir.quiosc` | SwiftUI app. SwiftData. RSS and optional APIs. Web view. Authorization, picker, pause, debug shield, notification permission. URL scheme. |
| QuioscMonitor | `com.miquelmir.quiosc.monitor` | Device Activity Monitor. Threshold, interval boundaries, pause end. |
| QuioscShieldConfig | `com.miquelmir.quiosc.shield-config` | Shield appearance and the handoff notification. |
| QuioscShieldAction | `com.miquelmir.quiosc.shield-action` | Buttons. Close only. |

`Shared/` is compiled into all four targets. It holds the store name, the App Group key names, encode/decode of the selection, and `SocialShield.apply` / `clear`. It does not import SwiftData and it does not fetch.

App Group id: `group.com.miquelmir.quiosc`. Entitlement on all four targets.

URL scheme, app target only: `quiosc`. The only route v1 handles is `quiosc://today`.

Extension point identifiers. Copy these. The wrong monitor string (`com.apple.deviceactivity.monitor`, missing `-extension`) and the wrong action string (`com.apple.ManagedSettingsUI.shield-action-service`) are rejected by App Store Connect’s validator and are the wrong template values even for a local install.

| Extension | `NSExtensionPointIdentifier` | Principal class |
|---|---|---|
| Monitor | `com.apple.deviceactivity.monitor-extension` | `$(PRODUCT_MODULE_NAME).DeviceActivityMonitorExtension` |
| Shield Configuration | `com.apple.ManagedSettingsUI.shield-configuration-service` | `$(PRODUCT_MODULE_NAME).ShieldConfigurationExtension` |
| Shield Action | `com.apple.ManagedSettings.shield-action-service` | `$(PRODUCT_MODULE_NAME).ShieldActionExtension` |

The monitor and action identifiers were restated by Apple DTS in 2026 (forums threads 819904 / 829363 and 814945). The configuration identifier is the value in Xcode’s Shield Configuration template and in shipping extension plists. When the Mac’s Xcode generates the targets, prefer the template’s plist over a hand-typed one if they ever differ. Take the class name from that same plist.

Each extension’s entitlements file contains only:

```xml
<key>com.apple.developer.family-controls</key>
<true/>
<key>com.apple.security.application-groups</key>
<array>
  <string>group.com.miquelmir.quiosc</string>
</array>
```

No other Family Controls or Device Activity keys.

Framework imports, and nothing wider:

- App: SwiftUI, SwiftData, FamilyControls, ManagedSettings, DeviceActivity, WebKit, UserNotifications, os.
- Monitor: DeviceActivity, ManagedSettings, FamilyControls, UserNotifications is unnecessary (the shield extension posts), Foundation, os.
- Shield Configuration: ManagedSettingsUI, ManagedSettings, UserNotifications, os.
- Shield Action: ManagedSettings, ManagedSettingsUI.

No Swift packages in v1. RSS is `XMLParser`. That keeps the project openable offline and keeps OneDrive from syncing a `SourcePackages` cache. If a package is added later, resolve it on the Mac only.

### Reading pipeline

```mermaid
flowchart LR
  ui[Today and paper lists]
  db[(SwiftData)]
  coord[RefreshCoordinator]
  rss[RSSArticleSource]
  g[GuardianAPISource]
  n[NYTTopStoriesSource]
  net[URLSession]

  ui -->|paint immediately| db
  ui -->|pull or foreground| coord
  coord -->|parallel isolated tasks| rss
  coord --> g
  coord --> n
  rss --> net
  g --> net
  n --> net
  coord -->|upsert by canonical URL| db
```

**Paint rule.** The list never waits on the network. `@Query` reads SwiftData. A refresh replaces rows in the background. A failed source leaves its previous rows in place and records `lastError` on that `FeedSource`. One dead feed does not clear the others.

**Latency.** One person, a handful of refreshes a day. Default catalog is about 15–20 small RSS GETs, run together, plus one NYT call when that key exists, plus one Guardian search per enabled Guardian section when that key exists. Target: the parallel RSS group finishes in under about 5 seconds on Wi-Fi. That is a target for the fan-out, not a sum of timeouts. Per-request timeout is 10 seconds. A source that exceeds it fails alone. Do not fail the whole refresh. Guardian section searches are not part of that parallel burst: the developer key is 1 call per second, so those searches run one after another and may finish after the RSS rows are already on screen. Cellular is allowed to be slower; stale rows stay on screen. `waitsForConnectivity` is false during a foreground pull so a dead radio does not hang the spinner.

**Volume.** On the order of 50–200 new items a day across five papers, retain 14 days unless saved. See storage numbers in [Data Model Changes](#data-model-changes).

**Foreground refresh.** On `scenePhase == .active`, refresh if the last full attempt was more than 5 minutes ago. Pull to refresh always refreshes. Background App Refresh (`BGAppRefreshTask`, identifier `com.miquelmir.quiosc.refresh`, earliest begin 1 hour) is registered and is best-effort only. Do not promise new papers while the phone is locked. The task uses the same coordinator. It does not run in an extension.

**Keys.** A missing value, an empty string, or any value that still contains `$` means that adapter is off. The RSS sources for that paper still run. See [Secrets](#secrets). The project compiles with no secrets file.

**Merge.** Upsert on normalized canonical URL, with one exception for the Guardian API, below: a keyed search must not insert the rest of the paper. A later RSS pass must not blank fields an API pass filled. Non-empty richer fields win. In particular, a Guardian RSS refresh must not nil out `guardianBodyHTML`. An API pass may replace title, standfirst, thumbnail, section, and byline on a row it is allowed to write. NYT Top Stories may insert and update NYT home URLs. Guardian API drafts may insert and update only URLs returned by a section-scoped search for an enabled Guardian section.

**What is stored from a feed, and what is thrown away.** This is the copyright boundary in code, not a policy paragraph.

| Source | Keep | Drop |
|---|---|---|
| Any RSS except Ara | title, link, pubDate, author if short, section/category if short, one thumbnail URL | `content:encoded` and any full HTML body. Never follow “Continue reading” links to download the article. |
| Guardian RSS | title, link, date, creator, first ~280 characters of tag-stripped description as standfirst, one `media:content` URL (prefer the widest) | The rest of the HTML description. It is an excerpt plus a continue link, not a body we store. |
| NYT RSS | title, link, the plain `description` (it is already a short summary), creator, one `media:content` URL | Nothing that looks like a body. NYT items do not carry one. Do not add one. |
| New Yorker RSS | title, link (not the guid — the guid is an opaque id), short description, categories, `media:thumbnail` | — |
| Economist RSS | title, link (guid is a UUID, not a URL), the one-sentence description, pubDate | — |
| Ara RSS | title, link, `dc:creator`, pubDate, `media:thumbnail` or `media:content` URL, `<subtitle>` as the standfirst, and the `description` HTML sanitized into `araBodyHTML` | Scripts, iframes, and non-https links inside that HTML. On 2026-11-01 `https://www.ara.cat/rss/latest/` put the article HTML in `description`. That is the publisher’s own feed, so the native reader shows it — when it is the whole article. Owner decision 2026-11-28: the feed carries only the opening for some stories, so below 1,500 characters of text (`Article.araFullTextMinimum`) the story opens as ara.cat’s own page in the in-app web view instead, like the Times. If `<subtitle>` is empty, the standfirst is the first sentence of tag-stripped description, capped at 280 characters. The body column still keeps the sanitized HTML. Do not fetch the article page to lengthen it. |
| Guardian API | tag-stripped `headline`, tag-stripped `trailText` as standfirst, thumbnail, tag-stripped `byline`, section, canonical webUrl, and the HTML field `body` into `guardianBodyHTML` | `bodyText` if a response still contains it. That field is plain text, not the documented HTML body, and it is not stored. Do not run the tag allowlist over it. |
| NYT Top Stories | title, abstract, url, section, byline, multimedia URL | There is no body field to store. Do not look for one. |

Standfirst cap: 280 characters, trimmed on a word boundary, ellipsis if cut. Applied to every source so a future feed that starts shipping full text does not silently fill the database.

**Dedupe key.** Normalized canonical URL, not guid.

```swift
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
    if let path = parts.path as String?, path.count > 1, path.hasSuffix("/") {
        parts.path.removeLast()
    }
    return parts.url ?? raw
}
```

Do not strip every query item. Some publisher URLs are path-stable (the five above are, on the samples fetched); a later feed might not be. The denylist is the tracking junk actually seen in the wild, not a claim that all query strings are safe to delete.

**HTTP.** One `URLSession` on the app, `timeoutIntervalForRequest = 10`, cache policy `reloadRevalidatingCacheData` for refresh. Identify as a personal reader, not a browser pretending to be Safari: `User-Agent: Quiosc/1.0 (personal RSS reader; +quiosc)`. Do not spoof Safari or Googlebot. That is not required to fetch RSS, and using it to get past a paywall is out of bounds. Thumbnail bytes are not stored in SwiftData. `URLCache` memory 50 MB, disk 100 MB, used by `AsyncImage` or a thin wrapper. Cap is the point: 2,000 thumbnails at full resolution would be the bulk of the footprint.

**Failure isolation.**

```swift
struct SourceResult: Sendable {
    var sourceID: String
    var drafts: [ArticleDraft]
    var errorDescription: String?
}

func refreshAll() async {
    await withTaskGroup(of: SourceResult.self) { group in
        for source in enabledSources {
            group.addTask {
                do {
                    let drafts = try await source.fetch(since: nil)
                    return SourceResult(sourceID: source.id, drafts: drafts, errorDescription: nil)
                } catch {
                    return SourceResult(sourceID: source.id, drafts: [], errorDescription: String(describing: error))
                }
            }
        }
        for await result in group {
            await persist(result) // error: stamp FeedSource.lastError, do not delete its articles
        }
    }
    await pruneUnsavedOlderThan14Days()
}
```

A throw inside `persist` for one source must not cancel the group. Catch per result.

**Guardian and NYT adapters** sit behind the same `ArticleSource` protocol. If the key is missing, empty, or still contains `$`, they are not inserted into `enabledSources`. They are not a second article model.

Guardian request, developer key, non-commercial. One search **per enabled Guardian section**, never one unfiltered search of the whole paper:

```text
GET https://content.guardianapis.com/search
  ?section={sectionId}
  &order-by=newest
  &show-fields=headline,trailText,thumbnail,byline,body
  &page-size=50
  &api-key=...
```

`sectionId` is the path of an enabled section feed: `world`, `uk-news`, `us-news`, `commentisfree`. The international front (`/international/rss`) has no confirmed section id. Do not send `section=international`, and do not omit `section` to “cover” it. RSS still ingests that front. A response with no `section` parameter is a bug, not a refresh. Do not page deeper. Run the section calls one at a time so they stay under 1 call per second. Four section calls per refresh are still far under 500 a day.

`body` is the field the current search field table types as HTML (https://open-platform.theguardian.com/documentation/search). That string, after the sanitizer, is `guardianBodyHTML`. The same table types `headline`, `trailText`, and `byline` as HTML. Strip tags from those three before the 280-character standfirst cap, the same way Guardian RSS strips its description. Do not request `bodyText`. If a payload also contains `bodyText`, ignore it. Plain text has no `p` tags; treating it as HTML makes the native reader a wall of text, or empty so it always falls through to the web view.

`persist` for a Guardian API result may insert new URLs, but only URLs that came back from one of those section calls. It must not insert sport, football, culture, or anything else an unfiltered `order-by=newest` page would add. A bad key or a failed call leaves the RSS rows in place and does not blank them.

Official developer-tier limits, from the Guardian’s own access page, not from a third-party rate-limit dump that disagrees with it: up to 1 call per second and up to 500 calls per day, with access to article text, free for non-commercial use. Do not ship the public `test` key. Register a real key. Attribute and link to the canonical `theguardian.com` URL. Docs: https://open-platform.theguardian.com/documentation/search and https://open-platform.theguardian.com/access/.

NYT request, one call per refresh, only when a key is present:

```text
GET https://api.nytimes.com/svc/topstories/v2/home.json?api-key=...
```

Verified from the NYT developer FAQ (https://developer.nytimes.com/faq, item 11): 500 requests per day and 5 requests per minute per API. Sleep is not an issue at one call per refresh. The APIs are non-commercial. Top Stories returns abstracts, URLs, and multimedia, not the article body. Article Search is not used in v1: it is a query API, 10 hits per page, and it is the wrong tool for “today’s paper.” RSS remains the no-key path and the fallback if the call fails.

**Native reader.** Used when `guardianBodyHTML` or `araBodyHTML` is non-nil. Guardian’s column is sanitized Open Platform `body` HTML, not `bodyText` and not the Guardian RSS description. Ara’s column is the sanitized RSS `description`. Build a local HTML document. Do not load the article URL into this view.

- `WKWebpagePreferences.allowsContentJavaScript = false`.
- `loadHTMLString(_:baseURL: nil)`.
- Allow only these tags: `p`, `a`, `em`, `strong`, `b`, `i`, `small`, `sub`, `sup`, `blockquote`, `h2`, `h3`, `h4`, `ul`, `ol`, `li`, `br`, `hr`, `img`, `figure`, `figcaption`. `h1` becomes `h2`; `h5` and `h6` become `h4`. Drop `script`, `iframe`, `object`, `embed`, `style`, event-handler attributes, and `href` or `src` values that are not `https`. Owner request 2026-11-28 (subheadings and captions): also drop text marked for screen readers only (`hidden`, `visually-hidden`, `sr-only` and similar classes), turn a photo credit inside a figure (a class containing `credit`) into `<small>`, take an image from `srcset` or `data-src` when `src` is not https (lazy-loading placeholders), balance the tags, and remove empty elements.
- A footer link uses the canonical article URL. Taps are intercepted in `decidePolicyFor` and open the in-app web view, not Safari. The native reader does not navigate itself.
- If sanitizer output is empty, fall through to the in-app web view. Do not show a blank page.

Guardian text is stored for one person under their developer terms. Ara text is stored because Ara put it in the feed. Neither path is a template for the Times, the Economist, or the New Yorker.

**Web reading for the Times, the Economist, the New Yorker, and for Guardian or Ara when there is no body.**

Tapping a row stays inside Quiosc. The Safari app is not opened. The web view is full screen, with the app’s back button, not Safari’s toolbar.

```swift
struct PublisherWebView: UIViewRepresentable {
    let url: URL
    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default() // shared with Safari? NO. Shared inside this app only.
        let view = WKWebView(frame: .zero, configuration: config)
        view.allowsBackForwardNavigationGestures = true
        return view
    }
}
```

`WKWebsiteDataStore.default()` is the app’s own cookie jar, not Safari’s. The owner logs in once inside Quiosc for each paywalled site. That login persists across launches. It is not Safari’s login, and cookies are not copied in either direction. There is no public API to do that cleanly, and doing it to move a subscriber session around is refused.

The Times, the Economist, and the New Yorker do not publish the article body in RSS or in a subscriber API a personal app can call. The Times does have public keys at developer.nytimes.com. Those return headlines, abstracts, and links, not the body. The Economist Content API at developer.economist.com returns article bodies, but only to Economist Pro clients who buy access through their sales team. A personal subscription does not include those credentials. The New Yorker has no public content API. Apple News is the other direction: those publishers push articles to Apple. There is no key that lets this app pull them back out. The logged-in page inside this web view is the full article. It will look like their site, including their header and their own “open our app” banners. Do not strip that page with JavaScript, do not spoof a browser user agent, and do not parse the loaded page into a stored article body. A private on-device web archive of the first N of these pages is allowed, and specified under [Offline and prefetch](#offline-and-prefetch). If a site refuses to render in the embedded view, show one fallback control that presents `SFSafariViewController` for that URL. That sheet stays inside Quiosc and can use an existing Safari login. It is not the reading path, and it is not `UIApplication.shared.open` of the Safari app. Owner decision 2026-11-28: every story's top bar also has an “Open in the paper’s app” button. On that tap only, Quiosc calls `UIApplication.shared.open` with `universalLinksOnly`, so the publisher's own app opens the story if it is installed, and otherwise the same URL opens in Safari. Nothing else in Quiosc leaves the app. Owner decision 2026-11-28: the in-app web view and the prefetch loader carry a `WKContentRuleList` (`ContentBlocker`) that blocks third-party ad networks and hides a few ad-slot containers with `css-display-none`. It is WebKit’s declarative blocker, not JavaScript, and it reads nothing out of the page. It never lists a publisher’s own domain, a paywall or login vendor (Piano/Tinypass and the like), or a consent manager, because blocking those would be a paywall bypass or break the login. The Safari fallback sheet is outside it: `SFSafariViewController` only takes Safari content-blocker extensions. Prototype under review (owner requests 2026-11-28, not yet a final decision): Reader is one app-wide switch (`ReaderSettings`), set in Settings → Reading or with the Reader button at the top of any web story; both flip the same value. With it on, each time a web story (or a link followed from it) finishes loading, Quiosc runs Mozilla’s Readability.js over a clone of the logged-in page in the web view, in an isolated content world, and shows the sanitized result in the JavaScript-off native reader in the same screen, in place of the page. Nothing is presented on top: the page stays loaded underneath (media paused), and turning Reader off shows it again without a reload. Nothing is stored and no message handler exists. When the parse yields under 600 characters (a paywall teaser, a login form, an index page), the page itself shows with a short “No Reader view for this page” note, so the owner can log in; the next page that loads is tried again. The Reader view remembers its paragraph in `readingParagraph`, which a web story does not otherwise use. The earlier Safari Reader sheet is gone: it used Safari’s logged-out cookie jar and so mostly showed teasers. If kept, this replaces the “no JavaScript bridge that pulls article text out of the web view” line under Non-goals for display only; the stored-body rules stay as they are. Owner decision 2026-11-28: scrolling down a web story hides Quiosc’s navigation bar and the site’s own top bar; scrolling up, reaching the top, or following a link brings both back. The site half is `SiteChrome`, a small user script in Quiosc’s own content world (not the page’s). It only adds a CSS transform to elements pinned to the top edge (`fixed` or `sticky`, at least half the width, under 30% of the screen tall) and removes it again. It reads no text, removes nothing, and cannot match a paywall, login, or consent box, which are full-screen or at the bottom. The header is put back before a web archive is taken. Dark mode: `WKWebView` already passes the system appearance to pages as `prefers-color-scheme`; Quiosc does not force a dark style on sites that do not offer one.

### Offline and prefetch

The headline list is already on disk after one refresh. Tapping must not wait on the network for the stories the owner is most likely to open.

Two stores, because two kinds of article exist:

| Kind | Papers | What “already loaded” means |
|---|---|---|
| Text we are allowed to keep | Guardian, when a key returned `body`. Ara, from the RSS `description`. | The native reader opens from SwiftData. No network. This covers every item still inside the 14-day window, not only the first N. |
| Logged-in page | Times, Economist, New Yorker, and La Vanguardia if it is added. Guardian or Ara when the body column is empty. | After the owner has logged in for that site, Quiosc loads the first N of these URLs itself and saves a web archive. A tap opens the archive from disk. |

Owner request 2026-12-01 (saved copies looked unstyled, with page scripts off): “Saved copies in Reader” (Settings › Reading, on by default) shows a saved copy of the story as Reader even with the Reader switch off; the Reader button on that screen switches only that story. When the saved page itself shows, Quiosc sets back what the page's scripts would have: stylesheets loaded as `media="print"`/`rel="preload"` and switched on by `onload`, and images waiting in `data-src`/`data-srcset`. Only attributes the page names; nothing is removed. Owner decision 2026-12-01: “Always keep saved stories” (Settings › Reading offline, on by default) adds every saved story that opens as a web page, on a site the owner has opened, to the front of the queue, whatever its age, filters or place in the list. Saving a story starts a run. Fix 2026-12-01 (owner saw saved stories open as a white page): a page is saved only if Reader's test finds an article on it (so not a blank page, a bot check, a login wall or a teaser). A saved copy opens with the page's own JavaScript off for that load (WebKit `allowsContentJavaScript`; Quiosc's scripts still run), since the copy is the page as already drawn and the site's scripts running again over it can blank it. If the copy shows under 200 characters of text, or has not loaded after 6 seconds, it is deleted and the live page loads instead. Archive version 4 clears older copies. Owner decision 2026-11-30 (replaces “N defaults to 15, counted down the Today list … Per paper is the wrong cut”): N is per paper and defaults to 10. Each paper's list is taken as its own page under Papers shows it (newest first, turned-on sections, muted words, New Yorker extras hidden unless shown), skipping rows that already have a native body, so a paper left out of Today is still saved. The queue takes the papers in turns (each paper's first story, then each one's second, …), so a run cut short still covers every paper's lead stories. The stepper lives in Settings › Reading offline, from 5 to 20 per paper, under a new key, so the old overall count is not read as a per-paper one.

Prefetch runs in the foreground, after a refresh, only on Wi-Fi unless a Limits switch allows cellular. One hidden `WKWebView` at a time, same `WKWebsiteDataStore.default()` as the reader, so the subscriber cookie is sent. When navigation finishes, call `createWebArchiveData` and write the `Data` to a file in the app container, `Caches/archives/<canonical-url-hash>.webarchive`. Store the path on the `Article`. Do not put the bytes in SwiftData. Do not run two of these loads at once. A second one gets the app killed.

On tap, if the file exists, `load(_:mimeType:characterEncodingName:baseURL:)` with MIME type `application/x-webarchive`. If it does not, load the live URL and archive it after this visit so the next open is instant. A row with an archive shows a small saved mark. A row without one, while offline, shows the standfirst and “Not on this phone yet.”

Archives are deleted with the article at the 14-day prune, and when the owner turns prefetch off. They are not a second reader. Nothing parses the archive back into `guardianBodyHTML` or any other body column. If the saved page is a paywall interstitial because the login was missing, the saved mark stays off and the file is deleted.

`BGAppRefreshTask` must not be the mechanism. It does not last long enough to render fifteen pages. A `BGProcessingTask` while charging and on Wi-Fi may continue a queue that was already started. The owner should not expect the cache to fill overnight if the app was never opened.

Owner decision 2026-12-18, shared pages ("Ad hoc"): Quiosc is in the share sheet (`QuioscShare`, App Group only, no Family Controls). The owner taps Share → Quiosc on a page, goes offline, and finds the whole page in Quiosc, pictures included. From Safari, the extension's JavaScript preprocessing file (`SharePage.js`) hands over a copy of the page's DOM as Safari shows it (the owner's own Safari login), with pictures pointed at the ones shown and scripts dropped; the extension draws it in a hidden, non-persistent `WKWebView` with page scripts off and keeps `createWebArchiveData` in the App Group. From another app (a link only) the page is loaded logged-out and kept only if it has at least 1,500 characters of text. The app moves the archive to `Application Support/kept/` (never purged, untouched by turning offline saving off or by a new archive version) when it next opens or runs in the background, and saves the story under the "Ad hoc" paper, dated when shared, out of Today. A shared page opens as the saved page itself, not Reader. When the extension could not keep a copy, the offline queue saves the page signed in, on any site, without waiting for the site to be opened once. This is the owner's own view of a page, kept on their phone for themselves; it changes "no JavaScript bridge that pulls article text out of the web view" for this one, owner-initiated case.

This is a cache of pages the owner is allowed to view, on one phone. It is not a copy for anyone else, and it is not available for a site that refuses the embedded view. Those rows stay live-only.

**Deep link.** App target `CFBundleURLTypes` scheme `quiosc`. SwiftUI:

```swift
.onOpenURL { url in
    guard url.scheme == "quiosc", url.host == "today" else { return }
    router.showToday()
}
```

The notification delegate calls the same `router.showToday()`. The notification does not rely on the system opening the URL by itself. The tap launches the app; the app reads `userInfo["link"]` and routes. The URL scheme is the contract so both entry points share one function. `showToday()` selects the Today tab and pops that tab to its root.

### Screen Time — implement this, do not redesign it

#### What the app cannot do

- It cannot read the limits the owner set in Settings > Screen Time, and it cannot dismiss or replace Apple’s limit dialog. If both are on, both fire. The Limits screen must say, in plain language: turn the Settings limits off for the same apps, or set Quiosc’s threshold a few minutes lower so its shield hits first. There is no API to detect the conflict. The text is static.
- It cannot launch itself when the threshold fires.
- It cannot resolve an `ApplicationToken` to a name or bundle id. UI that shows the current selection uses the system label for the token (`Label(token)` in SwiftUI). The picker starts empty. Copy may say “Pick Instagram, X, and any others.” The code must not contain those bundle ids.
- It cannot read usage minutes into a property. No report extension in v1.
- It cannot make the block unbypassable. The owner can revoke access in Settings > Screen Time > apps with Screen Time access, delete the app, or use the website. v1 says so. Revocation clears the app’s shields; the app re-reads `AuthorizationCenter.shared.authorizationStatus` on foreground and shows a banner if it is no longer `.approved`.
- It does not work usefully in the Simulator. Do not file a bug against the simulator when authorization does nothing.

#### Authorization

Self-control on the owner’s own phone, not a child account:

```swift
try await AuthorizationCenter.shared.requestAuthorization(for: .individual)
```

`.individual` is wrong for a Family Sharing child whose Screen Time is managed by a parent. The plan assumes an adult Apple ID on the owner’s phone. If status stays `.notDetermined` after the call returns, the usual cause is a missing or unsigned Family Controls entitlement, not a UI bug.

Ask during Limits setup, not at first launch of the reader. The reader is useful with the shield still off.

#### Selection and where it is stored

`FamilyActivityPicker(selection: $selection)`. Persist `FamilyActivitySelection` (it is `Codable`) as JSON in the App Group suite `UserDefaults(suiteName: "group.com.miquelmir.quiosc")`. The extension is a different process. Memory, the app’s standard `UserDefaults`, and SwiftData are invisible to it.

On every successful picker dismiss, encode and write, then restart monitoring. If encoding throws, do not call `startMonitoring`, and show the error. Tokens from the simulator are not a valid test of this encode.

v1 honors `applicationTokens` and `categoryTokens`. A category the owner picks is real and must be shielded and counted, or the picker is a lie.

```swift
store.shield.applications = selection.applicationTokens.isEmpty ? nil : selection.applicationTokens
store.shield.applicationCategories = selection.categoryTokens.isEmpty
    ? nil
    : .specific(selection.categoryTokens)
```

v1 ignores `webDomainTokens`. The Limits screen says website versions in Safari are not blocked. Do not set `shield.webDomains`.

#### The one store and the writer policy

```swift
enum SocialShield {
    static let storeName = ManagedSettingsStore.Name("quiosc.social")

    static func apply(applications: Set<ApplicationToken>, categories: Set<ActivityCategoryToken>) {
        let store = ManagedSettingsStore(named: storeName)
        store.shield.applications = applications.isEmpty ? nil : applications
        store.shield.applicationCategories = categories.isEmpty ? nil : .specific(categories)
    }

    static func clear() {
        let store = ManagedSettingsStore(named: storeName)
        store.shield.applications = nil
        store.shield.applicationCategories = nil
    }
}
```

Never construct `ManagedSettingsStore()` with no name. The unnamed store is a different instance. Writing shields from the app and the extension against different instances desyncs: one side thinks the shield is clear, the system still shows it, or the reverse. This is a known failure mode, not a style rule.

| Writer | May call `apply` / `clear` | When |
|---|---|---|
| Monitor extension | Yes | `eventDidReachThreshold` applies. `intervalDidStart` clears. Pause activity `intervalDidEnd` applies again. |
| Main app | Yes | Manual pause (clear, only after the pause schedule is accepted). Feature off (clear, and `stopMonitoring`). Debug force-shield (apply) and debug clear. |
| Shield Configuration | No | Reads the handoff flag. Posts a notification. |
| Shield Action | No | On iOS 26.5 and later, primary button returns `.openParentalControlsApp` after setting the open-Today flag. Otherwise returns `.close`. |

Debug uses the same named store on purpose, so the test is the real shield. It is not a fifth store.

#### Schedule and threshold

One repeating daily activity. The interval must be at least 15 minutes and should not be coded as a full 24-hour span; midnight-to-midnight is a known way to get `startMonitoring` to throw.

```swift
extension DeviceActivityName {
    static let daily = Self("quiosc.daily")
    static let pause = Self("quiosc.pause")
}

extension DeviceActivityEvent.Name {
    static let sharedBudget = Self("quiosc.shared")
    /// Stable name for one application token. `digest` is the first 32 hex
    /// characters of SHA-256 over that token's encoded bytes. Never an index
    /// into `Set<ApplicationToken>`, which has no stable order.
    static func perApp(digest: String) -> Self { Self("quiosc.app.\(digest)") }
}

let schedule = DeviceActivitySchedule(
    intervalStart: DateComponents(hour: 0, minute: 0, second: 0),
    intervalEnd: DateComponents(hour: 23, minute: 59, second: 59),
    repeats: true,
    warningTime: nil
)
```

Default mode is **one shared social budget**. One `DeviceActivityEvent` named `.sharedBudget` whose `applications` and `categories` are the whole selection, so the threshold is cumulative across those apps. Hitting it shields every picked app and category. That matches “a limit on social apps,” not “30 minutes each.” The Limits screen says this in one sentence when shared mode is selected.

Per-app mode is a setting, off by default. The Limits screen says the other sentence: each picked app has its own minutes, and only that app is shielded when its own event fires. Apps that have not reached their threshold stay open. Categories still have no per-app number; they stay on `.sharedBudget` with an empty application set, and that event shields the categories only.

Do not build the per-app event map by enumerating `Set<ApplicationToken>`. Persist an ordered list in the App Group, sorted by digest so a later launch does not reshuffle names:

```swift
struct OrderedAppToken: Codable, Equatable {
    var tokenJSON: Data          // JSONEncoder output of ApplicationToken
    var digest: String           // first 32 hex chars of SHA-256(tokenJSON)
}
```

When the picker changes, encode each application token, compute `digest`, sort by `digest`, and write the array. Event name is `DeviceActivityEvent.Name.perApp(digest:)`. One event per record, `applications: [that token]`, `categories: []`, `webDomains: []`, the per-app minute threshold. The category event, if any, is `.sharedBudget` with `applications: []` and `categories: selection.categoryTokens`. Keep the selection small. Do not invent a hard event cap; if `startMonitoring` throws because the event map is too large, surface the error and tell the owner to pick fewer apps.

`SocialShield.apply` replaces `shield.applications` and `shield.applicationCategories`. The monitor therefore passes the accumulated latched sets, not “the one token that just fired” and not the full picker selection. Latched state in the App Group:

- `latchedAppDigests: [String]` — apps whose own event has fired today.
- `latchedCategories: Bool` — the category event has fired, or shared mode has fired.

Shared mode does not consult digests. Its single event latches the whole selection.

```swift
var threshold = DateComponents()
threshold.minute = minutes // default 30, UI minimum 5, step 5, max 180

let event = DeviceActivityEvent(
    applications: selection.applicationTokens,
    categories: selection.categoryTokens,
    webDomains: [],
    threshold: threshold,
    includesPastActivity: true
)
try DeviceActivityCenter().startMonitoring(.daily, during: schedule, events: [.sharedBudget: event])
```

`includesPastActivity` exists on iOS 17.4 and later. Deployment target stays iOS 17.0. On 17.4 and later, call the initializer that takes the flag and pass `true`, so a budget turned on at noon still counts use from earlier in today’s interval. The older initializer has no flag. Historical behavior of that initializer already counted activity from earlier in the interval; iOS 17.4 is when the new default became `false` (https://developer.apple.com/forums/thread/745675). Do not raise the deployment target to “fix” an under-count on 17.0–17.3. Do not add a second counter for it. The owner’s phone in 2026 will not be the reason to drop iOS 17.0.

UI minimum is 5 minutes. A 0-minute threshold would shield immediately and looks like a bug. The number 30 is only a default.

Changing minutes, mode, or selection calls `stopMonitoring([.daily])` and `startMonitoring` again. Do this from the main app, after the App Group write succeeds.

`intervalDidStart` for `.daily`:

- `SocialShield.clear()`.
- Set `shieldsLatched = false`, clear `latchedAppDigests`, set `latchedCategories = false`, set `handoffArmed = false`, reset pause count and handoff-post count, clear `pauseUntil`.
- Append `"interval started, shields cleared"`.
- Return. Do not network.

`eventDidReachThreshold(_:activity:)` branches on the event name. If the feature flag is off, return. Do not post the notification here and do not fetch news. The notification is posted when the shield is displayed.

- `.sharedBudget` while mode is `.shared`: latch every saved application token and every saved category. `SocialShield.apply` that whole selection. Set `shieldsLatched = true`, `handoffArmed = true`. Append `"threshold reached, shields applied"`.
- `.sharedBudget` while mode is `.perApp`: this event is categories only. Set `latchedCategories = true`. `SocialShield.apply` the apps already in `latchedAppDigests` plus those categories. Do not add application tokens that have not fired. Set `shieldsLatched` if the applied sets are non-empty. Append `"category threshold reached"`.
- Any `quiosc.app.{digest}`: look up that digest in the ordered list. If it is missing, append `"unknown per-app event"` and return. Union that one token into `latchedAppDigests`. `SocialShield.apply` only the latched application tokens, plus categories only if `latchedCategories` is already true. Set `shieldsLatched = true`, `handoffArmed = true`. Append `"per-app threshold reached"`. Other picked apps stay unshielded.

`apply` replaces the store’s sets. Passing the full picker selection from a per-app event is the bug this branch exists to prevent. A pure function `latchedSet(after event:)` is unit-tested with two digests so the branch does not depend on waiting for two real thresholds.

If `startMonitoring` throws, leave the feature flag false, do not claim the limit is on, and append the error string to the ring buffer.

#### Shield UI

The shield is not a SwiftUI screen. `ShieldConfigurationDataSource` returns a value type. At most two buttons. v1 uses one.

Copy is English. The owner chose an English interface on 2026-11-02. Do not ship a Catalan shield in v1.

On iOS 26.5 and later the primary button is the direct handoff. Below that, the button only closes, so it must not be labeled as if it opens the app.

| Field | iOS 26.5 and later | Earlier |
|---|---|---|
| Title | Time for the paper | Time for the paper |
| Subtitle | Today’s papers are ready. | Today’s papers are ready. Tap the notification, or open Quiosc from the Home Screen. |
| Primary button | Read Quiosc | Close |
| Secondary button | absent | absent |

Colors: off-white background, near-black title, no alarm-red “blocked” treatment. Icon: the app icon, or a simple newspaper glyph. `backgroundBlurStyle` can be `.systemThinMaterial`.

`ShieldConfigurationDataSource` does not take `ApplicationToken`. The overrides that the system calls take `Application`, `WebDomain`, and `ActivityCategory` (https://developer.apple.com/documentation/managedsettingsui/shieldconfigurationdatasource). An `override` on a token signature does not compile. A method with that signature and no `override` compiles and is never called, so the shield stays the system default and the handoff never runs. Do not “fix” that by switching this extension to the Shield Action types. Shield Action is a different class and stays on tokens.

```swift
final class ShieldConfigurationExtension: ShieldConfigurationDataSource {
    override func configuration(shielding application: Application) -> ShieldConfiguration {
        HandoffNotification.scheduleIfNeeded()
        return QuioscShield.copy
    }

    override func configuration(
        shielding application: Application,
        in category: ActivityCategory
    ) -> ShieldConfiguration {
        HandoffNotification.scheduleIfNeeded()
        return QuioscShield.copy
    }

    override func configuration(shielding webDomain: WebDomain) -> ShieldConfiguration {
        HandoffNotification.scheduleIfNeeded()
        return QuioscShield.copy
    }

    override func configuration(
        shielding webDomain: WebDomain,
        in category: ActivityCategory
    ) -> ShieldConfiguration {
        HandoffNotification.scheduleIfNeeded()
        return QuioscShield.copy
    }
}
```

All four return the same `QuioscShield.copy`. A category shield that still shows the system shield means that overload is missing or the extension did not run. `scheduleIfNeeded()` does no network. It does not wait. See the next section. The configuration callback must return immediately. Apple’s contract is that the extension runs in a sandbox that prevents network requests and moving sensitive content out of the extension, and that the system shows the default shield if the configuration takes too long to return.

#### Notification handoff

Permission is requested by the **main app**, in Limits setup, before monitoring starts. The extension is not a reliable place to prompt. If the owner denies it, monitoring still starts; the subtitle is the whole handoff.

Post from Shield Configuration, not from the monitor, and not from Shield Action. Do not move the post to `eventDidReachThreshold`. There is no second process that runs when the shield appears, and moving the post would change when the banner fires. Do not add an Open button to repair a failed post.

`scheduleIfNeeded()` decides the debounce synchronously, calls `UNUserNotificationCenter.current().add`, and returns. It does not `await` the completion. `configuration(shielding:)` then returns `QuioscShield.copy` on the same turn. Waiting on `add` risks the system discarding the custom copy because the extension took too long. The completion runs later, if the extension is still alive:

- Success: append `notification posted`, set `lastHandoffAt`, increment `handoffPostsToday`.
- Failure: append `notification post failed` plus the error’s localized description. Do not retry from the monitor. Do not call `openURL`.

The debounce decision itself, before `add`, is synchronous App Group state so two configuration calls in the same second do not submit two requests:

- If `handoffArmed` is true, clear it and submit.
- If it is false but `shieldsLatched` is true and `lastHandoffAt` is older than 30 minutes and `handoffPostsToday` is under 4, submit again. That recovers a banner the owner dismissed without opening Quiosc.
- Otherwise do not submit. Opening Instagram twenty times must not stack twenty notifications.
- `intervalDidStart` zeros `handoffPostsToday`.

If the extension cannot submit `add` at all, that is a limit of v1, not a missing button. The subtitle is the whole handoff: tap the notification if it appears, or open Quiosc from the Home Screen. The device test records whether `add`’s completion ran and whether it was rejected, not only whether a banner was visible. A swallowed banner and a rejected `add` are different lines in the ring buffer.

Notification content, when a request is submitted:

- Identifier `quiosc.handoff`, so a new one replaces a pending one (`removePendingNotificationRequests` before `add`).
- Title: `Today's papers are ready`.
- Body: `Open Quiosc. The social apps stay shielded for today.`
- `userInfo = ["link": "quiosc://today"]`. No article title, no token, no key.
- Trigger: `UNTimeIntervalNotificationTrigger(timeInterval: 1, repeats: false)`. A one-second trigger schedules the banner instead of depending on a synchronous present inside the shield callback. This is not a claim that a nil trigger was device-tested.
- Do not request Time Sensitive or Critical alerts.

The sandbox line about not moving sensitive content is why the notification text is fixed and why this extension does not read SwiftData. A local notification request is the handoff. It is not an article export.

Shield Action, every overload, stays on tokens. Do not change them to `Application` or `WebDomain`. Those types belong to Shield Configuration.

```swift
override func handle(
    action: ShieldAction,
    for application: ApplicationToken,
    completionHandler: @escaping (ShieldActionResponse) -> Void
) {
    guard action == .primaryButtonPressed else {
        completionHandler(.close)
        return
    }
    // The app reads this on launch and selects Today. The response itself carries no URL.
    sharedDefaults.set(true, forKey: LimitKey.openToday)
    if #available(iOS 26.5, *) {
        completionHandler(.openParentalControlsApp)
    } else {
        completionHandler(.close)
    }
}
```

`openParentalControlsApp` is the documented case that tells the system to open the app responsible for the shield. It is available on iOS 26.5 and later (https://developer.apple.com/documentation/managedsettings/shieldactionresponse/openparentalcontrolsapp). The deployment target stays iOS 17. The `if #available` check is required. Do not call it by a raw value.

The same body is used for `handle(action:for webDomain: WebDomainToken, completionHandler:)` and `handle(action:for category: ActivityCategoryToken, completionHandler:)`. Do not return `.defer` (it re-shows the shield). Do not return `.none`. Do not call `NSExtensionContext.open` or `openURL`. That path was tested in September 2026 and did nothing. Do not use a private API. On iOS 26.5 the button and the app are still two processes. The system switches from the shield to Quiosc. It does not embed Quiosc inside the shield. On earlier systems the button only closes, and the notification is the handoff.

#### Pause

The owner confirmed this on 2026-11-02: a pause exists, 15 minutes, at most 2 per local day.

15 minutes is also the minimum `DeviceActivitySchedule` length, which is why the re-shield does not depend on an in-memory `Task.sleep`. The main app is the writer that clears the shield. The monitor is the writer that puts it back, so a suspended app cannot forget.

Order matters. If the schedule is rejected, the shield stays up and the counter does not increment.

```swift
func beginPause() throws {
    guard featureEnabled, shieldsLatched else { return }
    guard pausesUsedToday < PausePolicy.maxPerDay else { throw LimitError.pauseCapReached }
    let start = Date()
    let end = start.addingTimeInterval(PausePolicy.duration) // 15 * 60
    try DeviceActivityCenter().startMonitoring(
        .pause,
        during: schedule(from: start, to: end, repeats: false)
    )
    // Only now:
    SocialShield.clear()
    pausesUsedToday += 1
    pauseUntil = end
    appendLog("pause scheduled")
}
```

`schedule(from:to:repeats:)` builds `DateComponents` in the current calendar for hour, minute, and second. `repeats: false`.

Monitor `intervalDidEnd` for `.pause`:

- If the local day has changed since the pause was scheduled, do nothing. The daily `intervalDidStart` already cleared the latch and reset the day. Re-applying would shield a fresh day.
- If `featureEnabled` is false, do nothing.
- If `shieldsLatched` is still true, `SocialShield.apply` the latched set only. Shared mode: the whole selection. Per-app mode: `latchedAppDigests` plus categories only if `latchedCategories` is true. Do not shield apps whose events never fired. Set `handoffArmed = true`, append `"pause ended, shields reapplied"`.
- `stopMonitoring([.pause])`.

The pause does not grant 15 minutes of unmetered use that resets the budget. The threshold already fired. When the pause ends, the shield comes back even if the owner never opened the social app during the pause. Say that on the button: “Unlock for 15 minutes (2 per day). The shield comes back after.”

Feature off, main app, and only the main app:

```swift
try? DeviceActivityCenter().stopMonitoring([.daily, .pause])
SocialShield.clear()
featureEnabled = false
shieldsLatched = false
handoffArmed = false
```

#### Debug force-shield

A button at the bottom of Limits, visible in v1 because this is a personal build and the real threshold is a bad way to test. It calls `SocialShield.apply` with the saved tokens (the whole current selection, which is what a shared-budget threshold would shield), sets `shieldsLatched` and `handoffArmed`, and appends `"debug shield applied"`. A second button calls `SocialShield.clear()` and clears the latch. Both use `quiosc.social`. The caption is: “Stays up until you tap clear, turn the limit off, or the next daily reset if monitoring is running.” It must not say that midnight will clear it. `intervalDidStart` on `.daily` is the only automatic clear, and `.daily` exists only after `startMonitoring` has succeeded. Feature off, a thrown `startMonitoring`, and a debug shield applied before the schedule exists all leave the shield up across midnight. The three recovery steps below are the real way out.

The owner then opens the shielded app and checks the copy and the notification. This is the acceptance test for PRs 6 and 7. It does not require waiting for the threshold.

#### Stuck-shield recovery

If a bug leaves shields up:

1. Limits toggle off (feature-off path above).
2. Debug clear.
3. If the app will not launch, Settings > Screen Time > apps with Screen Time access, revoke Quiosc. The system drops the shields. Re-enable later.

Document those three steps on the debug screen in one line each.

### App UI

Five tabs. Owner decision 2026-11-29: Usage joins as the fourth, before Settings.

| Tab | Contents |
|---|---|
| Today | All articles, `publishedAt` descending, tie-break `canonicalURL`. Source badge (short name). Unread dot. Section chip if present. Pull to refresh. Filter chip for unread, off by default (read items stay visible). |
| Papers | Seven rows: Economist, New Yorker, New York Times, Guardian, Ara, Construction Physics (added 2026-12-10), claude.dev (added 2026-12-19). Push a list filtered to that publication. Same row view as Today. |
| Saved | `isSaved == true`, same row, newest save or newest published — use published, so it matches the other lists. |
| Usage | Owner request 2026-11-29: a dashboard of reading. Period (7 days, 30 days, 12 months, all). Totals: stories opened, words read, time, finished, abandoned, words a minute. A bar chart per day or per month stacked by paper (stories, words read or minutes), a row per paper, and the abandoned stories (tap to resume while the story is still stored). **Words read** are the words of the article itself that have been on screen, in our typeset page (`<article>` only) or, with Reader off, on the publisher's page by finding the Reader copy's paragraphs there, so menus and "more stories" after the end never count. They only go up, and rise at most 15 a second, so flicking to the end is not reading. **Time** counts with the story on screen and the app in front, and stops after two minutes without a scroll. Words and time are booked on the day they happen; a story counts on the day it was first opened. **Finished**: 90% of the words read. **Abandoned**: unfinished and not opened for a day. Kept in `reading-log.json` in Application Support, not in SwiftData, so the 14-day prune does not touch it; the tab can clear it. `ReadingTracker` measures, `ReadingLog` stores, `UsageStats` adds up. |
| Settings | Owner decision 2026-11-28: the fourth tab is Settings, not Limits. Papers: per paper, show in Today or not, and a toggle for every section feed in the catalog with its live status (working, not working, not checked yet). Today filters: how many days back, unread only, hide New Yorker extras, muted words and phrases (whole words, ignoring case and accents; they apply on each paper's page too). Reading offline (moved here from Limits). A link to Limits. Filters hide rows in memory; they never delete a row. |
| Limits (under Settings) | Authorization status, picker, shared vs per-app with the one-sentence description of what a hit shields, minutes, notification permission, pause button and remaining count, the static warning about Settings limits, feature toggle, debug shield, last ring-buffer events. |

Tapping a row marks `isRead = true` and stays inside Quiosc. Guardian or Ara opens the native reader when that body is stored. The Times, the Economist, and the New Yorker open the in-app web view. A toolbar control toggles `isSaved`. There is no Safari button on the row.

Empty states: “No papers yet” with a refresh button before the first success; per-paper error banner using `FeedSource.lastError` without hiding sibling papers.

Display name is Quiosc. Chrome, empty states, Limits, and the shield are English. The owner chose that on 2026-11-02. Build the strings as an English String Catalog from PR 1 so a later language is a file, not a rewrite. Do not add Catalan UI strings in v1. Article text is never translated. Ara stays Catalan because that is the language of the feed.

### Feed catalog

Every URL below was checked on 2026-11-01 unless the row says otherwise. Publishers change feeds. The implementer re-GETs a feed on the day it is committed. A response that is not RSS is dropped. For an Economist section other than Leaders, RSS with a title and a link is not enough: the items have to be articles from that section. Do not hard-code a feed that was not rechecked just because this table lists it. Do not replace a dropped feed with a guessed URL.

Confirmed by GET on 2026-11-01 (RSS 2.0, items with title and link):

| Publication | URL | Notes from the sample |
|---|---|---|
| Guardian | `https://www.theguardian.com/international/rss` | HTML description, `dc:creator`, `media:content` at several widths, `guid` is the article URL. |
| NYT | `https://rss.nytimes.com/services/xml/rss/nyt/HomePage.xml` | Short plain `description`, `dc:creator`, `media:content`, `guid` is the article URL. |
| New Yorker | `https://www.newyorker.com/feed/everything` | Short description, categories, `media:thumbnail`. `guid` is **not** a URL. The channel’s `atom:link` rel=self is `https://www.newyorker.com/feed/everything/rss`. The URL without the trailing `/rss` returned RSS. Prefer the self URL if a re-GET confirms it; either way dedupe on `link`. |
| Economist | `https://www.economist.com/leaders/rss.xml` | Title plus one-sentence description. `guid` is a UUID. No thumbnail in the sample. |
| Ara | `https://www.ara.cat/rss/latest/` | Confirmed RSS. `<subtitle>` is the standfirst. `description` is article HTML and is stored, sanitized, as `araBodyHTML`. Channel `language` said `es` while the items were Catalan. Do not trust it and do not translate. `guid` is the article URL. |
| Construction Physics | `https://www.construction-physics.com/feed` | Added 2026-12-10 at the owner's request. Substack RSS 2.0, 20 items, `dc:creator` byline, image as `enclosure`. Treated like every other paper: a capped excerpt; `content:encoded` is never stored. Opens the post in the in-app web view. One feed, no sections. |
| claude.dev | `https://claude.dev/rss.xml` | Added 2026-12-19 at the owner's request: Anthropic's developer blog. RSS 2.0, 24 items, `dc:creator` byline, one `category` per item (Playbooks, Engineering…) used as the section chip. `description` is a one-line summary; no images, no full text. Opens the post in the in-app web view. One feed, no sections. |

Ara’s directory page `https://www.ara.cat/rss.html` was fetched the same day and lists these section feeds: `latest`, `internacional`, `politica`, `economia`, `societat`, `cultura`, `media`, `esports`, `estils`, `opinio`, `gent`, each under `https://www.ara.cat/rss/{section}/`. One climate link is `https://www.ara.cat/rss/category/section/1059148/`. That numeric path looks unstable. Do not subscribe to it in v1. The directory hrefs other than `latest` were not individually re-fetched; GET them before enabling.

Not fetched, same pattern as a fetched neighbor, **starting points — verify when building**:

| Publication | URL | Why it is in the proposal |
|---|---|---|
| Economist | `https://www.economist.com/briefing/rss.xml` | Same `/{section}/rss.xml` pattern as Leaders. Enable only if the items are articles from Briefing (headline plus a short standfirst), not because the response is RSS. |
| Economist | `https://www.economist.com/finance-and-economics/rss.xml` | Same pattern. Same article-shape check. |
| Economist | `https://www.economist.com/europe/rss.xml` | Same pattern. Same article-shape check. |
| Guardian | `https://www.theguardian.com/world/rss` | Section URL plus `/rss`, the pattern international confirmed. |
| Guardian | `https://www.theguardian.com/uk-news/rss` | Same. |
| Guardian | `https://www.theguardian.com/us-news/rss` | Same. |
| Guardian | `https://www.theguardian.com/commentisfree/rss` | Same. |
| NYT | `https://rss.nytimes.com/services/xml/rss/nyt/World.xml` | Same directory pattern as HomePage. |
| NYT | `https://rss.nytimes.com/services/xml/rss/nyt/Opinion.xml` | Same. |
| NYT | `https://rss.nytimes.com/services/xml/rss/nyt/US.xml` | Same. |

Do not subscribe to `https://www.economist.com/latest/rss.xml` in v1 even if a GET succeeds. It overlaps the section feeds and is a large backlog. Do not subscribe to `https://www.economist.com/the-world-this-week/rss.xml`. A fetch on 2026-11-01 showed that URL is live RSS and is not the paper: cover-story newsletters, cartoons, and weekly items titled only “Politics” or “Business”. It is not in the default and not a starting point. Do not put a different guessed Economist URL in its place. If Briefing, Finance, or Europe fail the article-shape check, Economist in v1 is Leaders only.

The New Yorker stays on `https://www.newyorker.com/feed/everything`. Do not switch to a narrower feed unless a re-GET on the build day shows that the narrower feed is actually the magazine. The fix for the mix is the filter. On that re-GET, list every category that is not magazine reporting, criticism, fiction, or poems, and add any new non-paper category to the hide list in the same change. Until that list exists, the default hide is a case-insensitive substring match:

- On any category: `Podcast`, `Cartoon`, `Humor`, `The New Yorker Festival`, `Video Dept.`
- On category or title: `Gift Guide`

That is what the 2026-11-01 feed needed. `Cartoon` and `Podcast` alone leave `Culture / The New Yorker Festival`, `Culture / Video Dept.`, and `Humor / Shouts & Murmurs` in Today. Keep magazine reporting, criticism, fiction, and poems (including items categorized `Magazine / Fiction` and `Magazine / Poems`). The hide is the default. Papers for The New Yorker can show the hidden groups with a toggle; the toggle defaults off.

**Proposed default set**, until the owner answers the sections question:

- Economist: Leaders (confirmed articles). Briefing, Finance and economics, and Europe only after the article-shape check. Not The world this week. Not `latest`. Not every section.
- New Yorker: `/feed/everything`, with the hide list above.
- NYT: Home Page RSS always. World and Opinion RSS on by default after their GETs succeed. US off by default so the combined feed is not half one paper. Top Stories `home.json` only when a key exists, merged by URL.
- Guardian: international (confirmed, RSS only) plus world, uk-news, us-news, and commentisfree after their GETs succeed. A keyed search is one call per those four section ids. It may insert URLs from those calls only. It does not replace RSS, and a bad key does not blank RSS. There is no unfiltered Guardian search.
- Ara: `latest`, `internacional`, `politica`, `economia`, `opinio`, `cultura`. Off by default: esports, estils, gent, media, societat, and the numeric climate feed.

The app must still show all five publications if every optional feed GET fails at build time and no keys are present. The minimum catalog that satisfies that is the five confirmed URLs alone, which means Economist is Leaders only. Ship that minimum if a starting-point URL fails its check; do not block the PR on a section feed.

### Secrets

`Config/Secrets.xcconfig`, gitignored:

```
GUARDIAN_API_KEY =
NYT_API_KEY =
```

Commit `Config/Secrets.xcconfig.example` with the same empty keys and a one-line comment: register a Guardian developer key at the Open Platform, and an NYT key at developer.nytimes.com. Do not put a real key in the example.

`Config/Shared.xcconfig` sets both keys to empty **before** the optional include, so a missing secrets file cannot leave the literal `$(GUARDIAN_API_KEY)` in the built plist:

```
GUARDIAN_API_KEY=
NYT_API_KEY=
#include? "Secrets.xcconfig"
```

A later assignment in `Secrets.xcconfig` overrides the empty default. The example file being committed does not define the build settings unless it is copied onto that include path. Info.plist:

```xml
<key>GUARDIAN_API_KEY</key>
<string>$(GUARDIAN_API_KEY)</string>
<key>NYT_API_KEY</key>
<string>$(NYT_API_KEY)</string>
```

Read via `Bundle.main.infoDictionary`. Treat missing, empty, or any value that still contains `$` as no key, in one function used by both adapters. Never log the value, including the unresolved `$(...)` form. Never put it in the ring buffer or in a SwiftData row.

`Config/Local.xcconfig`, gitignored, holds `DEVELOPMENT_TEAM = ` for the Mac that signs. Empty in git.

---

## API / Interface Changes

Greenfield. There is no previous interface. These are the contracts PR 2 and later code against.

### Article source

```swift
enum PublicationID: String, Codable, CaseIterable, Sendable {
    case economist
    case newYorker
    case nyt
    case guardian
    case ara
}

struct ArticleDraft: Sendable, Equatable {
    var canonicalURL: URL
    var publication: PublicationID
    var title: String
    var standfirst: String
    var publishedAt: Date
    var section: String?
    var byline: String?
    var thumbnailURL: URL?
    /// Guardian Open Platform body only. Nil for every other source, including Guardian RSS.
    var guardianBodyHTML: String?
    /// Sanitized HTML from Ara’s RSS description. Nil for every other paper.
    var araBodyHTML: String?
    var feedURL: URL?
}

protocol ArticleSource: Sendable {
    var id: String { get }
    var publication: PublicationID { get }
    func fetch(since: Date?) async throws -> [ArticleDraft]
}

struct RSSArticleSource: ArticleSource {
    let id: String
    let publication: PublicationID
    let feedURL: URL
    let session: URLSession
    func fetch(since: Date?) async throws -> [ArticleDraft]
}

struct GuardianAPISource: ArticleSource {
    let apiKey: String
    var id: String { "guardian.api" }
    var publication: PublicationID { .guardian }
    func fetch(since: Date?) async throws -> [ArticleDraft]
}

struct NYTTopStoriesSource: ArticleSource {
    let apiKey: String
    var id: String { "nyt.topstories.home" }
    var publication: PublicationID { .nyt }
    func fetch(since: Date?) async throws -> [ArticleDraft]
}
```

`since` may be ignored in v1. Feeds are small enough to refetch whole and upsert. Do not design a delta protocol.

`GuardianAPISource` and `NYTTopStoriesSource` are constructed only when the key is non-empty. They throw `SourceError.notConfigured` if called with an empty key anyway, so a wiring mistake fails that source and not the refresh.

### Shield application

The only function that writes shields. App and monitor both call it. Shield extensions do not.

```swift
enum SocialShield {
    static let storeName: ManagedSettingsStore.Name

    static func apply(
        applications: Set<ApplicationToken>,
        categories: Set<ActivityCategoryToken>
    )

    static func clear()
}
```

### Routing

```swift
@MainActor
final class Router: ObservableObject {
    @Published var tab: Tab = .today
    func showToday()
}

enum Tab: Hashable {
    case today, papers, saved, limits
}
```

`showToday()` is the only deep-link handler. `onOpenURL` and the notification response both call it.

### Limit store

```swift
struct LimitSettings: Codable, Equatable {
    var featureEnabled: Bool
    var mode: BudgetMode           // .shared or .perApp
    var sharedMinutes: Int         // default 30
    var perAppMinutes: Int         // default 30, used when mode == .perApp
    var shieldsLatched: Bool
    var handoffArmed: Bool
    var lastHandoffAt: Date?
    var handoffPostsToday: Int
    var pausesUsed: Int
    var pausesDay: String          // yyyy-MM-dd in the phone calendar
    var pauseUntil: Date?
}

enum BudgetMode: String, Codable {
    case shared
    case perApp
}
```

Selection is stored separately as the raw `FamilyActivitySelection` JSON (`selectionJSON: Data`), not inside `LimitSettings`, so a settings edit does not rewrite tokens.

```swift
struct LimitEvent: Codable {
    var at: Date
    var message: String
}
```

Ring buffer: at most 50 `LimitEvent`s under one App Group key. Append drops the oldest. Messages are the fixed strings in the monitor section plus an error suffix. No article titles, no tokens, no API keys.

---

## Data Model Changes

No migration from an older app. v1 is one `VersionedSchema`. During development, before the owner depends on the store, deleting the SwiftData store is allowed. After that, add a new schema version; do not ship a debug “wipe” in the release UI.

The store lives in the app container. Extensions do not open it. Opening one SwiftData store from the monitor is how you get migration locks and a killed extension.

```swift
@Model
final class Article {
    @Attribute(.unique) var canonicalURL: String
    var publicationRaw: String
    var title: String
    var standfirst: String
    var publishedAt: Date
    var section: String?
    var byline: String?
    var thumbnailURL: String?
    /// Sanitized Guardian Open Platform `body` HTML. Nil for RSS and for every other paper. Never `bodyText`.
    var guardianBodyHTML: String?
    /// Sanitized HTML from Ara’s RSS description. Nil for every other paper.
    var araBodyHTML: String?
    /// Relative path of a web archive for a paywalled page. Nil when the native body is enough, or when prefetch has not finished.
    var archivePath: String?
    var isRead: Bool
    var isSaved: Bool
    var fetchedAt: Date
    var sourceID: String
}

@Model
final class FeedSource {
    @Attribute(.unique) var url: String
    var publicationRaw: String
    var sectionName: String
    var enabled: Bool
    var lastSuccessAt: Date?
    var lastError: String?
}
```

`publicationRaw` stores `PublicationID.rawValue`. A computed property maps it back. SwiftData and app-vs-extension modules get along better with a string column than with a shared enum in the model macro.

Indexes: unique `canonicalURL` is the dedupe. Queries are `publishedAt` descending, optional equality on `publicationRaw`, and `isSaved == true`. The table is a few thousand rows. No extra index work unless a device shows a hitch.

**Prune.** On launch and after each refresh:

```swift
let cutoff = Calendar.current.date(byAdding: .day, value: -14, to: .now)!
try context.delete(model: Article.self, where: #Predicate<Article> {
    !$0.isSaved && $0.publishedAt < cutoff
})
```

Saved rows stay until the owner unsaves them, then the next prune can delete them if they are older than 14 days. No second retention job.

Owner rule 2026-12-19, for every paper: each paper keeps its 10 newest stories whatever their age (`RefreshCoordinator.keepNewestPerPaper`), so a low-frequency feed (Construction Physics, claude.dev) never empties its Papers page. A refresh inserts each feed's 10 newest even past the 14-day window, and the prune spares each paper's 10 newest by `publishedAt`. Today still stops at 14 days; the older ones show only on the paper's own page (and in search).

**Storage estimate**, order of magnitude, one phone:

| Piece | Assumption | Size |
|---|---|---|
| Article rows | 150 new items/day × 14 days ≈ 2,100 rows. ~1 KB of text each (title, 280-char standfirst, URLs, flags). | ~2–5 MB with SwiftData overhead |
| Guardian bodies | Only with a key. ~40 items/day × 14 × ~15 KB sanitized HTML. | ~8 MB |
| Ara bodies | From the RSS description. ~40 items/day × 14 × ~15 KB. | ~8 MB |
| Saved overflow | A person saving generously, a few hundred extra rows. | under 5 MB |
| Thumbnails | Not in SwiftData. `URLCache` disk cap. | 100 MB cap |
| App Group | Selection blob is small (tokens, not names). Ring buffer is 50 short strings. | under 1 MB |

Plan for under 30 MB of text and a 100 MB image cap. There is no sync and no backup design beyond the phone’s own iCloud device backup of the app container, which v1 does not disable and does not build a feature on. If that backup is undesirable later, it is a one-line entitlement change, out of scope now.

**Limit settings are not SwiftData.** They are App Group `UserDefaults` because the monitor has to read them in the first milliseconds without opening a database.

---

## Alternatives Considered

### 1. NetNewsWire or Reeder, plus Opal or a similar blocker

This is the honest buy-don’t-build option.

What it gives: a maintained RSS reader, and a maintained Family Controls app, and no Xcode project. NetNewsWire already does on-device RSS, read state, and a web view or Safari handoff. Opal (and Brick, and that class of app) already does authorization, the picker, a threshold, and a shield.

What it does not give, which is the actual product: one combined handoff into this exact five-paper set; shield title and subtitle the owner wrote; a notification that opens that set on Today; a pause policy the owner picked; no subscription to a blocker. Two apps also means the shield’s only advice is whatever the blocker ships, which will not be “the Economist, the New Yorker, the Times, the Guardian, and Ara are one tap away.”

Choose buy-don’t-build if there is no Mac or no paid developer membership. In that case the shield half of this document cannot be built at all, and a purchased blocker is the only Screen Time option. Choose build if both exist and the handoff into these papers is the point.

### 2. A Windows-hosted Python aggregator and a thin client

Rejected for v1. The phone can fetch five to twenty feeds itself. A server does not unlock Family Controls, Device Activity, or Managed Settings. It adds a machine that must be on, a place a private reading list can leak, and a client that still cannot shield anything. The owner’s Windows box is the wrong tier for this. A server remains a non-goal even as “just for the Guardian key,” because the key can live in the app’s gitignored xcconfig and the calls are well under the daily quota.

### 3. Hook Settings > Screen Time, or a Shortcuts automation “when the limit is exceeded”

Rejected because the trigger does not exist.

Settings limits are not readable, and Apple’s limit dialog is not replaceable. Shortcuts has no “Screen Time limit exceeded” event. Focus filters and personal automations can run on a schedule, when the phone arrives somewhere, or when the owner taps a shortcut. They cannot intercept an app launch because a usage threshold was crossed, and they cannot dismiss Apple’s shield. “When Instagram is opened, open Quiosc” is not an available automation, and even a manual shortcut would be a second thing the owner must remember, which is the problem, not the fix.

Building Quiosc’s own `DeviceActivityEvent` is the supported equivalent. It is a different budget, and the Limits screen has to say that.

### 4. React Native or Flutter

Rejected. The three extension targets are Swift either way: Device Activity Monitor, Shield Configuration, Shield Action. A cross-platform UI shell would still need a Mac, a paid team, the same entitlements, and the same App Group, and it would add a bridge between the reader and the extensions for no second platform. The owner wants one iPhone. SwiftUI is the smaller build.

### Also rejected, briefly

- **Device Activity Report as the usage UI.** The system can draw it. The app cannot read it. v1 does not need the number. Adding the report extension is a fifth target and a second entitlement conversation, for a display the owner did not ask for.
- **NYT Article Search as the NYT source.** Wrong shape (10 per page, query-driven). Top Stories `home.json` plus RSS matches a paper. RSS alone is enough.
- **Economist `latest` as the only Economist feed.** Overlaps section feeds and dumps a long backlog into Today. A curated section list is the v1 shape.
- **XcodeGen.** Would make `project.pbxproj` less of a merge fight. Not required for one person who creates targets on one Mac. Extra tool, skipped.
- **`openURL` from the shield opens the app.** Tested in September 2026: it does nothing. The supported path, from iOS 26.5, is `openParentalControlsApp`, not a URL.

---

## Security & Privacy Considerations

One owner, one phone, no account, no backend. The threat model is small and concrete.

| Threat | Severity | What we do |
|---|---|---|
| API keys committed or logged | High if it happens, easy to avoid | `Secrets.xcconfig` gitignored. Example file empty. Never log the key. Empty key compiles and falls back to RSS. |
| Subscriber session stolen out of the web view | High if we build it | No cookie export, no token store, no JS message handler that reads the DOM. `WKWebsiteDataStore.default()` stays inside the app. |
| Full text of a paywalled paper cached | High as a copyright and trust failure | Drop rule in the parser. Only the Guardian HTML field `body`, from a section-scoped search with a real key, is stored, and only after the sanitizer. NYT abstracts only. `bodyText` is not stored. |
| Shield bypass presented as impossible | Medium as a product lie | Limits copy says revocation, deletion, and Safari are available. Pause is an honest, capped bypass. |
| Extensions and app writing two stores | Medium, and a known bug | One named store. Writer policy above. |
| App Group readable by a second app the owner installed | Low | The group id is this app’s. Only targets signed with the same team and the entitlement can read it. Tokens in it are opaque, not passwords. |
| Notification text leaking what they were reading | Low | The handoff notification does not name an article. |
| Analytics | n/a | None. No third-party SDK. `os.Logger` only. |

**Authorization scope.** Family Controls `.individual` lets this app shield apps the owner picked and observe thresholds for those tokens. It does not grant a general screen-recording or keylogging capability. Do not ask for anything else. No location, contacts, photos, or tracking usage string.

**Privacy manifest.** `PrivacyInfo.xcprivacy` on the app: `NSPrivacyTracking` false, no collected data types, no tracking domains. Articles stay on device. Required habit on Xcode 16 even for a personal install, and it documents the intent.

**Account and child safety.** Not a child-directed app. `.individual` only. If the device is a managed child, stop and do not try `.child` — that is a different product (parent controlling a child), and it is out of scope.

**Copyright, stated as an implementation constraint.**

- Personal, non-commercial, one user, not distributed.
- NYT RSS terms (https://www.nytimes.com/services/xml/rss/termsconditions.html): the service is for personal, non-commercial use; commercial use needs prior written permission. The grant text is written around displaying headlines and links. Quiosc stores headline, short summary, and link, on one device, and does not republish them on a site. Do not store NYT full text. If the app is ever distributed, stop and re-read the terms before shipping.
- NYT APIs: non-commercial, from the developer FAQ. Same full-text rule.
- Guardian Open Platform developer key: non-commercial, attribution, link back to theguardian.com, article text allowed for that key. The public `test` key is not used. Body text is stored only from that API, rendered without script, and linked to the canonical URL.
- Economist and New Yorker: RSS metadata plus the logged-in site inside the app. Do not store their page HTML.
- Ara: the RSS `description` is the publisher’s syndication of the article. Sanitize it into `araBodyHTML` and show it in the native reader. Do not fetch the article page to add text the feed did not include.
- No archive.is, no 12ft, no cookie pasted from Safari, no reader-mode scrape of the web view.
- Test fixtures are one or two items, enough to parse, not a dumped feed and not a copied article body. Guardian body fixtures are synthetic HTML of a few sentences.

**Secrets on the Windows side.** The design doc and the repo must not contain a key. Register keys on the Mac. The Windows OneDrive copy of `Secrets.xcconfig` should stay the empty file or not exist.

---

## Observability

There is no server, so there is no pager. Observability is what the owner can see on the phone when the shield misbehaves, plus what Console shows while the Mac is attached.

**Loggers.**

```swift
extension Logger {
    static let refresh = Logger(subsystem: "com.miquelmir.quiosc", category: "refresh")
    static let limits = Logger(subsystem: "com.miquelmir.quiosc", category: "limits")
    static let reading = Logger(subsystem: "com.miquelmir.quiosc", category: "reading")
    static let monitor = Logger(subsystem: "com.miquelmir.quiosc.monitor", category: "monitor")
}
```

Log source id, duration, HTTP status, and item count. Do not log titles in a loop at info level (noisy, and it copies headlines into unified logging). Error level logs the source id and the error type. Shield extensions also append to the ring buffer, because unified logging from an extension is easy to miss after the process exits.

**Ring buffer events**, fixed phrases: `monitoring started`, `interval started, shields cleared`, `threshold reached, shields applied`, `pause scheduled`, `pause ended, shields reapplied`, `feature off, shields cleared`, `debug shield applied`, `notification posted`, `notification post failed`, `startMonitoring failed`. Append the system error’s localized description on the failure phrases. Cap 50.

**Limits debug screen** shows, from on-device state only: authorization status, feature flag, latched flag, pauses left today, last handoff time, and the ring buffer, newest first. No chart.

**Refresh screen** (a section under Today’s pull, or the paper’s error banner): per `FeedSource`, last success time and last error. That is the metric. A refresh that takes more than 5 seconds is not an alert; the rows were already on screen. If it becomes routine on Wi-Fi, the per-source timeout or a dead feed is the thing to read.

**Not collected:** crash reporter SaaS, analytics, remote logs. A crash is an Xcode device log the next time the phone is plugged into the Mac.

---

## Rollout Plan

No feature-flag service. One phone. The flags are settings.

1. **Reader first.** Install from Xcode with the shield toggle off and no Family Controls prompt yet. Use Today for a few days. Confirm all five papers and dedupe. Confirm a Guardian or Ara story opens as typeset text, and that a Times or Economist story opens inside Quiosc after one login, without leaving for the Safari app.
2. **Shield in test mode.** Turn the feature on only after authorization, a non-empty picker, and a notification decision. Set the budget high (60 or 90) or, better, use debug force-shield so the test does not depend on the clock. Confirm the shield copy, the single Close button, the notification, and that the tap lands on Today. Confirm Close does not pretend to open the app.
3. **Real budget.** Set 30 minutes, or whatever the owner answered. Leave Settings > Screen Time limits off for those apps, or set them higher than Quiosc.
4. **Rollback.** Toggle the feature off. That stops monitoring and clears the named store. If the app is broken, revoke Screen Time access for Quiosc in Settings. Uninstall also clears the shields.

There is no staged percentage. The “stage” is the owner using the reader before arming the shield.

Background refresh stays best-effort through all stages. Do not treat a missed locked-phone refresh as a rollback trigger.

---

## Risks

| # | Risk | Severity | Mitigation |
|---|---|---|---|
| 1 | Family Controls entitlement missing, or a free team, or a bogus device-activity entitlement key. `requestAuthorization` stays `.notDetermined` or provisioning fails. | High | Paid team. Entitlement exactly `com.apple.developer.family-controls` = true on all four targets. Do not add the fake keys. Development install only; do not block on the distribution form. |
| 2 | Signing or App Group mismatch between app and extensions. Monitor cannot see tokens, or shields write to a store the app does not clear. | High | Same team, same app group id, same `ManagedSettingsStore.Name("quiosc.social")`. One writer policy. Device test in PR 5 before PR 6. |
| 3 | On iOS before 26.5 the handoff depends on a notification tap. They can miss it, deny permission, dismiss it, or `add` can be rejected. On 26.5 the button can still be ignored. | Medium on 26.5, high before it | Primary button returns `openParentalControlsApp` where that case exists. Keep the notification and the Home Screen line for older systems. Do not move the post to the monitor and do not call `openURL`. |
| 4 | Publishers change or kill RSS. | Medium | Per-source errors. Minimum catalog is the five URLs fetched on 2026-11-01. Re-GET at build. A dead feed does not blank the others. Keys are optional upgrades. |
| 5 | A paywalled site refuses the in-app web view or covers the article with an “open our app” wall. | Medium | The owner is logged in inside Quiosc. Do not spoof the user agent or inject cookies. If that site still refuses, the only fallback is an in-app Safari sheet for that URL. Some articles may keep their website chrome. That is a residual limit, not a reason to scrape the page. |
| 6 | OneDrive corrupts the Xcode project or locks files mid-build. | Medium | `.gitignore` user state and secrets. DerivedData stays in the default Mac location. Do not edit the project on both machines at once. Always Keep on This Device. Quit Xcode before switching machines. Git history for `pbxproj`, commits from one machine. |
| 7 | Building on Windows cannot verify the app. A Swift file can look done and not compile, and Family Controls cannot be tried here at all. | High | PRs 1–4 compile on a Mac before they are called done. PRs 5–7 are not done until a physical iPhone shows the behavior. This design’s machine is not that phone. |
| 8 | The owner revokes Screen Time access, or expects the block to be unbypassable. | Medium | Say it in the UI. Recovery steps on the debug screen. Pause is capped and visible. App Review does not apply (no submission), and it is not the safety net. Revocation is. |
| 9 | Someone later scrapes a logged-in Times, Economist, or New Yorker page into a stored body. | High if the scope creeps | No JS bridge. Code review on PR 2 and PR 4: `araBodyHTML` comes only from Ara’s RSS `description`, `guardianBodyHTML` only from the Open Platform `body` field. No other body column. |
| 10 | Shield Configuration never runs because its deployment target is newer than the phone, or the principal class string does not match. | Medium | All targets iOS 17.0. Class name matches the plist `NSExtensionPrincipalClass`. If the shield is the system default, check the extension ran at all before restyling it. |
| 11 | Pause across midnight re-applies a shield on a new day. | Low | `intervalDidEnd` for `.pause` no-ops if the day stamp changed. `intervalDidStart` for `.daily` is what clears the new day. |
| 12 | Someone “fixes” pre-17.4 usage by raising the deployment target or adding a second counter. | Low | The flag arrived in iOS 17.4, and the older initializer already counted activity from earlier in the interval. Pass `true` on 17.4+. Leave the deployment target at iOS 17.0. |

---

## Resolved decisions

The owner answered these on 2026-11-02. They are no longer open. Do not reopen them during implementation.

1. **Mac and paid Apple Developer Program membership.** Confirmed. Build the reader and the shield. Install from Xcode onto the owner’s iPhone. Do not submit to TestFlight or the App Store.
2. **Name and language.** The app is Quiosc. The interface and the shield are English. Articles stay in the publication’s language. Ara stays Catalan. No Catalan UI in v1, and no language toggle.
3. **Sections.** The catalog in [Feed catalog](#feed-catalog). Economist is Leaders, plus Briefing, Finance, and Europe only if those feeds contain articles from that section. The world this week is not in the list. New Yorker stays on `/feed/everything` and hides categories containing `Podcast`, `Cartoon`, `Humor`, `The New Yorker Festival`, or `Video Dept.`, plus gift guides. NYT is Home plus World and Opinion. Guardian is international plus world, UK, US, and comment; a key adds one search per section id, not one search of the whole paper. Ara is latest, international, politics, economy, opinion, and culture. A starting-point URL that fails its check is dropped, not replaced with a guess.
4. **Budget.** One shared pool. Hitting it shields every picked app. The control defaults to 30 minutes, stepper 5 to 180, step 5. Per-app mode stays in Limits, off, for later use. It is not the product.
5. **Pause.** Yes. 15 minutes, at most 2 per local day. The shield comes back after, and the day’s budget does not reset.
6. **Guardian body.** In v1, behind a developer key. RSS standfirst when there is no key or the call fails. Do not generalize that reader to the other four papers.

---

## Key Decisions

- **Native SwiftUI, not a web app.** Screen Time shields are extension-only. A PWA or a Windows-hosted site cannot apply them. React Native or Flutter would still need these Swift targets and a Mac, so they add a bridge and remove nothing.
- **This app owns the limit rather than reading Apple’s.** Third parties cannot see Settings > Screen Time limits or replace Apple’s dialog. Quiosc runs its own `DeviceActivitySchedule` and `DeviceActivityEvent`. The owner turns the matching Settings limits off, or sets them higher, so the two dialogs do not stack.
- **On iOS 26.5 and later, the shield button opens Quiosc.** The response is `ShieldActionResponse.openParentalControlsApp`. The extension sets an App Group flag first, and the app selects Today when it sees that flag. `openURL` from the shield still does not work. Below iOS 26.5 the button only closes, and the notification tap remains the handoff.
- **RSS first, Guardian and NYT keys optional.** All five papers render with zero keys. A Guardian developer key adds a native body under their terms. An NYT key adds Top Stories metadata, not a body. Empty keys compile.
- **No paywall bypass.** The Times, the Economist, and the New Yorker are read as their own logged-in page inside the app, because they do not supply the article body. Guardian and Ara are typeset from text those publishers already hand out (the Open Platform, and Ara’s RSS). No scraping, no cookie injection, no archive sites. The Safari app is not the reading path.
- **On-device SwiftData.** One user, about 50–200 new items a day, 14 days, well under 30 MB of text. No account and no sync service. Limit tokens live in the App Group, not in SwiftData, because the monitor is another process.
- **The project lives under `_Fun/Quiosc`.** That is the sync location the owner asked for. It is not a reason to copy the other `_Fun` projects, and it is not a place for DerivedData or `xcuserdata`. The owner confirmed on 2026-11-02 that a Mac and a paid Apple Developer account are available. That is what builds and installs it.
- **English interface.** Confirmed 2026-11-02. Tabs, empty states, Limits, notifications, and the shield are English. No Catalan UI and no language toggle in v1. Article text is not translated.

---

## PR Plan

Ordered. Each PR is reviewable on its own. None of them is done until a Mac has compiled it. This Windows tree is not that check.

PRs 1–4 can have their Swift *edited* on Windows after the Mac has created the files and the `pbxproj` references. They cannot be compiled here. Adding a file is a Mac edit. PRs 5–7 require a physical iPhone and the paid team. The simulator is not an acceptance device for anything under Family Controls.

Do not add polish PRs. The two promises are: read these five papers, and get sent there when the social limit hits.

### PR 1 — Project skeleton, app group, URL scheme, models, empty navigation

- **Depends on:** a Mac, Xcode 16, the decision to use the bundle-id prefix. Does not need Family Controls to compile. Add the capability anyway so later PRs do not restructure signing, but do not call `requestAuthorization` yet.
- **Files / components:** `Quiosc.xcodeproj`; app target; `Shared/` with App Group constants only; `Config/Shared.xcconfig` with `GUARDIAN_API_KEY=` and `NYT_API_KEY=` before `#include? "Secrets.xcconfig"`; `Secrets.xcconfig.example`; `Local.xcconfig` gitignored; `.gitignore` as specified; `Article` and `FeedSource` SwiftData models; `TabView` with Today, Papers, Saved, Limits as empty views; URL scheme `quiosc` routed to Today; `PrivacyInfo.xcprivacy`; English String Catalog for the tab names and the other chrome strings. No Catalan catalog in v1; os.Logger stubs. The key reader treats a value that still contains `$` as no key.
- **Not in this PR:** network, extensions, entitlements beyond the app group (Family Controls capability may be toggled on the app id if it does not block a free-team compile — if it does, leave the capability to PR 5 and say so in the PR text).
- **Done when:** Mac builds and launches the four empty tabs in the Simulator. `quiosc://today` selects Today. Windows cannot verify this.

### PR 2 — RSS client, parser, fixtures, per-source and combined queries

- **Depends on:** PR 1.
- **Files / components:** `ArticleSource`, `ArticleDraft`, `RSSArticleSource`, `XMLParser` mapping, canonical URL function, standfirst cap, Ara `<subtitle>` plus sanitized `description` stored as `araBodyHTML`, `content:encoded` ignored, New Yorker hide list (`Podcast`, `Cartoon`, `Humor`, `The New Yorker Festival`, `Video Dept.`, and `Gift Guide` on category or title), `RefreshCoordinator` with per-source isolation, SwiftData upsert, 14-day prune, `FeedSource` seed. Economist seed is Leaders, plus Briefing, Finance, and Europe only when a build-day GET shows articles from that section. No `the-world-this-week` row and no guessed replacement. Re-GET `/feed/everything` and record categories that are not magazine reporting, criticism, fiction, or poems before locking the hide list. Do not leave `/feed/everything` for a narrower URL unless that GET is the magazine. Unit tests with tiny fixtures (one or two items each, no full articles), including one New Yorker item that must be hidden and one fiction item that must stay. Today and Papers lists bound to `@Query` with a source badge. No keys.
- **Done when:** Mac tests pass. On a phone or simulator with network, all five confirmed feeds produce rows, one failed fixture feed does not clear the others, and a second refresh does not duplicate URLs. A fixture shaped like The world this week (a cartoon, a cover newsletter, an item titled only “Politics”) is not seeded. Windows cannot compile the tests.

### PR 3 — Guardian and NYT adapters, secrets, RSS fallback

- **Depends on:** PR 2.
- **Files / components:** `GuardianAPISource`, `NYTTopStoriesSource`, the `$`-aware key check, one Guardian search per enabled section id (`world`, `uk-news`, `us-news`, `commentisfree`) with `show-fields` including `body` and not `bodyText`, tag strip on `headline` / `trailText` / `byline` before the standfirst cap, serialized calls, `persist` that inserts Guardian API drafts only from those section responses. No unfiltered `order-by=newest` search. International stays RSS. Merge rules that do not blank `guardianBodyHTML`. Tests with canned JSON: an HTML `body` that survives the sanitizer, a `bodyText` field that is ignored, a sport URL from a fixture payload that is not inserted, a synthetic NYT abstract. No real keys in git.
- **Done when:** A missing secrets file and a plist value of `$(GUARDIAN_API_KEY)` both leave the adapters off and RSS on screen. A real key filled only on the Mac (not committed) stores `body` for the enabled sections and does not add the rest of the paper. A forced HTTP failure leaves RSS rows in place.

### PR 4 — Reading UI

- **Depends on:** PR 2. Guardian native branch depends on PR 3’s field but degrades if the body is nil.
- **Files / components:** row (unread, saved, pull to refresh, foreground refresh, best-effort `BGAppRefreshTask`), native reader with the sanitizer and JavaScript off for `guardianBodyHTML` and `araBodyHTML`, `PublisherWebView` on `WKWebsiteDataStore.default()` for the Times, the Economist, and the New Yorker, `SFSafariViewController` only when an embedded page refuses to load, read and saved mutations, Saved tab. No `UIApplication.shared.open` of the article URL.
- **Done when:** Mac Simulator shows the list and the native reader on a Guardian fixture whose `body` contains `p` tags, and on an Ara fixture taken from an RSS `description`. A plain-text fixture is not used as the body. An empty sanitizer result falls through to the web view. Device check, when a phone is available: log into one paywalled paper inside Quiosc, kill the app, open another story from that paper, and confirm it is still logged in and the Safari app never came forward. No cookie export and no JavaScript extraction of the page in the diff.

### PR 5 — Family Controls authorization, picker, limit settings, App Group persistence

- **Depends on:** PR 1. Independent of PRs 2–4 and can be reviewed in parallel after PR 1, but the product is easier to test if Today already has papers. **Requires a physical iPhone and a paid team.**
- **Files / components:** `requestAuthorization(for: .individual)`, `FamilyActivityPicker`, `Label(token)` for the selection, `LimitSettings` in the App Group, shared vs per-app controls, minute stepper default 30, the static copy about Settings limits and about Safari, feature toggle default off. No `startMonitoring` yet, or monitoring started but with no expectation of a shield until PR 6 — prefer **no schedule in this PR** so the review is “picker result survives relaunch and is readable from a tiny shared decoder test,” not “did the threshold fire.”
- **Done when:** On device, the system picker returns, the app relaunches, and the selection still displays as system labels. Tokens are not logged. Simulator is not acceptance.

### PR 6 — Device Activity Monitor

- **Depends on:** PR 5. **Device only.**
- **Files / components:** QuioscMonitor target, correct extension point and principal class, Family Controls and App Group entitlements, no fake entitlement keys, daily schedule, shared-budget event that shields the whole selection, per-app events named by SHA-256 digest of the encoded token (not by `Set` order), category event still `.sharedBudget` with an empty application set, `includesPastActivity: true` only on iOS 17.4+, `intervalDidStart` clears the latched set, `eventDidReachThreshold` applies only the latched set for that event, `SocialShield` named store, debug force-shield and debug clear in the app using that same store, debug caption that does not promise a midnight clear unless monitoring is running, ring buffer, Limits copy for both modes, Limits debug list.
- **Done when:** Debug force-shield puts up a shield on a picked app (system appearance is acceptable until PR 7) and the caption matches the recovery steps. A unit test with two digests shows a per-app event latches only that token. A log line appears in Limits. `intervalDidStart` can be checked by a short-lived debug schedule if the owner does not want to wait until midnight; do not leave a one-minute schedule in the shipping path. The real daily schedule is the one specified. No news fetch in the extension. Do not raise the deployment target for `includesPastActivity`.

### PR 7 — Shield copy, handoff notification, manual pause

- **Depends on:** PR 6. **Device only.**
- **Files / components:** Shield Configuration and Shield Action targets. Configuration overrides `configuration(shielding application: Application)`, the `in category: ActivityCategory` variant, `configuration(shielding webDomain: WebDomain)`, and its category variant. Each calls `scheduleIfNeeded()` and returns the same copy without waiting on `add`. Shield Action stays on the token overloads. On iOS 26.5 and later the primary button sets the open-Today flag and returns `.openParentalControlsApp`. Earlier systems return `.close` and the button is labeled Close. No `openURL`. Notification permission requested by the main app. `quiosc://today` routed through the same `showToday()` as `onOpenURL`. Pause schedule and cap reapply the latched set only. Feature-off path rechecked.
- **Done when:** Force-shield, open the social app, see the Quiosc copy on an application shield and on a category shield. The ring buffer shows `notification posted` or `notification post failed`, not merely “a banner might have been missed.” If `add` succeeded, tap the notification and land on Today. Close on the shield does not open the app. Second open inside 30 minutes does not submit a second notification. If `add` cannot be submitted, the subtitle is still the whole handoff and the post has not moved to the monitor. Pause clears the shield and a 15-minute schedule puts the latched set back. Denying notification permission still leaves a usable subtitle. This PR is the second half of the product promise.

### PR 8 — Bookmark from the list, and resume mid-story

- **Depends on:** PR 4. The Saved tab and `isSaved` already exist. This PR does not invent a second save system.
- **Files / components:** a bookmark control on the Today and Papers row, without opening the story. Swipe or a small mark, same `isSaved` flag. Saved rows are already exempt from the 14-day prune. `ReadingPlace` on `Article`: for a native body, the index of the topmost paragraph; for a web page or web archive, the scroll fraction from 0 to 1. Write it when leaving the story and, debounced, while scrolling. Restore after the text or page has laid out. A web restore that lands in the wrong place is acceptable. Do not scrape the page to find a sentence.
- **Done when:** Bookmark a headline from Today, kill the app, and find it under Saved. Open a long Guardian fixture, scroll, leave, come back to the same paragraph. Open a web fixture, scroll, leave, come back near the same fraction.

### PR 9 — Overnight refresh and cache

- **Depends on:** PR 2, and on PR 4’s prefetch for the page archives. **Device only** for the archive half.
- **Files / components:** `BGProcessingTask` identifier `com.miquelmir.quiosc.overnight`, `requiresNetworkConnectivity = true`, `requiresExternalPower = true`. Reschedule at the end of each run and whenever the app goes to the background. The task uses the same `RefreshCoordinator` as a foreground refresh, then continues the existing prefetch queue. Stop when the task’s expiration handler fires. Do not use `BGAppRefreshTask` for this. Do not promise a clock time.
- **Status (2026-12-01, owner request “pull papers in the background”):** built. `BackgroundRefresh.registerOvernight()` in the app delegate; the task refreshes with `refreshAll(thenPrefetch: false)`, then runs `ArchivePrefetcher.run(inBackground: true)`, which keeps every prefetch rule but the app-in-front one and stops on cancellation; the expiration handler cancels and abandons the page being loaded. `RefreshCoordinator.current` and `ArchivePrefetcher.current` are strong, so a launch with no screen still has them. Settings › Reading offline shows when a background job last ran.
- **Done when:** With the phone plugged in and on Wi-Fi, a simulated processing task refreshes the five feeds and stores any new Guardian or Ara bodies without the app in front. Page archives advance by at least one URL when a login exists, and stop cleanly if the task expires. A night where iOS never launches the task leaves yesterday’s cache in place.

### PR 10 — Three stories on the shield

- **Depends on:** PR 7 and PR 9. **Device only. iOS 26.5.**
- **Files / components:** the main app writes `ShieldTeaser.json` into the App Group at the end of every refresh: up to three unread Today items, each a headline, a standfirst clipped to fit a menu line, and a canonical URL. The shield extension only reads that file. It does not fetch and it does not open SwiftData. On iOS 26.4 and later the secondary button is “Three stories” and `secondaryButtonSubmenuItems` is those three strings, one to three items. Tapping an item handles `firstSecondarySubmenuItemPressed`, `secondSecondarySubmenuItemPressed`, or `thirdSecondarySubmenuItemPressed`, writes that URL into the App Group, and on iOS 26.5 returns `.openParentalControlsApp`. The app opens that story, not only Today. Below iOS 26.4 there is no submenu. The three lines may be copied into the subtitle as text, and they are not tappable.
- **Done when:** On a phone running iOS 26.5, the shield’s secondary button offers three real headlines from the last refresh. Tapping the second one opens that story in Quiosc. The extension made no network call. On an older system the button is absent and the shield from PR 7 still works.

---

## Later features

These three are after the reader and the shield. They do not change the first seven PRs.

### Three headlines on the shield

A shield is not a screen Quiosc draws. It is a system card: a title, a subtitle, and at most two buttons. There is no scrolling list and no row you can lay out yourself.

On iOS 26.4 and later the secondary button can open a submenu of one, two, or three strings. On iOS 26.5 and later, choosing one of those strings can open Quiosc, which is the same `openParentalControlsApp` response the primary button uses. The extension writes the chosen URL into the App Group first, because the response cannot carry a link. Quiosc then opens that story.

That is the whole of what a tap on a specific headline can be. It cannot be five stories, and the first sentence survives only if it fits in that menu string. Each string is the source, the headline, and the standfirst, cut at about 140 characters. “Relevant” means the three newest unread items in Today. There is no ranking model. The shield reads a file the app wrote. It does not learn the headlines by fetching.

Below iOS 26.4 the submenu does not exist. The same three lines can be shown in the subtitle as plain text. They are not buttons.

### Overnight cache

Headlines, Guardian bodies, and Ara bodies can be fetched with `URLSession` while the phone is asleep, locked, on Wi-Fi, and charging. That is a `BGProcessingTask`. Apple’s own guidance is that these run about overnight, not at a time the app picks, and not at all if the phone is not plugged in or if Quiosc has not been opened for a long time. The next morning the list and the Guardian and Ara stories are already there when the task ran.

The logged-in pages are the weak half. Saving one means a web view has to load the site and run its scripts. A background task lasts a few minutes and can be killed. The overnight task may finish one or a few of those archives and then stop. The rest wait until Quiosc is opened. The task must not be described as “every story is cached by 7am.”

`BGAppRefreshTask` stays the short, unreliable refresh. It is not this job.

### Bookmarks

Already in the model. `isSaved` keeps a story past the 14-day prune, and the Saved tab lists them. What is missing, and what the late PR adds, is marking a headline from the list without opening it. There is no second library and no tags.

### Resume mid-story

Possible, and local. A native Guardian or Ara story remembers the paragraph that was at the top. A web page or a saved web archive remembers how far down the scroll was, as a fraction of the page, because the page’s layout changes and a pixel offset would miss. Both are written when you leave and restored when you come back. A saved story keeps that place. An unsaved story keeps it until the 14-day prune. The web view does not search the page for the sentence you were on.

## References

- Guardian Open Platform access and developer-tier quota (1 call/second, 500 calls/day, non-commercial, article text): https://open-platform.theguardian.com/access/
- Guardian content search and the field table (`body` is HTML; `headline`, `trailText`, and `byline` are HTML): https://open-platform.theguardian.com/documentation/search and https://content.guardianapis.com/search
- `includesPastActivity` behavior change in iOS 17.4: https://developer.apple.com/forums/thread/745675
- `ShieldConfigurationDataSource` overrides (`Application`, `WebDomain`, not tokens): https://developer.apple.com/documentation/managedsettingsui/shieldconfigurationdatasource
- NYT developer FAQ, including rate limits (500/day, 5/minute) and non-commercial use: https://developer.nytimes.com/faq
- NYT Top Stories: https://developer.nytimes.com/docs/top-stories-product/1/overview
- NYT RSS terms (personal, non-commercial; commercial needs permission): https://www.nytimes.com/services/xml/rss/termsconditions.html
- Family Controls capability, entitlement `com.apple.developer.family-controls`: https://developer.apple.com/documentation/xcode/configuring-family-controls
- Managed Settings UI, `ShieldConfiguration`: https://developer.apple.com/documentation/managedsettingsui/shieldconfiguration
- Apple DTS, Device Activity Monitor extension point `com.apple.deviceactivity.monitor-extension`: https://developer.apple.com/forums/thread/819904 and https://developer.apple.com/forums/thread/829363
- Apple DTS, Shield Action extension point `com.apple.ManagedSettings.shield-action-service`: https://developer.apple.com/forums/thread/814945
- Shield Configuration extension point `com.apple.ManagedSettingsUI.shield-configuration-service`, as shipped in the Xcode template and in extension plists (for example https://developer.apple.com/forums/thread/725168)
- Feeds fetched while writing this plan, 2026-11-01: `https://www.theguardian.com/international/rss`, `https://rss.nytimes.com/services/xml/rss/nyt/HomePage.xml`, `https://www.newyorker.com/feed/everything`, `https://www.economist.com/leaders/rss.xml`, `https://www.ara.cat/rss.html`, `https://www.ara.cat/rss/latest/`
