//
//  QRZInfo.swift
//  CWnow
//
//  Created by gregg on 12/26/26.
//

import FTX1Kit
import SwiftUI

/// The pictures, name and place of a station, from QRZ.
struct QRZInfo : View {
    @Binding var station: String
    /// The station looked up, a moment after `station`.
    @State private var shown = ""
    @State private var found: QRZStation?
    @State private var images: StationImages?
    /// The one that comes with the login. The station's page is then loaded only on a click.
    @State private var spare: CGImage?
    /// Shown while there is no picture: why not.
    @State private var message = ""

    var body: some View {
        VStack(spacing: 2) {
            if let u = URL(string: "http://qrz.com/db/\(station)"), station != "" {
                Link("QRZ for \(station)",destination: u)
            }
            Group {
                if let images {
                    StationPictures(images: images, spare: spare)
                } else if let spare {
                    Image(decorative: spare, scale: 1)
                        .resizable()
                        .scaledToFit()
                        .help("Click for more pictures from the QRZ page")
                        .onTapGesture { showPage() }
                } else {
                    if station != "" || message != "" {
                        Text(message)
                    } else {
                        Text("No Station Available")
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            if !shown.isEmpty {
                Text([shown, found?.name ?? ""].filter { !$0.isEmpty }.joined(separator: "  "))
                    .bold()
                    .lineLimit(1)
                Text([found?.place ?? "", found?.grid ?? ""].filter { !$0.isEmpty }.joined(separator: "  "))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .font(.caption)
        .multilineTextAlignment(.center)
        .minimumScaleFactor(0.7)
        .padding(4)
        .frame(width: 212, height: 212)
        //.border(.secondary, width: 0.5)
        .overlay {
            RoundedRectangle(cornerRadius: 10)
                .stroke(.primary, lineWidth: 1)
        }
        .cornerRadius(6)
        // A new station cancels the search for the one before.
        .task(id: "\(station) \(QRZAccount.shared.logins) \(QRZAccount.shared.username)") { await look() }
    }

    private func look() async {
        // Until the callsign has settled: it may still be corrected.
        if !station.isEmpty { try? await Task.sleep(for: .seconds(3)) }
        guard !Task.isCancelled else { return }
        (shown, found, images, spare, message) = (station, nil, nil, nil, "")
        guard !station.isEmpty else {
            if !QRZAccount.shared.hasAccount { message = QRZError.noAccount.localizedDescription }
            return
        }
        message = "Looking up \(station)…"
        do {
            let answer = try await QRZAccount.shared.station(station)
            guard !Task.isCancelled else { return }
            guard let answer else {
                message = "\(station) is not on QRZ.\nMaybe it was misread."
                return
            }
            found = answer
        } catch {
            // No page either: the callsign may be misread.
            guard !Task.isCancelled else { return }
            message = error.localizedDescription
            return
        }
        // The name is then from elsewhere. Without QRZ there is no telling whether there are pictures.
        if let problem = found?.problem {
            message = problem.localizedDescription
            return
        }
        if found?.isOnQRZ == false {
            message = "\(station) is not on QRZ."
            return
        }
        if found?.hasNoImage == true {
            message = "\(station) has no picture on QRZ."
            return
        }
        message = ""
        if let url = found?.image {
            let image = await QRZAccount.shared.picture(at: url)
            guard !Task.isCancelled else { return }
            spare = image
            if image == nil { message = "The picture of \(station) could not be downloaded." }
            return
        }
        // In a pile-up most stations are gone by then.
        try? await Task.sleep(for: .seconds(7))
        guard !Task.isCancelled else { return }
        showPage()
    }

    private func showPage() { images = StationImages.getImages(for: QRZLookup.homeCall(shown)) }
}

/// The pictures on a station's page. A click shows the next one.
private struct StationPictures : View {
    @ObservedObject var images: StationImages
    @ObservedObject private var service = QRZImageService.shared
    let spare: CGImage?

    init(images: StationImages, spare: CGImage?) {
        self.images = images
        self.spare = spare
    }

    var body: some View {
        if let picture = images.currentImage ?? spare {
            Image(decorative: picture, scale: 1)
                .resizable()
                .scaledToFit()
                .overlay(alignment: .bottomTrailing) {
                    if images.urls.count > 1 {
                        Text("\(images.currentIndex + 1)/\(images.urls.count)")
                            .padding(.horizontal, 4)
                            .background(.ultraThinMaterial, in: Capsule())
                            .padding(3)
                    }
                }
                .onTapGesture { images.next() }
        } else if images.isLoading {
            ProgressView().controlSize(.small)
        } else if service.isNotRegistered(images.callsign) {
            Text("\(images.callsign) is not on QRZ.")
        } else if images.isPageKnown {
            Text(images.urls.isEmpty ? "\(images.callsign) has no picture on QRZ." : "The pictures of \(images.callsign) could not be downloaded.")
        } else if service.isPaused, let until = service.pausedUntil {
            Text("Your QRZ login does not say whether \(images.callsign) has a picture, and QRZ did not let CWnow load its web page. Next try after \(until.formatted(date: .omitted, time: .shortened)).")
        } else if service.isAtHourlyLimit {
            Text("CWnow has loaded enough QRZ pages for this hour.")
        } else {
            Text("The QRZ page of \(images.callsign) could not be loaded.")
        }
    }
}
