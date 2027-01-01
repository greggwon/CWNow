//
//  EventView.swift
//  CWnow
//
//  Created by gregg on 12/28/26.
//

import SwiftUI
import SwiftData
import CoreLocation

enum CWEvent : String {
    /// No event: the user's own messages.
    case none
    case qso,sst,mst,cwt,naqp,rac,wpx,cqww,test,pota
    
    static func eventType(which : String) -> CWEvent {
        switch which {
        case "QSO": return .qso
        case "SST": return .sst
        case "MST": return .mst
        case "CWOPS", "CWT": return .cwt
        case "NAQP": return .naqp
        case "RAC": return .rac
        case "WPX": return .wpx
        case "WW": return .cqww
        case "TEST": return .test
        case "POTA": return .pota
        default: return .qso
        }
    }
}

struct EventView : View {
    var forEvent : CWEvent
    var settings : (_ num: Int, _ prompt: String) -> Void
    var body : some View {
        HStack {
            switch( forEvent ) {
            case .none: EmptyView()
            case .qso: QSOEvent()
            case .sst: SSTEvent()
            case .mst: MSTEvent()
            case .cwt: CWOPSEvent()
            case .naqp: NAQPEvent()
            case .rac: RACEvent()
            case .wpx: WPXEvent()
            case .cqww: WWEvent()
            case .test: TESTEvent()
            case .pota: POTAEvent()
            }
            Spacer()
            Button("Set TX Prompts") { setPrompts() }
                .disabled(forEvent == CWEvent.none)
                .help("Replaces all messages with those for this event. Choose None to get your own back.")
        }
        // Choosing None is enough to get them back.
        .onChange(of: forEvent) { if forEvent == CWEvent.none { setPrompts() } }
        .frame(maxWidth:.infinity)
        .padding(6)
            .border(.primary, width: 1)
    }

    private func setPrompts() {
        if forEvent != CWEvent.none { CWReceiver.shared.beginEventPrompts() }
        // Mostly: answer their CQ, then your exchange, then a repeat of it, and last your own CQ.
        switch( forEvent ) {
        case .none: CWReceiver.shared.restoreOwnMessages()
        case .qso:
            settings( 0, "CQ CQ CQ DE <mycall> <mycall> K")
            settings( 1, "<call> DE <mycall> NM <name> NR <num> BK")
            settings( 2, "<mycall> <mycall> K")
            settings( 3, "HW <rig> ON <antenna> <powerout> out 73 K")
            settings( 4, "<call> DE <mycall> NM <name> <num> K")
            settings( 5, "<call> DE <mycall> TU 73")
        case .sst:
            settings( 0, "<mycall>")
            settings( 1, "<name> <state>")
            settings( 2, "<name> <name> <state> <state>")
            settings( 3, "CQ SST <mycall> <mycall>")
        case .mst:
            settings( 0, "<mycall>")
            settings( 1, "<name> <+num>")
            settings( 2, "<lastnum> <lastnum>")
            settings( 3, "CQ MST <mycall> <mycall>")
        case .cwt:
            settings( 0, "<mycall>")
            settings( 1, "<name> <state>")
            settings( 2, "<name> <name> <state> <state>")
            settings( 3, "CQ CWT <mycall> <mycall>")
        case .naqp:
            settings( 0, "<mycall>")
            settings( 1, "<name> <state>")
            settings( 2, "<name> <name> <state> <state>")
            settings( 3, "CQ NA <mycall> <mycall>")
        case .rac:
            settings( 0, "<mycall>")
            settings( 1, "5NN <+num>")
            settings( 2, "<lastnum> <lastnum>")
            settings( 3, "CQ RAC <mycall> <mycall>")
        case .wpx:
            settings( 0, "<mycall>")
            settings( 1, "5NN <+num>")
            settings( 2, "<lastnum> <lastnum>")
            settings( 3, "CQ WPX <mycall> <mycall>")
        case .cqww:
            settings( 0, "<mycall>")
            settings( 1, "5NN <zone>")
            settings( 2, "<zone> <zone>")
            settings( 3, "CQ WW <mycall> <mycall>")
        case .test: // What to send depends on the contest: listen first.
            settings( 0, "<mycall>")
            settings( 1, "CQ TEST <mycall> <mycall>")
        case .pota:
            settings( 0, "<mycall>")
            settings( 1, "BK TU UR <rst> <rst> <state> <state> BK")
            settings( 2, "73 TU EE")
        }
    }
}

struct QSOEvent : View {
    var body : some View {
        LinkView(name: "Simple QSO Selected", link: "")
    }
}

struct SSTEvent : View {
    var body : some View {
        LinkView(name: "SST: Slow Speed Test", link: "https://www.k1usn.com/sst.html")
    }
}
struct MSTEvent : View {
    var body : some View {
        LinkView(name: "MST: Medium Speed Test", link: "https://internationalcwcouncil.org/mst-contest/")
    }
}
struct CWOPSEvent : View {
    var body : some View {
        LinkView(name: "CWOP: CW OPS Event", link: "https://cwops.org/cwops-tests/")
    }
}
struct NAQPEvent : View {
    var body : some View {
        VStack {
            LinkView(name: "NAQP: North America QSO Party", link: "https://ncjweb.com/naqp/")
            Text("Make sure to register as Single Operator Assisted!").lineLimit(2)
        }
    }
}
struct RACEvent : View {
    var body : some View {
        LinkView(name: "RAC: Radio Amatuers of Canada", link: "https://www.rac.ca")
    }
}
struct WPXEvent : View {
    var body : some View {
        LinkView(name: "CQ Work All prefixes", link: "https://cqwpx.com")
    }
}
struct WWEvent : View {
    var body : some View {
        LinkView(name: "CQ World Wide", link: "https://cqww.com")
    }
}
struct TESTEvent : View {
    var body : some View {
        VStack {
            LinkView(name: "CQ TEST", link: "http://www.google.com?q=test%20cq%20event")
            LinkView(name: "Contests", link: "https://www.contestcalendar.com")
        }
    }
}
struct POTAEvent : View {
    var body : some View {
        HStack {
            LinkView(name: "Parks on the Air", link: "https://parksontheair.com")
            LinkView(name: "SPOTS", link: "https://pota.app")
            LinkView(name: "Summits On the Air", link: "https://sotawatch.sota.org.uk/en/")
        }
    }
}



struct LinkView : View {
    var name : String
    var link : String
    var body : some View {
        if let u = URL(string: link) {
            Link(name, destination: u)
                .underline()
                .padding(4)
                .overlay {
                    RoundedRectangle(cornerRadius: 8)
                        .stroke(.secondary, lineWidth:1 )
                }
        } else {
            Text(name)
        }
    }
}
