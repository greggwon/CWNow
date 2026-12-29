//
//  QRZImageService.swift
//  CWnow
//
//  Created by gregg on 12/26/26.
//


//
//  QRZImageService.swift
//  MSeven
//
//  Created by Claude on 2/20/26.
//

import Foundation
import CoreGraphics
import os
import Combine

/// Fetches and caches profile images from QRZ.com pages
@MainActor
class QRZImageService: ObservableObject {
    static let shared = QRZImageService()

    private let logger = MYLogger(logger: "QRZImageService")

    // Cache: callsign -> (image, bestImage, timestamp, allImageURLs, lastIndex)
    private var cache: [String: (image: CGImage, bestImage: CGImage?, timestamp: Date, urls: [URL], lastIndex: Int)] = [:]
    private let cacheExpiration: TimeInterval = 7200 // 2 hours
    private let rotationInterval: TimeInterval = 600 // 10 mins - rotate to next image

    // Random offset per app session - ensures different starting image each launch
    private let sessionOffset = Int.random(in: 0..<10000)

    // MARK: - Page fetching limits
    //
    // Photos come from scraping www.qrz.com/db/CALL, and QRZ limits how
    // often one address may load those pages. Every device on the same
    // network shares that address. When the limit is hit QRZ answers
    // HTTP 200 with a "429 Too Many Requests" page, which has no image
    // links — it was read as "this station has no photos", never cached,
    // and fetched again on the next over, keeping the limit in force.

    /// Every answer QRZ gave, including "no photos". Empty urls = the page
    /// loaded and had none.
    private var pages: [String: (urls: [URL], at: Date)] = [:]
    /// How long a "no photos" answer stands. New photos are rare.
    private let noImagesTTL: TimeInterval = 12 * 60 * 60
    /// Callsigns whose last fetch failed without an answer, and when they
    /// may be tried again. A failure says nothing about the station.
    private var retryAt: [String: Date] = [:]
    private let failureRetry: TimeInterval = 120
    /// One page load per callsign at a time; later askers share it.
    private var pageFetches: [String: Task<[URL]?, Never>] = [:]
    /// Page loads are spaced out so a roundtable of new stations becomes a
    /// short queue rather than a burst.
    private var nextFetchAt: Date = .distantPast
    private let fetchSpacing: TimeInterval = 2
    /// Images taken from a page, in page order. The first few are the
    /// operator's own photos; past that a page is usually illustrating its
    /// write-up, and those images mean little without the text around
    /// them — the QRZ button opens the page for reading. Also bounds how
    /// many downloads getBestProfileImage makes.
    private let maxImagesPerPage = 5

    /// While set and in the future, QRZ has refused page loads and none
    /// are attempted. The photo view shows this instead of "no photo".
    /// Kept between launches: a restart must not ask again during a pause.
    @Published private(set) var pausedUntil: Date? = UserDefaults.standard.object(forKey: "qrzPausedUntil") as? Date {
        didSet { UserDefaults.standard.set(pausedUntil, forKey: "qrzPausedUntil") }
    }
    /// Refusals in a row — each doubles the pause, up to maxPause.
    private var refusals = UserDefaults.standard.integer(forKey: "qrzRefusals") {
        didSet { UserDefaults.standard.set(refusals, forKey: "qrzRefusals") }
    }
    /// When pages were loaded in the last hour, also before a restart.
    private var pageLoads = UserDefaults.standard.array(forKey: "qrzPageLoads") as? [Date] ?? [] {
        didSet { UserDefaults.standard.set(pageLoads, forKey: "qrzPageLoads") }
    }
    private let maxPagesPerHour = 20

    var isAtHourlyLimit: Bool {
        pageLoads.count { $0 > Date().addingTimeInterval(-3600) } >= maxPagesPerHour
    }

    private let firstPause: TimeInterval = 5 * 60
    private let maxPause: TimeInterval = 60 * 60

    var isPaused: Bool {
        guard let until = pausedUntil else { return false }
        return until > Date()
    }

    /// Callsigns QRZ has no record of — its page says the search "produced
    /// no results". Kept apart from "no photos" so the photo view can say
    /// which; cached like "no photos" (pages, noImagesTTL).
    @Published private(set) var notRegistered: Set<String> = []

    func isNotRegistered(_ callsign: String) -> Bool {
        notRegistered.contains(callsign.uppercased().trimmingCharacters(in: .whitespaces))
    }

    private init() {}

