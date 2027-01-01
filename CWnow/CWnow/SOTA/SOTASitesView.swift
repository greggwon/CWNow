//
//  SOTASitesView.swift
//  CWnow
//
//  Created by gregg on 1/1/27.
//


import SwiftUI
import SwiftData
import CoreLocation


struct SOTASitesView : View {
    @State private var search : String = ""
    @State private var data = SOTAData.shared
    @State private var found : [SOTASite] = []
    @State private var isAskingToReload = false
    let select : (SOTASite) -> Void
    /// More than anybody reads through.
    private static let most = 200
    var body : some View {
        VStack(alignment: .leading) {
            HStack(spacing:4) {
                Text("Search:")
                TextField("SOTA Code", text: $search)
                Button("Reload…", systemImage: "arrow.clockwise") { isAskingToReload = true }
                    .labelStyle(.iconOnly)
                    .disabled(data.loading)
                    .help("Download the list of summits again")
                    .confirmationDialog("Do you really want to download the list of summits again?", isPresented: $isAskingToReload) {
                        Button("Download Again") { Task { await data.loadSOTASites(isFresh: true) } }
                        Button("Cancel", role: .cancel) { }
                    } message: {
                        if let downloaded = data.downloaded {
                            Text("Yours was downloaded on \(downloaded.date.formatted(date: .long, time: .omitted)) and is \(Int64(downloaded.size).formatted(.byteCount(style: .file))). Summits are seldom added or retired, so you rarely need a newer list.")
                        }
                    }
            }
            Group {
                if data.loading {
                    HStack {
                        ProgressView().controlSize(.small)
                        Text("Loading the list of summits…")
                    }
                } else if let problem = data.problem {
                    Text("Could not fetch the list of summits: \(problem)").foregroundStyle(.red)
                } else if found.isEmpty {
                    Text(search.count < 2 ? "\(data.sotaSites.count) summits. Type a code such as W5O, or part of a name." : "No summit matches.")
                } else {
                    Text(found.count > Self.most ? "First \(Self.most) of \(found.count)" : "\(found.count) found")
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 4) {
                    ForEach(data.sotaSites.keys.sorted().prefix(3), id: \.self) { site in
                        
                    }
                    ForEach(found.prefix(Self.most)) { site in
                        SOTASiteView(site: site)
                            .onTapGesture {
                                select(site)
                            }
                    }
                }
            }
        }
        .padding(4)
        .task { await data.loadSOTASites() }
        .task(id: "\(search) \(data.sotaSites.count)") {
            // Until typing stops for a moment.
            try? await Task.sleep(for: .milliseconds(200))
            guard !Task.isCancelled else { return }
            let (search, sites) = (search, data.sotaSites)
            let result = await Task.detached { SOTASite.found(search, in: sites) }.value
            if !Task.isCancelled { found = result }
        }
    }
}

struct SOTASiteView : View {
    let site : SOTASite
    @State private var receiver = CWReceiver.shared
    var color : Color = .green.opacity(0.15)
    var body : some View {
        HStack(alignment: .firstTextBaseline) {
            Group {
                if let link = site.link { Link(site.SummitCode, destination: link) } else { Text(site.SummitCode) }
            }
            .bold()
            .frame(width: 110, alignment: .leading)
            VStack(alignment: .leading) {
                Text(site.SummitName)
                Text("\(site.RegionName), \(site.AssociationName)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            VStack(alignment: .trailing) {
                Text("\(site.AltFt) ft, \(site.Points ?? 0) points")
                if let own = receiver.ownPlace, let place = site.place {
                    Text("\(Place.text(distance: own.distance(to: place))), \(Place.text(bearing: own.bearing(to: place)))")
                        .foregroundStyle(.secondary)
                }
            }
            .font(.caption)
        }
        .padding(4)
        .background(color)
        .cornerRadius(6)
    }
}

#Preview {
    SOTASitesView(select : { site in
        print("selected: \(site.SummitCode)")
    })
}
