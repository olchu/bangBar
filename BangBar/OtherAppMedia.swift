import AppKit

/// Now Playing info for an app other than the players: the playing browser tab when it can be found,
/// otherwise the app's name and icon.
final class OtherAppMedia {
    private static let fastRefreshInterval: TimeInterval = 5
    private static let visibleRefreshInterval: TimeInterval = 15
    /// Each refresh launches osascript and makes the browser walk all its tabs, so a closed panel refreshes rarely.
    private static let hiddenRefreshInterval: TimeInterval = 60
    /// Autoplay moves on soon after a page change, so refreshes slow down only once the page has settled.
    private static let settleTime: TimeInterval = 30
    private static let cacheLimit = 8
    /// A check is two modification dates unless something changed, so it can follow track changes closely.
    private static let yandexMusicRefreshInterval: TimeInterval = 1
    private static let yandexMusicMissRetry: TimeInterval = 30

    /// Called when a refresh changes `info`; `track(_:)` does not call it because its caller reads `info` right after.
    var onChange: (() -> Void)?

    /// Whether the panel shows the page; opening it brings a slow pending refresh forward to when the visible
    /// cadence would have run it, at once if that has passed.
    var isVisible = false {
        didSet {
            guard isVisible, !oldValue, let timer, timer.isValid, let source else { return }
            let due = max(0, refreshInterval(for: source) - Date().timeIntervalSince(lastRefreshAt))
            guard timer.fireDate.timeIntervalSinceNow > due else { return }
            timer.invalidate()
            scheduleRefresh(source, after: due)
        }
    }

    func info(isPlaying: Bool) -> NowPlayingInfo? {
        guard let app else { return nil }
        return NowPlayingInfo(
            title: page.map(\.title).flatMap { $0.isEmpty ? nil : $0 } ?? app.name,
            artist: page.map(\.subtitle).flatMap { $0.isEmpty ? nil : $0 } ?? (isPlaying ? "Playing audio" : "Paused"),
            isPlaying: isPlaying,
            artwork: page?.artwork ?? icon
        )
    }

    private enum Source {
        case browser(Browser)
        case yandexMusic

        init?(bundleIdentifier: String) {
            if let browser = Browser(bundleIdentifier: bundleIdentifier) {
                self = .browser(browser)
            } else if bundleIdentifier == YandexMusicArtwork.bundleIdentifier {
                self = .yandexMusic
            } else {
                return nil
            }
        }
    }

    private var app: AudioApp?
    private var source: Source?
    private let yandexMusicTracker = YandexMusicTracker()
    private var icon: NSImage?
    private var page: WebMedia?
    private var pageChangedAt = Date.distantPast
    private var lastRefreshAt = Date.distantPast
    private var timer: Timer?
    private var refreshTask: Task<Void, Never>?
    /// Lookups by media key, so a refresh of the same page or a return to it costs no network request.
    private var cache: [String: WebMedia] = [:]
    private var cacheOrder: [String] = []
    private var yandexMusicMiss: (albumID: String, at: Date)?

    func track(_ app: AudioApp?) {
        // Another helper process of the same app taking over the audio is still the same page.
        let isSameApp = app?.bundleIdentifier == self.app?.bundleIdentifier
            && app?.processIdentifier == self.app?.processIdentifier
        self.app = app
        guard !isSameApp else { return }

        timer?.invalidate()
        timer = nil
        refreshTask?.cancel()
        refreshTask = nil
        page = nil
        icon = app.flatMap { NSRunningApplication(processIdentifier: $0.processIdentifier)?.icon }
        source = app.flatMap { Source(bundleIdentifier: $0.bundleIdentifier) }
        guard let source else { return }
        refresh(source)
    }

    private func refresh(_ source: Source) {
        refreshTask = Task { [weak self] in
            guard let self else { return }
            let page: WebMedia?
            switch source {
            case .browser(let browser):
                let tab = await Task.detached(priority: .utility) { browser.playingTab() }.value
                guard !Task.isCancelled else { return }
                page = await self.page(for: tab)
            case .yandexMusic:
                page = await yandexMusicPage()
            }
            guard !Task.isCancelled else { return }
            if self.page != page {
                self.page = page
                pageChangedAt = Date()
                onChange?()
            }
            lastRefreshAt = Date()
            scheduleRefresh(source, after: refreshInterval(for: source))
        }
    }

    private func refreshInterval(for source: Source) -> TimeInterval {
        switch source {
        case .browser:
            let isSettled = Date().timeIntervalSince(pageChangedAt) > Self.settleTime
            guard isSettled else { return Self.fastRefreshInterval }
            return isVisible ? Self.visibleRefreshInterval : Self.hiddenRefreshInterval
        case .yandexMusic:
            return Self.yandexMusicRefreshInterval
        }
    }

