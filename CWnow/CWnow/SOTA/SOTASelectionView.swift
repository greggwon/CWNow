//
//  SOTASelectionView.swift
//  CWnow
//
//  Created by gregg on 1/1/27.
//

import SwiftUI
import SwiftData
import CoreLocation

struct SOTASelectionView : View {
    @State private var selectedSite : SOTASite?
    @Environment(\.modelContext) private var modelContext
    @Query(filter: #Predicate<TrackedSite> { $0.program == "SOTA" }, sort: \TrackedSite.code) private var tracked : [TrackedSite]
    @State private var data = SOTAData.shared
    var body : some View {
        VStack {
            SOTASitesView(select: { site in
                selectedSite = site
            })
            .frame(maxHeight: .infinity)
            .padding(4)
            .overlay {
                RoundedRectangle(cornerRadius: 6)
                    .stroke(.primary, lineWidth:1)
            }
            .padding(4)
            
            VStack(spacing:2) {
                
                if let site = selectedSite {
                    VStack(alignment: .leading, spacing:2) {
                        Text("Selected SOTA site:")
                        SOTASiteView(site:site, color: .orange.opacity(0.2))
                            .overlay {
                                RoundedRectangle(cornerRadius: 6)
                                    .stroke(.primary, lineWidth:2)
                            }
                            .padding(4)
                        HStack {
                            if( !isTracked(site) ) {
                                Button("Track Spots for '\(site.SummitCode)'") {
                                    modelContext.insert(TrackedSite(program: TrackedSite.sota, code: site.SummitCode, name: site.SummitName))
                                }
                            } else {
                                Button("Ignore Spots for '\(site.SummitCode)'") {
                                    for old in tracked where old.code == site.SummitCode { modelContext.delete(old) }
                                }
                            }
                        }
                     }
                } else {
                    Text("No SOTA site selected.")
                    //.font(.title)
                        .foregroundColor(.secondary)
                }
            }
            .frame(maxHeight:100)
            .frame(maxWidth: .infinity)
            .padding(4)
            .overlay {
                RoundedRectangle(cornerRadius: 6)
                    .stroke(.primary, lineWidth:1)
            }
            .padding(4)
            VStack(spacing:4) {
                Text("Tracked SOTA sites:")
                    .frame(maxWidth:.infinity, alignment:.leading)
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 4) {
                        ForEach( tracked ) { t in
                            if let s = data.sotaSites[t.code] {
                                SOTASiteView(site: s, color: .blue.opacity(0.2))
                                    .onTapGesture {
                                        selectedSite = s
                                    }
                            } else {
                                // The list is still loading, or the summit is no longer in it.
                                Text("\(t.code) \(t.name): finding...")
                                    .padding(5)
                                    .frame(maxWidth:.infinity, alignment:.leading)
                                    .background(.red.opacity(0.1))
                                    .overlay {
                                        RoundedRectangle(cornerRadius: 6)
                                            .stroke(.primary, lineWidth:1)
                                    }
                                    .padding(2)
                            }
                        }
                    }
                }.background(Gradient(colors:[.gray.opacity(0.2),.gray.opacity(0.05)]))
            }
            .frame(maxHeight:200)
            .padding(4)
            .overlay {
                RoundedRectangle(cornerRadius: 6)
                    .stroke(.primary, lineWidth:1)
            }
            .padding(4)
        }
    }
    func isTracked(_ site: SOTASite) -> Bool {
        return tracked.contains { $0.code == site.SummitCode }
    }
}

#Preview {
    SOTASelectionView()
        .modelContainer(for: TrackedSite.self, inMemory: true)
}