    /// Get image index based on time + session offset
    /// - Rotates to next image every 2 hours
    /// - Different starting point each app launch
    private func getTimeBasedIndex(for urlCount: Int) -> Int {
        guard urlCount > 0 else { return 0 }
        let twoHourPeriods = Int(Date().timeIntervalSince1970 / rotationInterval)
        return (twoHourPeriods + sessionOffset) % urlCount
    }

    /// Get a profile image for a callsign, rotating through available images every 2 hours
    func getProfileImage(for callsign: String) async -> CGImage? {
        let normalizedCall = callsign.uppercased().trimmingCharacters(in: .whitespaces)
        guard !normalizedCall.isEmpty else { return nil }

        // Check cache
        if let cached = cache[normalizedCall] {
            let currentIndex = getTimeBasedIndex(for: cached.urls.count)

            // If we have the right image for this time period and it's not too old, use it
            if cached.lastIndex == currentIndex {
                let age = Date().timeIntervalSince(cached.timestamp)
                if age < cacheExpiration {
                    return cached.image
                }
            }

            // Time period changed or cache expired - get the image for current time period
            if cached.urls.count > 0 {
                if let newImage = await downloadImageAt(index: currentIndex, from: cached.urls) {
                    cache[normalizedCall] = (newImage, cached.bestImage, Date(), cached.urls, currentIndex)
                    logger.info("Rotated to image \(currentIndex + 1)/\(cached.urls.count) for \(normalizedCall)")
                    return newImage
                }
            }
        }

        // Fetch fresh from QRZ
        guard let imageURLs = await fetchImageURLs(for: normalizedCall) else {
            return nil
        }

        guard !imageURLs.isEmpty else {
            logger.fine("No profile images found for \(normalizedCall)")
            return nil
        }

        // Download the image for current time period
        let currentIndex = getTimeBasedIndex(for: imageURLs.count)
        guard let image = await downloadImageAt(index: currentIndex, from: imageURLs) else {
            return nil
        }

        cache[normalizedCall] = (image, nil, Date(), imageURLs, currentIndex)
        logger.info("Cached profile image \(currentIndex + 1)/\(imageURLs.count) for \(normalizedCall)")
        return image
    }

    /// Get all image URLs for a callsign (from cache or fresh fetch)
    func getAllImageURLs(for callsign: String) async -> [URL]? {
        let normalizedCall = callsign.uppercased().trimmingCharacters(in: .whitespaces)
        guard !normalizedCall.isEmpty else { return nil }

        if let cached = cache[normalizedCall], !cached.urls.isEmpty {
            return cached.urls
        }

        return await fetchImageURLs(for: normalizedCall)
    }

    /// Get the best (largest) profile image for a callsign - downloads all and picks biggest
    func getBestProfileImage(for callsign: String) async -> CGImage? {
        let normalizedCall = callsign.uppercased().trimmingCharacters(in: .whitespaces)
        guard !normalizedCall.isEmpty else { return nil }

        // Check if we already have the best image cached
        if let cached = cache[normalizedCall], let bestImage = cached.bestImage {
            let age = Date().timeIntervalSince(cached.timestamp)
            if age < cacheExpiration {
                return bestImage
            }
        }

        // Get URLs (either from cache or fetch)
        let imageURLs: [URL]
        if let cached = cache[normalizedCall] {
            imageURLs = cached.urls
        } else {
            guard let urls = await fetchImageURLs(for: normalizedCall), !urls.isEmpty else {
                return nil
            }
            imageURLs = urls
        }

        // Download all images and find the largest
        var bestImage: CGImage?
        var bestPixelCount = 0

        for url in imageURLs {
            do {
                let (data, _) = try await URLSession.shared.data(from: url)
                if let cg = UprightImage.decode(data) {
                    let image = cg
                    let pixelCount = image.width * image.height
                    if pixelCount > bestPixelCount {
                        bestPixelCount = pixelCount
                        bestImage = image
                        logger.fine("New best image: \(url.lastPathComponent) (\(image.width)x\(image.height))")
                    }
                }
            } catch {
                logger.warning("Failed to download image \(url.lastPathComponent): \(error.localizedDescription)")
            }
        }

        // Update cache with best image
        if let best = bestImage {
            if var cached = cache[normalizedCall] {
                cached.bestImage = best
                cache[normalizedCall] = cached
            } else {
                let currentIndex = getTimeBasedIndex(for: imageURLs.count)
                cache[normalizedCall] = (best, best, Date(), imageURLs, currentIndex)
            }
            logger.info("Found best image for \(normalizedCall): \(best.width)x\(best.height)")
        }

        return bestImage
    }

