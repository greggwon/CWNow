import Foundation
import MorseKit
import Testing
@testable import FTX1Kit

@Suite struct ADIFTests {
    @Test func writesContacts() {
        let date = Date(timeIntervalSince1970: 1_798_652_554) // 2026-12-30 17:42:34 UTC
        let contact = ADIF.Contact(callsign: "W1AW/4", date: date, hertz: 14_035_000, band: "20m", mode: "CW",
                                   more: [("RST_SENT", "579"), ("NAME", ""), ("COMMENT", "José\nMüller ⏎")])
        let text = ADIF.file(of: [contact, contact], version: "1.1")
        #expect(text.components(separatedBy: "<EOH>").count == 2)
        #expect(text.components(separatedBy: "<EOR>").count == 3)
        #expect(text.contains("<CALL:6>W1AW/4 <QSO_DATE:8>20261230 <TIME_ON:6>174234 <BAND:3>20M <FREQ:9>14.035000 <MODE:2>CW <RST_SENT:3>579 <COMMENT:13>Jose Muller ? <EOR>"))
    }

    @Test func findsWhatWasExchanged() {
        var found = ContactDetails(text: "TX: W5GGW / RX: WU6X 5NN CA TU W1AW/4 SC / TX: W5GGW / RX: W5GGW 5NN SC / TX: W1AW/4 DE W5GGW UR 57N NM Gregg OK BK / RX: TU W1AW/4 SC")
        #expect(found.reportSent == "579")
        #expect(found.reportReceived == "599")
        #expect(found.state == "SC")
        #expect(found.exchangeReceived == "SC")
        #expect(found.exchangeSent == "")
        found = ContactDetails(text: "TX: R R UR 5NN IN OK K / RX: UR 5NN 5NN T12 TU")
        #expect(found.exchangeSent == "OK")
        #expect(found.exchangeReceived == "012")
        #expect(found.state == "")
        #expect(ContactDetails(text: "RX: UR 5NN NM TU").state == "NM")
        // Words, and doubtful letters.
        #expect(ContactDetails(text: "RX: UR 599 OK ES TNX").state == "")
        #expect(ContactDetails(text: "RX: ur 5nn sc").reportReceived == "")
        #expect(ContactDetails(text: "") == ContactDetails(text: "heard 599 SC"))
    }
}
