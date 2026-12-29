//
//  StationImages.swift
//  CWnow
//
//  Created by gregg on 12/26/26.
//


//
//  StationImages.swift
//  MSeven
//
//  Holds all available images for a station, supporting swipe-through browsing.
//  Wraps QRZImageService's cached URLs and downloads images on demand.
//

import Foundation
#if !os(macOS)
import UIKit
#endif
import Combine
import ImageIO

// Notification posted when station details are fetched and cached
extension Notification.Name {
    static let stationDetailsUpdated = Notification.Name("stationDetailsUpdated")
}

@MainActor
class StationImages: ObservableObject {

    /// The images its page has. Only those looked at are downloaded.
    @Published private(set) var urls: [URL] = []

    /// The downloaded images of this station
    /// Stored as CGImage for cross-platform use (SwiftUI Image(decorative:scale:))
    @Published private(set) var images: [CGImage] = []

    /// Currently selected image index
    @Published var currentIndex: Int = 0

    /// True while loading images
    @Published private(set) var isLoading: Bool = false

    /// True once QRZ has shown its page, with or without images.
    @Published private(set) var isPageKnown = false

    let callsign: String

    private let logger = MYLogger(logger: "StationImages")

    // MARK: - Static cache

    private static var cache: [String: StationImages] = [:]

    static func getImages(for callsign: String) -> StationImages {
        let clean = callsign.split(separator: " ").first?
            .trimmingCharacters(in: .whitespaces).uppercased() ?? callsign.uppercased()
        if let existing = cache[clean] {
            // An earlier load may have come back empty while QRZ was
            // refusing; asking again is free when QRZImageService already
            // has the page's answer.
            if existing.images.isEmpty { existing.reloadIfNeeded() }
            return existing
        }
        let entry = StationImages(callsign: clean)
        cache[clean] = entry
        Task { await entry.loadFirstImage() }
        return entry
    }

    static func clearAll() {
        cache.removeAll()
    }

    // MARK: - Init

    private init(callsign: String) {
        self.callsign = callsign
        // Reload when QRZ image fetch completes (bio images may arrive later)
        NotificationCenter.default.addObserver(
            forName: .stationDetailsUpdated,
            object: nil,
            queue: .main
        ) { [weak self] note in
            guard let self else { return }
            // Only this station's news. Every instance reloading on every
            // station's update — GNSS positions post it continuously —
            // fetched a QRZ page for each photo-less station ever shown.
            if let call = note.userInfo?["callsign"] as? String, !self.isFor(call) { return }
            self.reloadIfNeeded()
        }
    }

    /// Whether a notification's callsign is this station's. Lookups post
    /// the callsign without an M17 module suffix ("KB2IDX" for "KB2IDX-D").
    nonisolated private func isFor(_ call: String) -> Bool {
        let other = call.uppercased()
        return other == callsign || callsign.hasPrefix(other + "-")
    }

    // MARK: - Navigation

    var currentImage: CGImage? {
        guard !images.isEmpty, currentIndex >= 0, currentIndex < images.count else { return nil }
        return images[currentIndex]
    }

    func next() {
        guard !images.isEmpty, !isLoading else { return }
        if currentIndex == images.count - 1, urls.contains(where: { !triedURLs.contains($0) }) {
            Task {
                let count = images.count
                await loadNextImage()
                currentIndex = images.count > count ? count : 0
            }
            return
        }
        currentIndex = (currentIndex + 1) % images.count
    }

    func previous() {
        guard !images.isEmpty else { return }
        currentIndex = (currentIndex - 1 + images.count) % images.count
    }

    // MARK: - Loading

    /// URLs we've already asked for, also in vain, to avoid re-fetching
    private var triedURLs: Set<URL> = []

    /// Downloads the first image. next() gets the others, one at a time.
    func loadFirstImage() async {
        guard images.isEmpty else { return }
        await loadNextImage()
    }

    private func loadNextImage() async {
        guard !isLoading else { return }
        isLoading = true
        defer { isLoading = false }

        // Get URLs from QRZImageService's cache or fetch fresh
        // The list is kept with the images, so the page is not loaded again for the next one.
        let known = urls
        let answer = known.isEmpty ? await QRZImageService.shared.getAllImageURLs(for: callsign) : known
        isPageKnown = answer != nil
        guard let urls = answer, !urls.isEmpty else {
            logger.fine("No image URLs for \(callsign)")
            return
        }

        self.urls = urls
        for url in urls where !triedURLs.contains(url) {
            triedURLs.insert(url)
            if let image = await downloadImage(from: url) {
                images.append(image)
                break
            }
        }

        if currentIndex >= images.count {
            currentIndex = 0
        }
        logger.info("Loaded \(images.count) of \(urls.count) images for \(callsign)")
    }

    /// Forget QRZ's answer for this station and load its page again — the
    /// user asked, typically because the operator has just added a photo.
    func refetch() async {
        QRZImageService.shared.clearCache(for: callsign)
        (urls, images, triedURLs) = ([], [], [])
        await loadFirstImage()
    }

    /// Reload — call when new URLs may have become available (e.g. after bio images are parsed)
    nonisolated func reloadIfNeeded() {
        Task { await loadFirstImage() }
    }

    private func downloadImage(from url: URL) async -> CGImage? {
        do {
            let (data, _) = try await URLSession.shared.data(from: url)
            guard let cg = UprightImage.decode(data) else {
                logger.fine("Failed to decode image from \(url.lastPathComponent)")
                return nil
            }
            return cg
        } catch {
            logger.fine("Failed to download \(url.lastPathComponent): \(error.localizedDescription)")
            return nil
        }
    }
}

/// Decodes image data the right way up.
///
/// Phone photos are often stored sideways with an EXIF orientation tag
/// saying how to turn them; browsers honour it, so a photo looks right on
/// the QRZ page. Decoding the pixels directly — CGImageSourceCreateImageAtIndex,
/// or UIImage(data:) followed by .cgImage — drops the tag, and the photo
/// came out rotated (W2RON's house: orientation 6, shown on its side).
/// A thumbnail made at full size with the transform applied is the
/// upright image.
enum UprightImage {
	static func decode(_ data: Data) -> CGImage? {
		guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
		guard let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
			  let width = props[kCGImagePropertyPixelWidth] as? Int,
			  let height = props[kCGImagePropertyPixelHeight] as? Int else {
			return CGImageSourceCreateImageAtIndex(source, 0, nil)
		}
		let orientation = props[kCGImagePropertyOrientation] as? UInt32 ?? 1
		guard orientation != 1 else {
			return CGImageSourceCreateImageAtIndex(source, 0, nil)
		}
		let options: [CFString: Any] = [
			kCGImageSourceCreateThumbnailFromImageAlways: true,
			kCGImageSourceCreateThumbnailWithTransform: true,
			kCGImageSourceThumbnailMaxPixelSize: max(width, height),
		]
		return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
			?? CGImageSourceCreateImageAtIndex(source, 0, nil)
	}
}
