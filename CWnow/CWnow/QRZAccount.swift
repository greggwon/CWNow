//
//  QRZAccount.swift
//  CWnow
//

import CoreGraphics
import Foundation
import FTX1Kit
import Observation
import Security

/// The user's QRZ login, and what was looked up with it.
@Observable
final class QRZAccount {
    static let shared = QRZAccount()

    enum Status: Equatable {
        case signedOut, checking
        /// With the end of the subscription, or `non-subscriber`.
        case signedIn(String)
        case failed(String)
    }

    private(set) var status = Status.signedOut
    private(set) var username = UserDefaults.standard.string(forKey: "qrzUsername") ?? ""
    @ObservationIgnored private var lookup = QRZLookup(agent: "CWnow")
    /// Read from the keychain only when it is first needed.
    @ObservationIgnored private var isLoaded = false
    @ObservationIgnored private var pictures: [URL: CGImage?] = [:]

    /// Counts, so that views can look again after a login.
    private(set) var logins = 0

    var hasAccount: Bool { !username.isEmpty }

    /// Tries the login, and keeps it if QRZ accepts it.
    func signIn(username: String, password: String) async {
        let name = username.trimmingCharacters(in: .whitespaces)
        status = .checking
        // Forgets that the same login was refused before.
        await lookup.use(nil)
        await lookup.use(.init(username: name, password: password))
        do {
            let end = try await lookup.logIn()
            if name != self.username { Keychain.remove(self.username) }
            UserDefaults.standard.set(name, forKey: "qrzUsername")
            self.username = name
            isLoaded = true
            logins += 1
            status = Keychain.save(password, for: name) ? .signedIn(end)
                : .failed("Signed in, but the password could not be saved in the keychain. Enter it again next time.")
        } catch {
            status = .failed(error.localizedDescription)
            // Back to the saved login, if any.
            isLoaded = false
            await lookup.use(nil)
        }
    }

    func signOut() async {
        Keychain.remove(username)
        UserDefaults.standard.removeObject(forKey: "qrzUsername")
        username = ""
        status = .signedOut
        await lookup.use(nil)
    }

    /// Nil if QRZ has no such station.
    func station(_ callsign: String) async throws -> QRZStation? {
        if !isLoaded, hasAccount {
            isLoaded = true
            let password = Keychain.password(for: username)
            if password == nil { status = .failed("The password is missing. Enter it again.") }
            await lookup.use(password.map { .init(username: username, password: $0) })
        }
        do {
            let station = try await lookup.station(callsign)
            if let end = await lookup.subscription { status = .signedIn(end) }
            return station
        } catch {
            if case QRZError.refused = error { status = .failed(error.localizedDescription) }
            throw error
        }
    }

    /// Asked for once, also if it fails.
    func picture(at url: URL) async -> CGImage? {
        if let known = pictures[url] { return known }
        // A task of its own, so that the answer is kept even if the view has moved on.
        let search = Task { (try? await URLSession.shared.data(from: url)).flatMap { UprightImage.decode($0.0) } }
        let image = await search.value
        pictures[url] = .some(image)
        return image
    }
}

/// The password is kept in the Mac's keychain, never in the app's settings or logs.
private enum Keychain {
    private static func item(_ username: String) -> [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: "CWnow QRZ", kSecAttrAccount: username]
    }

    static func save(_ password: String, for username: String) -> Bool {
        remove(username)
        var new = item(username)
        new[kSecValueData] = Data(password.utf8)
        return SecItemAdd(new as CFDictionary, nil) == errSecSuccess
    }

    static func password(for username: String) -> String? {
        var query = item(username), found: CFTypeRef?
        query[kSecReturnData] = true
        guard SecItemCopyMatching(query as CFDictionary, &found) == errSecSuccess, let data = found as? Data else { return nil }
        return String(decoding: data, as: UTF8.self)
    }

    static func remove(_ username: String) { SecItemDelete(item(username) as CFDictionary) }
}