    private func scheduleRefresh(_ source: Source, after interval: TimeInterval) {
        let timer = Timer(timeInterval: interval, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh(source) }
        }
        timer.tolerance = 1
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func page(for tab: BrowserTab?) async -> WebMedia? {
        guard let tab else { return nil }
        let key = WebMediaLookup.key(for: tab.url)
        if let cached = cachedPage(key) { return cached }

        let info = await WebMediaLookup.info(for: tab)
        let page = WebMedia(
            title: info.title,
            subtitle: info.subtitle,
            artwork: info.image.map { NSImage(cgImage: $0, size: .zero) }
        )
        // Other tabs cost no request and their titles change; a cancelled lookup returns its fallback, not the media.
        guard WebMediaLookup.isMediaPage(tab.url), !Task.isCancelled else { return page }
        storePage(page, for: key)
        return page
    }

    /// The current album's cover; the title stays the app's, because Yandex Music keeps no track names on disk.
    /// An unreadable play log keeps the last cover; an album whose cover is not cached yet shows the app icon,
    /// and its lookup is retried only after `yandexMusicMissRetry`, since each one scans the app's HTTP cache.
    private func yandexMusicPage() async -> WebMedia? {
        let tracker = yandexMusicTracker
        guard let albumID = await Task.detached(priority: .utility, operation: { tracker.currentAlbumID() }).value
        else { return page }
        let key = "yandex-music:\(albumID)"
        if let cached = cachedPage(key) { return cached }
        if let miss = yandexMusicMiss, miss.albumID == albumID, Date().timeIntervalSince(miss.at) < Self.yandexMusicMissRetry {
            return nil
        }
        let image = await YandexMusicArtwork.cover(albumID: albumID)
        guard !Task.isCancelled else { return nil }
        guard let image else {
            yandexMusicMiss = (albumID, Date())
            return nil
        }
        let page = WebMedia(title: "", subtitle: "", artwork: NSImage(cgImage: image, size: .zero))
        storePage(page, for: key)
        return page
    }

    private func cachedPage(_ key: String) -> WebMedia? {
        guard let cached = cache[key] else { return nil }
        cacheOrder.removeAll { $0 == key }
        cacheOrder.append(key)
        return cached
    }

    private func storePage(_ page: WebMedia, for key: String) {
        if cacheOrder.count >= Self.cacheLimit {
            cache[cacheOrder.removeFirst()] = nil
        }
        cache[key] = page
        cacheOrder.append(key)
    }
}

private struct WebMedia: Equatable {
    let title: String
    let subtitle: String
    let artwork: NSImage?
}

nonisolated struct BrowserTab: Sendable {
    let url: URL
    let title: String
}

private nonisolated struct Browser: Sendable {
    let bundleIdentifier: String
    let frontTab: String
    let titleProperty: String

    init?(bundleIdentifier: String) {
        switch bundleIdentifier {
        case "com.apple.Safari", "com.apple.SafariTechnologyPreview":
            (frontTab, titleProperty) = ("current tab", "name")
        case "com.google.Chrome", "com.google.Chrome.beta", "com.google.Chrome.dev", "com.google.Chrome.canary",
             "com.brave.Browser", "com.microsoft.edgemac", "company.thebrowser.Browser", "com.vivaldi.Vivaldi",
             "ru.yandex.desktop.yandex-browser", "org.chromium.Chromium":
            (frontTab, titleProperty) = ("active tab", "title")
        default:
            return nil
        }
        self.bundleIdentifier = bundleIdentifier
    }

    /// Bulk property reads cost three Apple Events however many tabs are open; lists of lists flatten
    /// into one line per tab. Returns the front tab URL, all tab URLs and all tab titles, separated by RS.
    private var tabsScript: String {
        """
        if application id "\(bundleIdentifier)" is not running then return ""
        set AppleScript's text item delimiters to linefeed
        tell application id "\(bundleIdentifier)"
            set frontURL to ""
            try
                set frontURL to (URL of \(frontTab) of front window) as text
            end try
            set tabURLs to ""
            set tabTitles to ""
            try
                set tabURLs to (URL of every tab of every window) as text
                set tabTitles to (\(titleProperty) of every tab of every window) as text
            end try
        end tell
        return frontURL & character id 30 & tabURLs & character id 30 & tabTitles
        """
    }

    /// Blocks on osascript; call off the main thread.
    func playingTab() -> BrowserTab? {
        guard let output = AppleScriptRunner.output(of: tabsScript) else { return nil }
        let sections = output.components(separatedBy: "\u{1E}")
        guard sections.count == 3 else { return nil }
        let frontURL = URL(string: sections[0])
        let urls = sections[1].components(separatedBy: "\n")
        var titles = sections[2].components(separatedBy: "\n")
        // A title with a line break would shift every later title, so titles are dropped rather than mismatched.
        if titles.count != urls.count {
            titles = Array(repeating: "", count: urls.count)
        }
        let tabs = zip(urls, titles).compactMap { url, title -> BrowserTab? in
            guard let url = URL(string: url), url.scheme?.hasPrefix("http") == true else { return nil }
            return BrowserTab(url: url, title: title)
        }
        // A media page is the likely source; among several, the front tab, which the user usually just started.
        let mediaTabs = tabs.filter { WebMediaLookup.isMediaPage($0.url) }
        return mediaTabs.first { $0.url == frontURL } ?? mediaTabs.first ?? tabs.first { $0.url == frontURL }
    }
}