    /// Image URLs from a callsign's QRZ page: [] when the page has none,
    /// nil when QRZ gave no answer (refused, paused, or network failure).
    private func fetchImageURLs(for callsign: String) async -> [URL]? {
        if let page = pages[callsign] {
            let ttl = page.urls.isEmpty ? noImagesTTL : cacheExpiration
            if Date().timeIntervalSince(page.at) < ttl { return page.urls }
        }
        if let running = pageFetches[callsign] {
            return await running.value
        }
        if isPaused { return nil }
        if let at = retryAt[callsign], at > Date() { return nil }

        let task = Task<[URL]?, Never> { await self.fetchPage(callsign) }
        pageFetches[callsign] = task
        let urls = await task.value
        pageFetches[callsign] = nil
        return urls
    }

    /// Wait for this load's turn, then load the page and record the answer.
    private func fetchPage(_ callsign: String) async -> [URL]? {
        let now = Date()
        let start = max(now, nextFetchAt)
        nextFetchAt = start.addingTimeInterval(fetchSpacing)
        let wait = start.timeIntervalSince(now)
        if wait > 0 { try? await Task.sleep(for: .seconds(wait)) }
        // A refusal may have arrived while this one waited.
        if isPaused || isAtHourlyLimit { return nil }
        pageLoads = pageLoads.filter { $0 > Date().addingTimeInterval(-3600) } + [Date()]

        switch await loadPage(callsign) {
        case .images(let urls):
            answered()
            pages[callsign] = (urls, Date())
            notRegistered.remove(callsign)
            return urls
        case .noImages:
            answered()
            pages[callsign] = ([], Date())
            notRegistered.remove(callsign)
            logger.fine("No profile images on QRZ for \(callsign)")
            return []
        case .notRegistered:
            answered()
            pages[callsign] = ([], Date())
            notRegistered.insert(callsign)
            logger.fine("\(callsign) is not registered on QRZ")
            return []
        case .refused:
            refused()
            return nil
        case .failed:
            retryAt[callsign] = Date().addingTimeInterval(failureRetry)
            return nil
        }
    }

    private enum PageAnswer {
        case images([URL])
        case noImages
        case notRegistered
        case refused
        case failed
    }

    /// Load www.qrz.com/db/CALL and say what it was.
    private func loadPage(_ callsign: String) async -> PageAnswer {
        guard let url = URL(string: "https://www.qrz.com/db/\(callsign)") else {
            logger.warning("Cannot form a QRZ page URL for \(callsign)")
            return .failed
        }
        do {
            let (data, response) = try await URLSession.shared.data(from: url)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard let html = String(data: data, encoding: .utf8) else {
                logger.warning("QRZ page for \(callsign) is not text (HTTP \(status), \(data.count) bytes)")
                return .failed
            }
            // The limit arrives as HTTP 200 with a 429 page for a body.
            if status == 429 || status == 403 || html.contains("Too Many Requests") {
                logger.warning("QRZ refused the page for \(callsign) (HTTP \(status)): too many requests")
                return .refused
            }
            // QRZ's answer for a callsign it has no record of (seen with
            // JR3UGN, 2026-11-02): HTTP 200, "The search for "CALL" produced
            // no results." It names the callsign, so it passes the check
            // below; it is an answer, not a failure.
            if status == 200, html.contains("produced no results") {
                return .notRegistered
            }
            // Anything that isn't this callsign's page — a login wall, an
            // error page — is not an answer about the station.
            guard status == 200, html.range(of: callsign, options: .caseInsensitive) != nil else {
                logger.warning("QRZ page for \(callsign) is not a callsign page (HTTP \(status), \(data.count) bytes)")
                return .failed
            }
            let found = parseImageURLs(from: html)
            if found.count > maxImagesPerPage {
                logger.fine("QRZ page for \(callsign) has \(found.count) images; using the first \(maxImagesPerPage)")
            }
            let urls = Array(found.prefix(maxImagesPerPage))
            return urls.isEmpty ? .noImages : .images(urls)
        } catch {
            logger.warning("Failed to fetch QRZ page for \(callsign): \(error.localizedDescription)")
            return .failed
        }
    }

    private func answered() {
        refusals = 0
        if pausedUntil != nil { pausedUntil = nil }
    }

    private func refused() {
        refusals += 1
        let pause = min(firstPause * pow(2, Double(refusals - 1)), maxPause)
        pausedUntil = Date().addingTimeInterval(pause)
        logger.warning("QRZ page loads paused for \(Int(pause / 60)) min after \(refusals) refusal(s)")
    }

