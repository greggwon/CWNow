//
//  LogLevel.swift
//  CWnow
//
//  Created by gregg on 12/26/26.
//


//
//  LogLevel.swift
//  CWnow
//
//  Created by gregg on 12/26/26.
//


//
//  M17Logger.swift
//  MSeven
//
//  Created by gregg on 8/24/25.
//

import Foundation
import SwiftUI
import AVFoundation
import Combine


enum LogLevel : Comparable {
    case finest, finer, fine, info, warning, error
}
/// A logger's current level. A class with a lock, not a struct holding
/// @State: @State has storage only inside an installed SwiftUI view, so
/// set from the log controls it was dropped and every logger stayed at
/// its starting level.
final class LevelHolder: @unchecked Sendable {
    private let lock = NSLock()
    private var _level: LogLevel
    init(level: LogLevel) {
        _level = level
    }
    var level: LogLevel {
        get { lock.withLock { _level } }
        set { lock.withLock { _level = newValue } }
    }
    func setLevel(_ level: LogLevel ) {
        self.level = level
    }
}

final class MYLogger : Identifiable, Equatable, Hashable, Sendable {
	static func == (lhs: MYLogger, rhs: MYLogger) -> Bool {
		lhs.id == rhs.id
	}
	func hash(into hasher: inout Hasher) {
		hasher.combine(id)
	}
	var id: String { logger }
	static var areLogging: Bool = {
		// Auto-enable file logging when running under the debugger
		return isDebuggerAttached
	}()

