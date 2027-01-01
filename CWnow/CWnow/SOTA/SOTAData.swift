//
//  SOTAData.swift
//  CWnow
//
//  Created by gregg on 1/1/27.
//

import SwiftUI
import SwiftData
import CoreLocation


/// The summits of Summits on the Air, from the list that the SOTA site publishes. It is large and hardly
/// changes, so it is downloaded once and kept on disk. After that it is downloaded again only if the user asks.
@Observable
final class SOTAData {
    static let shared = SOTAData()

    let sites = URL(string:"https://storage.sota.org.uk/summitslist.csv")!
    private(set) var loading = false
    /// By summit code, such as `W5O/WI-002`.
    private(set) var sotaSites : [String:SOTASite] = [:]
    private(set) var problem: String?
    /// When the list on disk was downloaded, and its size in bytes. Nil if there is none.
    private(set) var downloaded: (date: Date, size: Int)?
    /// Not with the caches, which macOS may delete.
    private static let file = URL.applicationSupportDirectory.appending(path: "summitslist.csv")

    /// - Parameter isFresh: whether to download the list again although it is on disk.
    func loadSOTASites(isFresh: Bool = false) async {
        guard !loading, isFresh || sotaSites.isEmpty else { return }
        loading = true
        defer { loading = false }
        problem = nil
        if isFresh || !FileManager.default.fileExists(atPath: Self.file.path) {
            do {
                try await fetch()
            } catch {
                problem = error.localizedDescription // An older list may still be there.
            }
        }
        let file = Self.file
        // Not on the main thread: there are well over 100,000 of them.
        let read = await Task.detached { (try? Data(contentsOf: file)).map(SOTASite.sites(from:)) ?? [:] }.value
        if !read.isEmpty { sotaSites = read }
        let attributes = try? FileManager.default.attributesOfItem(atPath: file.path)
        if let date = attributes?[.modificationDate] as? Date, let size = attributes?[.size] as? Int { downloaded = (date, size) }
    }

    private func fetch() async throws {
        let (data, response) = try await URLSession.shared.data(from: sites)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        let file = Self.file
        try await Task.detached {
            // Else an error page would replace a good list.
            guard !SOTASite.sites(from: data).isEmpty else { throw URLError(.cannotParseResponse) }
            try FileManager.default.createDirectory(at: .applicationSupportDirectory, withIntermediateDirectories: true)
            try data.write(to: file, options: .atomic)
        }.value
    }
}
