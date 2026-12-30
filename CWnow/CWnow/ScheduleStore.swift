//
//  ScheduleStore.swift
//  CWnow
//

import Foundation
import Observation

/// Where the schedule comes from, and what was last read from there.
@Observable
final class ScheduleStore {
    static let shared = ScheduleStore()

    enum Source: String, CaseIterable { case website, address, file }

    /// The main version.
    nonisolated static let website = URL(string: "https://wonderly.org/cwnow/events.json")!

    var source = UserDefaults.standard.string(forKey: "schedule.source").flatMap(Source.init(rawValue:)) ?? .website {
        didSet { UserDefaults.standard.set(source.rawValue, forKey: "schedule.source") }
    }
    /// Another web address, as typed.
    var address = UserDefaults.standard.string(forKey: "schedule.address") ?? "" {
        didSet { UserDefaults.standard.set(address, forKey: "schedule.address") }
    }
    /// Keeps the permission to read the file chosen, also after it is moved.
    private var bookmark = UserDefaults.standard.data(forKey: "schedule.file") {
        didSet { UserDefaults.standard.set(bookmark, forKey: "schedule.file") }
    }
    private(set) var fileName = UserDefaults.standard.string(forKey: "schedule.fileName") {
        didSet { UserDefaults.standard.set(fileName, forKey: "schedule.fileName") }
    }

    private(set) var schedule: Schedule?
    /// As read, for saving a copy to edit.
    private(set) var data: Data?
    /// What is showing, such as `From my.json, read at 7:20 PM`.
    private(set) var status = ""
    /// Why the source chosen could not be read.
    private(set) var problem: String?
    /// Counts up whenever there is something new to show.
    private(set) var version = 0
    private(set) var isLoading = false