	/// Detect if a debugger (Xcode) is attached via sysctl
	static let isDebuggerAttached: Bool = {
		var info = kinfo_proc()
		var size = MemoryLayout<kinfo_proc>.stride
		var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()]
		let result = sysctl(&mib, UInt32(mib.count), &info, &size, nil, 0)
		return result == 0 && (info.kp_proc.p_flag & P_TRACED) != 0
	}()
	private static let loggersLock = NSLock()
	private static var _loggers: [String: MYLogger] = [:]
	static var loggers: [String: MYLogger] {
		get { loggersLock.withLock { _loggers } }
		set { loggersLock.withLock { _loggers = newValue } }
	}
	private let logger: String
	let level: LevelHolder = LevelHolder(level:.info)
	init( logger: String) {
		self.logger = logger
		level.level = .info
		Self.loggersLock.withLock { Self._loggers[logger] = self }
	}
	init( logger: String, level: LogLevel = .info ) {
		self.logger = logger
		self.level.level = level
		Self.loggersLock.withLock { Self._loggers[logger] = self }
	}
	/// Whether a line at `level` would be written: at or above the
	/// logger's level.
	func isLoggable(_ level: LogLevel ) -> Bool {
		level >= self.level.level
	}
	static func setLogging( _ how: Bool ) {
		areLogging = how
	}
	
	static func resetAllLogging() {
		Self.loggers.values.forEach() { $0.resetLogging() }
	}
	func setLevel(_ level: LogLevel ) {
		self.level.setLevel(level)
	}
	func resetLogging() {
		fileLock.lock(); defer { fileLock.unlock() }
		fileBytes = 0
		try? FileManager.default.removeItem(at: rotatedFileURL())
		do {
			try FileManager.default.removeItem(at: getFileURL())
		} catch {
			print("\(logger): Error resetting log file: \(error)")
		}
	}
	// SwiftUI binding helper for the static areLogging property
	static var areLoggingBinding: Binding<Bool> {
		Binding(
			get: { areLogging },
			set: { areLogging = $0 }
		)
	}

	// MARK: - Logging
	func getFileURL() -> URL {
		// Use the app's Documents directory in the sandbox
		Self.logDirectory.appendingPathComponent("\(logger).log")
	}

	/// The previous generation, kept for one rotation so a problem that
	/// straddles the cut isn't lost.
	func rotatedFileURL() -> URL {
		Self.logDirectory.appendingPathComponent("\(logger).1.log")
	}

	private static let logDirectory: URL =
		FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!

	// MARK: - File limits
	//
	// Log files used to grow forever — four months and 11 MB for the audio
	// handler alone. Every limit below is enforced by discarding the oldest
	// lines; nothing is ever allowed to accumulate.

	/// One logger's file. Past this it becomes <name>.1.log (replacing the
	/// previous one) and a fresh file starts, so a logger holds at most two
	/// files on disk.
	static let maxFileBytes: UInt64 = 2 * 1024 * 1024
	/// Every log file together. Checked at launch and after each rotation;
	/// the least recently written go first.
	static let maxTotalBytes: UInt64 = 20 * 1024 * 1024
	/// Nothing older than this survives a launch.
	static let maxAge: TimeInterval = 7 * 24 * 60 * 60

	/// Serializes this logger's file writes — loggers are called from the
	/// audio, network and main threads at once.
	private let fileLock = NSLock()
	/// Bytes in the current file, so the cap costs an addition per line
	/// rather than a stat. nil until the first write reads the real size.
	nonisolated(unsafe) private var fileBytes: UInt64?
	private static let pruneLock = NSLock()

	/// File I/O runs here, off the caller's thread (main, audio, network)
	/// so no logging call waits on the disk. Serial: lines stay in order,
	/// and each append opens, writes and closes its handle in one step.
	private static let writeQueue = DispatchQueue(label: "org.wonderly.MSeven.M17Logger.write", qos: .utility)

	private func writeToFile(_ entry: String) {
		Self.writeQueue.async { [self] in
			guard let data = entry.data(using: .utf8) else { return }
			if appendCapped(entry, bytes: UInt64(data.count)) {
				// Outside fileLock: pruning takes every logger's lock, this
				// one included.
				Self.pruneLogFiles()
			}
		}
	}

	/// Append under fileLock, rotating first if the line would pass the
	/// cap. Returns whether it rotated.
	private func appendCapped(_ entry: String, bytes: UInt64) -> Bool {
		fileLock.lock(); defer { fileLock.unlock() }
		let url = getFileURL()
		let fm = FileManager.default
		var size = fileBytes ?? ((try? fm.attributesOfItem(atPath: url.path)[.size] as? UInt64) ?? 0)
		var rotated = false
		if size + bytes > Self.maxFileBytes {
			try? fm.removeItem(at: rotatedFileURL())
			do {
				try fm.moveItem(at: url, to: rotatedFileURL())
			} catch {
				// Can't keep the old generation — still never exceed the cap.
				print("\(logger): log rotation failed, discarding: \(error)")
				try? fm.removeItem(at: url)
			}
			size = 0
			rotated = true
		}
		do {
			try entry.appendToFile(url: url)
			size += bytes
		} catch {
			print("Failed to write to log file: \(error)")
		}
		fileBytes = size
		return rotated
	}

	/// Enforce the age and total-size limits across every log file.
	/// Called at launch and after each rotation.
	static func pruneLogFiles() {
		pruneLock.lock(); defer { pruneLock.unlock() }
		let fm = FileManager.default
		let keys: [URLResourceKey] = [.contentModificationDateKey, .fileSizeKey]
		guard let urls = try? fm.contentsOfDirectory(at: logDirectory, includingPropertiesForKeys: keys) else { return }
		var files: [(url: URL, date: Date, size: UInt64)] = urls
			.filter { $0.pathExtension == "log" }
			.compactMap { url in
				guard let v = try? url.resourceValues(forKeys: Set(keys)) else { return nil }
				return (url, v.contentModificationDate ?? .distantPast, UInt64(v.fileSize ?? 0))
			}
			.sorted { $0.date < $1.date }
		let cutoff = Date().addingTimeInterval(-maxAge)
		var total = files.reduce(0) { $0 + $1.size }
		var removed = 0
		while let oldest = files.first, oldest.date < cutoff || total > maxTotalBytes {
			try? fm.removeItem(at: oldest.url)
			total -= oldest.size
			files.removeFirst()
			removed += 1
		}
		if removed > 0 {
			// A logger whose current file was just deleted re-reads its
			// size on its next write.
			loggers.values.forEach { $0.forgetFileSize() }
			print("M17Logger: pruned \(removed) log file(s), \(total / 1024) KB remain")
		}
	}

	private func forgetFileSize() {
		fileLock.lock(); defer { fileLock.unlock() }
		fileBytes = nil
	}
	
	func warning( _ error: Error, message: @autoclosure () -> String ) {
		if level.level <= .warning {
			logWithLevel( .warning, message: "\(message()): \(error)" )
		}
	}
	
	func error( _ error: Error, message: @autoclosure () -> String ) {
		if level.level <= .error {
			logWithLevel( .error, message: "\(message()): \(error)" )
		}
	}

	// MARK: - Closure-based logging (lazy evaluation to avoid string construction overhead)
	func log(_ level: LogLevel, _ messageBuilder: @autoclosure () -> String) {
		if self.level.level <= level {
			logWithLevel(level, message: messageBuilder())
		}
	}

	// MARK: - Closure-based logging (lazy evaluation to avoid string construction overhead)
	func log(_ messageBuilder: @autoclosure () -> String) {
		if level.level <= .info {
			logWithLevel(.info, message: messageBuilder())
		}
	}

	func fine(_ messageBuilder: @autoclosure () -> String) {
		if level.level <= .fine {
			logWithLevel(.fine, message: messageBuilder())
		}
	}
	
	func finer(_ messageBuilder: @autoclosure () -> String) {
		if level.level <= .finer {
			logWithLevel(.finer, message: messageBuilder())
		}
	}
	
	func finest(_ messageBuilder: @autoclosure () -> String) {
		if level.level <= .finest {
			logWithLevel(.finest, message: messageBuilder())
		}
	}
	
	func info(_ messageBuilder: @autoclosure () -> String) {
		if level.level <= .info {
			logWithLevel(.info, message: messageBuilder())
		}
	}
	
	func warning(_ messageBuilder: @autoclosure () -> String) {
		if level.level <= .warning {
			logWithLevel(.warning, message: messageBuilder())
		}
	}
	
	func error(_ messageBuilder: @autoclosure () -> String) {
		if level.level <= .error {
			logWithLevel(.error, message: messageBuilder())
		}
	}

	/// One formatter for every line — creating a DateFormatter per log
	/// call is expensive, and DateFormatter is thread-safe for formatting.
	private static let timestampFormatter: DateFormatter = {
		let f = DateFormatter()
		f.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"
		return f
	}()

	func logWithLevel(_ logLevel: LogLevel, message: String) {
		// Check if logging this level
		if( logLevel < self.level.level) {
			return
		}
		// Everything past the level check runs for every line, so each
		// piece is only paid for when something will read it.
		LogViewModel.record(level: logLevel, name: logger, message: message)
		// stdout goes nowhere outside a debugging session.
		if Self.isDebuggerAttached {
			print("\(logger) [\("\(logLevel)".uppercased())]: \(message)")
		}
		if Self.areLogging {
			let timestamp = Self.timestampFormatter.string(from: Date())
			writeToFile("\(timestamp) \(logger) [\(logLevel)]: \(message)\n")
		}
	}
}