nonisolated struct WebMediaInfo: Sendable {
    let title: String
    let subtitle: String
    let image: CGImage?
}

/// Public page metadata: oEmbed where a site offers it without a key, otherwise the page's Open Graph tags.
nonisolated enum WebMediaLookup {
    /// Ephemeral and uncached: no cookies are sent, and responses are not kept twice next to `OtherAppMedia`'s cache.
    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 6
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.httpAdditionalHeaders = [
            "User-Agent": "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15"
        ]
        return URLSession(configuration: configuration)
    }()

    private static let pageByteLimit = 512 * 1024
    private static let headCheckInterval = 16 * 1024

    private static let youtubeOEmbed = "https://www.youtube.com/oembed?format=json&url="
    private static let oEmbedEndpoints = [
        "vimeo.com": "https://vimeo.com/api/oembed.json?url=",
        "soundcloud.com": "https://soundcloud.com/oembed?format=json&url=",
        "open.spotify.com": "https://open.spotify.com/oembed?url=",
        "dailymotion.com": "https://www.dailymotion.com/services/oembed?format=json&url="
    ]
    /// Media sites without oEmbed; their Open Graph tags describe the media.
    private static let openGraphMediaHosts = [
        "twitch.tv", "music.apple.com", "bandcamp.com", "deezer.com", "tidal.com", "music.yandex.ru",
        "music.yandex.com", "rutube.ru", "netflix.com", "kinopoisk.ru", "primevideo.com", "disneyplus.com", "tv.apple.com"
    ]
    private static let mediaHosts = openGraphMediaHosts + oEmbedEndpoints.keys

    static func isMediaPage(_ url: URL) -> Bool {
        youtubeVideoID(in: url) != nil || mediaHosts.contains { host(of: url, matches: $0) }
    }

    /// Identifies the media rather than the URL, so a timestamp or playlist parameter does not trigger a new lookup.
    static func key(for url: URL) -> String {
        if let id = youtubeVideoID(in: url) { return "youtube:\(id)" }
        var components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        components?.fragment = nil
        return components?.string ?? url.absoluteString
    }

    /// Only media pages are looked up; for any other tab the title and site name are already known.
    @concurrent
    static func info(for tab: BrowserTab) async -> WebMediaInfo {
        let fallback = WebMediaInfo(title: tab.title, subtitle: siteName(of: tab.url), image: nil)
        guard isMediaPage(tab.url) else { return fallback }

        let found: (title: String?, subtitle: String?, imageURL: URL?)?
        if let id = youtubeVideoID(in: tab.url) {
            let oEmbed = await oEmbed(youtubeOEmbed, for: "https://www.youtube.com/watch?v=\(id)")
            // mqdefault is 16:9 without the letterbox bars of hqdefault.
            found = (oEmbed?.title, oEmbed?.authorName ?? "YouTube", URL(string: "https://i.ytimg.com/vi/\(id)/mqdefault.jpg"))
        } else if let endpoint = oEmbedEndpoints.first(where: { host(of: tab.url, matches: $0.key) })?.value,
                  let oEmbed = await oEmbed(endpoint, for: tab.url.absoluteString) {
            found = (oEmbed.title, oEmbed.authorName, oEmbed.thumbnailUrl)
        } else if let tags = await openGraphTags(of: tab.url) {
            let image = tags["og:image"] ?? tags["og:image:url"] ?? tags["twitter:image"]
            found = (
                tags["og:title"] ?? tags["twitter:title"],
                tags["og:site_name"],
                image.flatMap { URL(string: $0, relativeTo: tab.url)?.absoluteURL }
            )
        } else {
            found = nil
        }
        guard let found else { return fallback }

        var image: CGImage?
        if let imageURL = found.imageURL {
            image = await thumbnail(at: imageURL)
        }
        return WebMediaInfo(title: found.title ?? fallback.title, subtitle: found.subtitle ?? fallback.subtitle, image: image)
    }

    private static func youtubeVideoID(in url: URL) -> String? {
        guard let host = url.host?.lowercased() else { return nil }
        let path = url.pathComponents.filter { $0 != "/" }
        if host == "youtu.be" { return path.first }
        guard host == "youtube.com" || host.hasSuffix(".youtube.com") else { return nil }
        if path.first == "watch" {
            return URLComponents(url: url, resolvingAgainstBaseURL: false)?
                .queryItems?.first { $0.name == "v" }?.value
        }
        if path.count >= 2, ["shorts", "live", "embed"].contains(path[0]) { return path[1] }
        return nil
    }

    private static func host(of url: URL, matches domain: String) -> Bool {
        guard let host = url.host?.lowercased() else { return false }
        return host == domain || host.hasSuffix(".\(domain)")
    }

    private static func siteName(of url: URL) -> String {
        let host = url.host ?? ""
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }

    private struct OEmbed: Decodable {
        let title: String?
        let authorName: String?
        let thumbnailUrl: URL?
    }

    private static func oEmbed(_ endpoint: String, for pageURL: String) async -> OEmbed? {
        guard let encoded = pageURL.addingPercentEncoding(withAllowedCharacters: .alphanumerics),
              let url = URL(string: endpoint + encoded),
              let (data, response) = try? await session.data(from: url),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return try? decoder.decode(OEmbed.self, from: data)
    }

    /// Reads only up to `</head>`, where Open Graph tags live.
    private static func openGraphTags(of url: URL) async -> [String: String]? {
        var request = URLRequest(url: url)
        request.setValue("text/html", forHTTPHeaderField: "Accept")
        guard let (bytes, response) = try? await session.bytes(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        let headEnds = [Data("</head>".utf8), Data("</HEAD>".utf8)]
        var data = Data()
        data.reserveCapacity(pageByteLimit)
        do {
            for try await byte in bytes {
                data.append(byte)
                guard data.count % headCheckInterval == 0 else { continue }
                let recent = max(data.count - headCheckInterval - headEnds[0].count, 0)..<data.count
                if data.count >= pageByteLimit || headEnds.contains(where: { data.range(of: $0, in: recent) != nil }) { break }
            }
        } catch {
            return nil
        }
        return metaTags(in: String(decoding: data, as: UTF8.self))
    }

    private static let metaAttributePattern = try! NSRegularExpression(
        pattern: #"([a-zA-Z:-]+)\s*=\s*(?:"([^"]*)"|'([^']*)')"#
    )

    /// The first value per name wins, so head tags win over any in the body.
    private static func metaTags(in html: String) -> [String: String] {
        var tags: [String: String] = [:]
        for tag in metaElements(in: html) {
            var attributes: [String: String] = [:]
            for match in metaAttributePattern.matches(in: tag, range: NSRange(tag.startIndex..., in: tag)) {
                let group = { Range(match.range(at: $0), in: tag).map { String(tag[$0]) } }
                guard let name = group(1) else { continue }
                attributes[name.lowercased()] = group(2) ?? group(3) ?? ""
            }
            guard let name = (attributes["property"] ?? attributes["name"])?.lowercased(), tags[name] == nil,
                  let content = attributes["content"].map(decodeEntities), !content.isEmpty else { continue }
            tags[name] = content
        }
        return tags
    }

    /// Every `<meta …>`, found over the bytes: a regular expression takes many times longer on a page of a few hundred KB.
    private static func metaElements(in html: String) -> [String] {
        let whitespace = Set(" \t\n\r\u{0B}\u{0C}".utf8)
        return ContiguousArray(html.utf8).withUnsafeBufferPointer { bytes in
            var elements: [String] = []
            guard let start = bytes.baseAddress else { return elements }
            let end = start + bytes.count
            var position = start
            while let opening = memchr(position, Int32(UInt8(ascii: "<")), end - position)?.assumingMemoryBound(to: UInt8.self) {
                position = UnsafePointer(opening) + 1
                guard end - position > 4, strncasecmp(UnsafeRawPointer(position).assumingMemoryBound(to: CChar.self), "meta", 4) == 0,
                      whitespace.contains(position[4]) else { continue }
                guard let closing = memchr(position, Int32(UInt8(ascii: ">")), end - position)?.assumingMemoryBound(to: UInt8.self)
                else { break }
                elements.append(String(decoding: UnsafeBufferPointer(start: opening, count: closing - opening + 1), as: UTF8.self))
                position = UnsafePointer(closing)
            }
            return elements
        }
    }

    private static func decodeEntities(_ text: String) -> String {
        [("&quot;", "\""), ("&#39;", "'"), ("&#039;", "'"), ("&apos;", "'"), ("&lt;", "<"), ("&gt;", ">"), ("&amp;", "&")]
            .reduce(text) { $0.replacingOccurrences(of: $1.0, with: $1.1) }
    }

    static func thumbnail(at url: URL) async -> CGImage? {
        guard let (data, _) = try? await session.data(from: url) else { return nil }
        return ImageThumbnail.make(from: data)
    }
}