    private var lastDownload: (url: URL, date: Date)?
    private var loads = 0
    var session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 15
        return URLSession(configuration: configuration)
    }()

    /// Reads the schedule from the source chosen. A file is read every time, a web page once an hour unless asked to.
    func load(now isRequested: Bool = false) async {
        loads += 1
        let load = loads
        isLoading = true
        defer { if load == loads { isLoading = false } }
        do {
            switch source {
            case .file:
                let data = try readFile()
                try show(data, status: "From \(fileName ?? "the file"), read at \(Self.time)")
            case .website, .address:
                guard let url = source == .website ? Self.website : Self.url(from: address) else { throw Problem("Type a web address first.") }
                if !isRequested, schedule != nil, let last = lastDownload, last.url == url, last.date.timeIntervalSinceNow > -3600 { return }
                // Something to look at meanwhile, or without the internet.
                if lastDownload?.url != url { showSaved(for: url) }
                let data = try await download(url)
                guard load == loads else { return }
                try show(data, status: "From \(url.host() ?? "the web"), read at \(Self.time)")
                lastDownload = (url, .now)
                save(data, from: url)
            }
            problem = nil
        } catch {
            guard load == loads else { return }
            problem = Self.describe(error)
            if source == .file { showBuiltIn() }
        }
    }

    /// Reads what is on this Mac already, without the internet, if nothing was read yet.
    func loadSaved() {
        guard schedule == nil, !isLoading else { return }
        switch source {
        case .file:
            if let data = try? readFile(), (try? show(data, status: "From \(fileName ?? "the file"), read at \(Self.time)")) != nil { return }
            showBuiltIn()
        case .website: showSaved(for: Self.website)
        case .address: if let url = Self.url(from: address) { showSaved(for: url) } else { showBuiltIn() }
        }
    }

    /// What is scheduled at a time on a frequency in Hz. It is no proof of who is heard there.
    func events(on hertz: Int64, at time: Date) -> [Event] {
        (schedule?.events(in: DateInterval(start: time, duration: 1)) ?? []).filter { $0.isOn(at: time) && $0.isHere(hertz) }
    }

    /// Uses a file from now on.
    func choose(_ url: URL) throws {
        let isScoped = url.startAccessingSecurityScopedResource()
        defer { if isScoped { url.stopAccessingSecurityScopedResource() } }
        bookmark = try url.bookmarkData(options: [.withSecurityScope, .securityScopeAllowOnlyReadAccess])
        fileName = url.lastPathComponent
        source = .file
    }

    /// Completes an address. Only https works, because macOS blocks plain http.
    nonisolated static func url(from typed: String) -> URL? {
        var text = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.lowercased().hasPrefix("http://") { text = String(text.dropFirst(7)) }
        if !text.lowercased().hasPrefix("https://") { text = "https://" + text }
        guard let url = URL(string: text), let host = url.host(), !host.isEmpty else { return nil }
        return url
    }

    // MARK: Reading

    private func readFile() throws -> Data {
        guard let bookmark else { throw Problem("Choose a file first.") }
        var isStale = false
        let gone = Problem("\(fileName ?? "The file") could not be opened. Was it deleted? Choose it again.")
        guard let url = try? URL(resolvingBookmarkData: bookmark, options: .withSecurityScope, bookmarkDataIsStale: &isStale) else { throw gone }
        let isScoped = url.startAccessingSecurityScopedResource()
        defer { if isScoped { url.stopAccessingSecurityScopedResource() } }
        if isStale, let fresh = try? url.bookmarkData(options: [.withSecurityScope, .securityScopeAllowOnlyReadAccess]) { self.bookmark = fresh }
        fileName = url.lastPathComponent
        guard let data = try? Data(contentsOf: url) else { throw gone }
        return data
    }

    private func download(_ url: URL) async throws -> Data {
        let (data, response) = try await session.data(for: URLRequest(url: url, cachePolicy: .reloadRevalidatingCacheData))
        if let code = (response as? HTTPURLResponse)?.statusCode, code != 200 {
            throw Problem(code == 404 ? "There is no such file at \(url.absoluteString)." : "\(url.host() ?? "The website") answered with error \(code).")
        }
        return data
    }

    private func show(_ data: Data, status: String) throws {
        let schedule = try Schedule(json: data)
        self.schedule = schedule
        self.data = data
        self.status = status
        version += 1
    }

    // MARK: Copies

    private static var savedCopy: URL { URL.applicationSupportDirectory.appending(path: "events.json") }

    private func save(_ data: Data, from url: URL) {
        try? FileManager.default.createDirectory(at: .applicationSupportDirectory, withIntermediateDirectories: true)
        guard (try? data.write(to: Self.savedCopy, options: .atomic)) != nil else { return }
        UserDefaults.standard.set(url.absoluteString, forKey: "schedule.savedFrom")
    }

    /// Shows the last download from there, or else the schedule that came with the app.
    private func showSaved(for url: URL) {
        if UserDefaults.standard.string(forKey: "schedule.savedFrom") == url.absoluteString,
           let data = try? Data(contentsOf: Self.savedCopy), let saved = try? Schedule(json: data),
           // A new version of the app may have brought a newer one.
           url != Self.website || (saved.updated ?? "") >= (Self.builtIn.flatMap { try? Schedule(json: $0) }?.updated ?? "") {
            try? show(data, status: "Copy saved from \(url.host() ?? "the web")")
        } else {
            showBuiltIn()
        }
    }

    private static var builtIn: Data? {
        Bundle.main.url(forResource: "events", withExtension: "json").flatMap { try? Data(contentsOf: $0) }
    }

    private func showBuiltIn() {
        if let data = Self.builtIn { try? show(data, status: "The schedule that came with CWnow") }
    }

    // MARK: Text

    private static var time: String { Date.now.formatted(date: .omitted, time: .shortened) }

    struct Problem: LocalizedError {
        let errorDescription: String?
        init(_ text: String) { errorDescription = text }
    }

    /// Says where in the file a mistake is, for those who edit it.
    nonisolated static func describe(_ error: Error) -> String {
        guard let error = error as? DecodingError else { return error.localizedDescription }
        func place(_ path: [any CodingKey]) -> String {
            let text = path.map { key in key.intValue.map { "#\($0 + 1)" } ?? key.stringValue }.joined(separator: " ")
            return text.isEmpty ? "" : " in \(text)"
        }
        switch error {
        case .keyNotFound(let key, let context): return "“\(key.stringValue)” is missing\(place(context.codingPath))."
        case .typeMismatch(_, let context), .valueNotFound(_, let context): return "The wrong kind of value\(place(context.codingPath))."
        case .dataCorrupted(let context):
            let detail = (context.underlyingError as NSError?)?.userInfo["NSDebugDescription"] as? String
            return context.codingPath.isEmpty ? "It is not valid JSON. \(detail ?? "")" : "A value that is not understood\(place(context.codingPath))."
        @unknown default: return error.localizedDescription
        }
    }
}