// Helper extension for file logging
extension String {
    func appendToFile(url: URL) throws {
        if FileManager.default.fileExists(atPath: url.path) {
            let fileHandle = try FileHandle(forWritingTo: url)
            defer {
                do {
                    try fileHandle.close()
                } catch {
                    // Ignore close errors
                }
            }
            // Synchronous, under the caller's lock: the defer closes the
            // handle on return, and the throwing calls report errors
            // instead of raising an uncatchable ObjC exception.
            try fileHandle.seekToEnd()
            if let data = self.data(using: .utf8) {
                try fileHandle.write(contentsOf: data)
            }
        } else {
            try self.write(to: url, atomically: true, encoding: .utf8)
        }
    }
}


class LogViewModel : ObservableObject {
    @Published var logEntryCount: Int = 0
    @Published var logText: String = ""

    // MARK: - Recording (every log line, any thread)
    //
    // A fixed ring, written under a lock: one slot assignment per line.
    // It used to hop to main for every line, re-split the whole 1000-line
    // text there and publish two @Published changes — from launch, in the
    // background, whether or not anyone had the viewer open. Nothing is
    // formatted and nothing is published here; the viewer builds text
    // from the ring only while it is on screen.

    private static let capacity = 1000
    private static let ringLock = NSLock()
    nonisolated(unsafe) private static var ring = [(level: LogLevel, name: String, message: String)?](repeating: nil, count: capacity)
    nonisolated(unsafe) private static var next = 0
    nonisolated(unsafe) private static var stored = 0
    /// Bumped on every write and clear, so the viewer can tell when a
    /// refresh has nothing new.
    nonisolated(unsafe) private static var generation = 0