    /// Parse HTML to find cdn-bio.qrz.com image URLs
    /// Searches both raw HTML img tags and Base64-encoded biography content
    private func parseImageURLs(from html: String) -> [URL] {
        var urls: [URL] = []

        let urlPattern = #"(?:src|data-src)\s*=\s*["']([^"']+cdn-bio\.qrz\.com[^"']+)["']"#
        guard let urlRegex = try? NSRegularExpression(pattern: urlPattern, options: .caseInsensitive) else {
            return urls
        }

        // 1. Search raw HTML img tags
        let imgPattern = #"<img[^>]*>"#
        if let imgRegex = try? NSRegularExpression(pattern: imgPattern, options: .caseInsensitive) {
            let range = NSRange(html.startIndex..., in: html)
            for imgMatch in imgRegex.matches(in: html, options: [], range: range) {
                guard let imgRange = Range(imgMatch.range, in: html) else { continue }
                let imgTag = String(html[imgRange])
                let imgNSRange = NSRange(imgTag.startIndex..., in: imgTag)
				logger.fine("found img tag: \(imgTag)")
                if let urlMatch = urlRegex.firstMatch(in: imgTag, options: [], range: imgNSRange),
                   let urlRange = Range(urlMatch.range(at: 1), in: imgTag) {
                    let urlString = String(imgTag[urlRange])
					logger.fine("found image: \(urlString)")
                    if let url = URL(string: urlString), !urls.contains(url) {
                        urls.append(url)
                    }
                }
            }
        }

        // 2. Decode Base64-encoded biography blocks and search for cdn-bio URLs
        // QRZ embeds bio content as Base64.decode("...") in JavaScript
        let b64Pattern = #"Base64\.decode\("([A-Za-z0-9+/=]+)"\)"#
        if let b64Regex = try? NSRegularExpression(pattern: b64Pattern, options: []) {
            let range = NSRange(html.startIndex..., in: html)
            for b64Match in b64Regex.matches(in: html, options: [], range: range) {
                guard let b64Range = Range(b64Match.range(at: 1), in: html) else { continue }
                let b64String = String(html[b64Range])
                guard let data = Data(base64Encoded: b64String),
                      let decoded = String(data: data, encoding: .utf8) else { continue }

                // Search decoded HTML for cdn-bio image URLs
                let decodedRange = NSRange(decoded.startIndex..., in: decoded)
                for urlMatch in urlRegex.matches(in: decoded, options: [], range: decodedRange) {
                    guard let urlRange = Range(urlMatch.range(at: 1), in: decoded) else { continue }
                    let urlString = String(decoded[urlRange])
					logger.fine("found bio image: \(urlString)")
                    if let url = URL(string: urlString), !urls.contains(url) {
                        urls.append(url)
                    }
                }
            }
        }

        logger.fine("Found \(urls.count) bio images")
        return urls
    }

    /// Download image at specific index from the list
    private func downloadImageAt(index: Int, from urls: [URL]) async -> CGImage? {
        guard index >= 0 && index < urls.count else { return nil }

        let url = urls[index]

        do {
            let (data, _) = try await URLSession.shared.data(from: url)
            if let cg = UprightImage.decode(data) {
                let image = cg
                logger.fine("Downloaded image \(index + 1)/\(urls.count) from \(url.lastPathComponent)")
                return image
            }
        } catch {
            logger.warning("Failed to download image: \(error.localizedDescription)")
        }

        return nil
    }

    /// Download a random image from the list (fallback)
    private func downloadRandomImage(from urls: [URL], excluding: URL?) async -> CGImage? {
        var candidates = urls
        if let exclude = excluding {
            candidates.removeAll { $0 == exclude }
        }

        guard !candidates.isEmpty else { return nil }

        let url = candidates.randomElement()!

        do {
            let (data, _) = try await URLSession.shared.data(from: url)
            if let cg = UprightImage.decode(data) {
                let image = cg
                logger.fine("Downloaded image from \(url.lastPathComponent)")
                return image
            }
        } catch {
            logger.warning("Failed to download image: \(error.localizedDescription)")
        }

        return nil
    }

    /// Clear cache for a specific callsign
    func clearCache(for callsign: String) {
        cache.removeValue(forKey: callsign.uppercased())
        pages.removeValue(forKey: callsign.uppercased())
        retryAt.removeValue(forKey: callsign.uppercased())
    }

    /// Clear entire cache
    func clearAllCache() {
        cache.removeAll()
        pages.removeAll()
        retryAt.removeAll()
    }
}