    static func record(level: LogLevel, name: String, message: String) {
        ringLock.lock()
        ring[next] = (level, name, message)
        next = (next + 1) % capacity
        stored = min(stored + 1, capacity)
        generation &+= 1
        ringLock.unlock()
    }

    /// The retained lines, oldest first.
    private static func snapshot() -> (lines: [(level: LogLevel, name: String, message: String)], generation: Int) {
        ringLock.lock(); defer { ringLock.unlock() }
        let start = (next - stored + capacity) % capacity
        let lines = (0..<stored).compactMap { ring[(start + $0) % capacity] }
        return (lines, generation)
    }

    // MARK: - Viewer (main thread, only while visible)

    private var shownGeneration = -1
    private var refreshTimer: Timer?

    /// Start pulling from the ring. Twice a second is plenty for reading.
    func startRefreshing() {
        refresh()
        guard refreshTimer == nil else { return }
        refreshTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            self?.refresh()
        }
    }

    func stopRefreshing() {
        refreshTimer?.invalidate()
        refreshTimer = nil
    }

    private func refresh() {
        let snap = Self.snapshot()
        guard snap.generation != shownGeneration else { return }
        shownGeneration = snap.generation
        logEntryCount = snap.lines.count
        logText = snap.lines
            .map { "\($0.name) [\("\($0.level)".uppercased())]: \($0.message)" }
            .joined(separator: "\n")
    }

    func clearLogs() {
        Self.ringLock.lock()
        Self.ring = Array(repeating: nil, count: Self.capacity)
        Self.next = 0
        Self.stored = 0
        Self.generation &+= 1
        Self.ringLock.unlock()
        refresh()
    }

    /// Save current logs to Documents folder with timestamp
    func saveLogsToFile() -> URL? {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd_HH-mm-ss"
        let timestamp = formatter.string(from: Date())
        let filename = "MSeven_log_\(timestamp).txt"

        let documentsURL = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
        let fileURL = documentsURL.appendingPathComponent(filename)

        do {
            try logText.write(to: fileURL, atomically: true, encoding: .utf8)
            print("📝 Saved \(logEntryCount) log entries to \(fileURL.lastPathComponent)")
            // Clean up old log files, keep only the 5 most recent
            cleanupOldLogFiles(in: documentsURL, keepCount: 5)
            return fileURL
        } catch {
            print("❌ Failed to save logs: \(error)")
            return nil
        }
    }

    /// Remove old log files, keeping only the most recent ones
    private func cleanupOldLogFiles(in directory: URL, keepCount: Int) {
        let fileManager = FileManager.default
        do {
            let files = try fileManager.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.creationDateKey])
            let logFiles = files.filter { $0.lastPathComponent.hasPrefix("MSeven_log_") && $0.pathExtension == "txt" }

            if logFiles.count > keepCount {
                // Sort by creation date, oldest first
                let sorted = logFiles.sorted { url1, url2 in
                    let date1 = (try? url1.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? Date.distantPast
                    let date2 = (try? url2.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? Date.distantPast
                    return date1 < date2
                }
                // Delete oldest files
                let toDelete = sorted.prefix(logFiles.count - keepCount)
                for file in toDelete {
                    try fileManager.removeItem(at: file)
                    print("🗑️ Deleted old log: \(file.lastPathComponent)")
                }
            }
        } catch {
            print("⚠️ Cleanup error: \(error)")
        }
    }
}
