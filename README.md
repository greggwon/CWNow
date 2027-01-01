# CWnow

CWnow is a macOS app that turns the Morse code (CW) your radio receives into text, and sends the text you type as Morse code. It connects to the radio over USB for audio, tuning and keying.

It is made for real signals: weak, fading, and sent by hand with uneven timing.

> **Radio support:** only the **Yaesu FTX-1** has been tried with a real radio. The others in the list were built from the makers' documents and tested only against a simulated radio. See [Radios](#radios).

## Before you start

- **CWnow needs macOS 15 (Sequoia) or later.**
- **Only the Yaesu FTX-1 has been tested.** Treat every other radio as an experiment: receive first, then send into a dummy load.
- **On Yaesu radios, including the FTX-1, sending replaces what is in keyer memory 3.** It is not put back. Keep messages you want to save in another memory.
- **Some radios have limits of their own.** See [Known limits](#known-limits).

## What it does

**The button bar** above the list of frequencies holds the main actions:

| Button | What it does |
|---|---|
| **+** | Keeps the radio's frequency and mode, with your messages, in the list below. **Store**, beside the messages, does the same |
| **Ear** | Chooses what to listen to: the radio, a microphone or a recording. Also has **Send Poor Copy** |
| **Speaker** | Reads the received text aloud, or not |
| **Stethoscope** | **Check My Radio** |
| **Gear** | Settings |

Hiding the sidebar hides the bar as well. Settings is also in the **CWnow** menu, and Check My Radio and Send Poor Copy are in the **Help** menu.

**Receiving**
- Decodes every station it hears in the passband, up to 8, each in its own row with callsign, tone and speed.
- Follows each sender's speed, from about 6 to 50 WPM.
- Reads recent code again as more arrives, so the newest few words can still change. Text appears about a second after it was sent.

**Sending**
- Holds up to 10 messages, each with its own Send button.
- **`<call>` and `<rst>`** in a message are filled in when you send it: the callsign of the station that sent last, and a report on its last over. What will be sent is shown beside the message. To answer another station, click the number of its row.
- **`<mycall>`, `<name>`, `<qth>`, `<rig>`, `<antenna>` and `<powerout>`** are your own details. Enter them once under **CWnow > Settings… > My Station**. With an FTX-1, leave the power empty to send what the radio is set to.
- **`<num>`** is the number in the **QSO#** box, for contests that count contacts. Type it or use the arrows. It is kept between launches. **`<+num>`** sends the same number, and the box then goes up by one once the whole message is sent.
- **`<lastnum>`** is the number you sent last, to repeat it when they ask `NR?`.
- **`<state>` and `<zone>`** are your state and CQ zone, also from **My Station**.
- **CW Event:** choose a contest or event, then **Set TX Prompts** replaces the messages with the usual ones for it. Choose **None** to get your own messages back. When CWnow hears an event being called, it shows its name with a **Use** button.
- **`<time>`** is the hour when the message goes out, such as `15UTC`.
- **Add Message** puts a ready-made message, such as a CQ, a first over or a goodbye, in the first empty row. It never replaces one of yours.
- **Not in CW mode?** Send changes the radio to CW-L from LSB, or CW-U from any other mode. From SSB it also tunes to the frequency of the station you are answering. The radio stays in CW afterwards.
- **Speed:** CQ goes out at **Max wpm**. Anything else matches the station whose callsign is in the message, or the one heard last, up to Max wpm.
- **Wait for turn:** if they are still sending when you press Send, the message waits until they stop, for up to 15 seconds. Press again to cancel.
- **Type to Send:** sends words as you type them, without waiting for a turn. With **Space**, each word goes out at the space after it. With **Return**, everything typed goes out at once. Words leave the box as they are sent. Pasted text always waits for Return. Esc stops and empties the box.
- **CW Sched:** lists W1AW code practice and CW events for the next days, and tunes the radio to them. The list comes from `https://wonderly.org/cwnow/events.json`. In Settings > Schedule you can choose another web address or a file, and save a copy to edit. While the radio is on the frequency of something scheduled now, the QSOs tab says so above the rows. W1AW, for one, may go a quarter of an hour without sending its callsign.
- **POTA SOTA:** lists the CW stations now on the air from parks, as reported on pota.app, with the bearing and distance to each, and tunes the radio to them. Sort them by newest or nearest, and choose a band. **Find Signals** listens for each station on the band the radio is on, up to 15 seconds each, and marks those whose callsign it hears, those where it hears other Morse code, and those that are quiet, which may only be listening. **Heard:** in the row shows every character it read there, even if it makes no sense. Stations in your log for today, by UTC as parks are counted, are marked **Worked today**, or with the band if it was another one. **Likely worked** means that you logged a park on that frequency under another callsign. It starts with those it has not tried yet, then those that were quiet, then those it heard, and ends with those you worked today. It does not transmit. It tunes back afterward, also when you press Stop; tuning or sending yourself ends it where you are. Bearings are from true north and need your grid square in Settings > My Station; CWnow fills it in from your callsign if it can. It asks pota.app once a minute while the tab is open. SOTA spots are not included.
- **Filter:** Wide, Medium or Narrow above the rows sets the receive filter in the radio: 800, 500 or 250 Hz, or the nearest it has. It shows in CW, for radios that can be told their filter width. Narrow helps with a weak station once it is tuned to your usual tone; stations further away are then not heard or decoded.
- **Listen without a radio cable:** the ear in the button bar chooses between the radio, a microphone or other audio input, and a recording, which is played aloud while CWnow reads it. This suits practice sessions on VHF and UHF radios: put the speaker near the microphone. Tones from about 450 to 1000 Hz read best. There is no radio to control, so sending and tuning are off.
- **Send Poor Copy:** under the ear in the button bar, and in the Help menu. It makes one zip file of the last 2, 5 or 10 minutes: the audio, what was read, and a note on what was really sent. Settings > Recordings chooses whether radio audio is kept on disk, and deletes it.
- **Check My Radio:** the stethoscope in the button bar, and in the Help menu, for helping with radios that have not been tested. It asks the chosen radio about its settings and makes a report you can copy or save. It only reads: it changes nothing in the radio and does not transmit. Reception stops meanwhile.
- **Stop** ends a message that is going out.

- **Read aloud:** the speaker in the button bar. **After Each Over** speaks once the other station stops, so you can copy the code by ear first and then hear whether you were right. **As Words Settle** follows a few words behind, and suits long bulletins, which have no overs. Callsigns are spoken in phonetics, and doubtful words as "unclear". Abbreviations can be said in full or as sent. If CWnow listens by microphone, use headphones, or it will hear the voice.
- **Look up a callsign:** double-click it in the decoded text. The QRZ box shows that station, with a link to its page, and stays with it while the callsign is selected.

**Logging and frequencies**
- Click a callsign to log the contact. The comment is filled in with what was sent and received. If no callsign was recognised, the row shows **Log…** instead.
- Each contact also has room for the reports and exchange both ways, and the other station's name and state. The reports, exchange and state are filled in if the text tells them. They are guesses, so check them before you log.
- **Export Log**, on the Logs tab, saves an ADIF file for Logbook of The World (LoTW), QRZ or another logging program. **New Contacts** are those not exported yet, or changed since. For LoTW, sign and upload the file with ARRL's TQSL program. Contacts in data modes or outside the bands are left out.
- **+** or **Store** keeps a frequency, its mode and your messages in the sidebar. Click the entry to go back to them.

## Reading the display

| You see | It means |
|---|---|
| `CAPITALS` | Read with confidence |
| `small letters` | Doubtful |
| `W1ABC(?)` | A callsign that may be wrong |
| `‖` | The station stopped sending there |
| Red row | The message is being sent |
| Orange row | The message is waiting for its turn |

## Getting started with the FTX-1

If you have a message in the radio's **keyer memory 3**, move it to another memory first. CWnow uses memory 3 to send.

1. Connect the radio by USB, turn it on and choose a CW mode.
2. Open `CWnow/CWnow.xcodeproj` in Xcode and press Run.
3. Allow microphone access when macOS asks. Your radio's audio reaches the Mac as a microphone, so macOS shows the microphone indicator while CWnow listens to it. The Mac's own microphone is used only if you choose it.
4. The status line shows the frequency once it is connected.

The app finds the FTX-1's ports by itself. See [radios/yaesu.md](radios/yaesu.md#ftx-1) for the radio's settings.

## Using another radio

1. Read your radio's page below and check its menu settings **before** you connect. On some radios, opening the port can key the transmitter.
2. Choose **CWnow > Settings…**, then the radio, CAT port, audio input and CAT speed. The speed must match the radio's menu.
3. Press **Use This Radio**.
4. Receive only at first. Check that the frequency is right, that tuning works and that text appears.
5. Before sending, connect a **dummy load** and set low power. Then turn on **Allow transmitting**, send something short, and try Stop. Keep a hand on the radio's power switch.

## Radios

"Send" means the radio has a CAT command that takes text and sends it as Morse code.

| Maker | Receive, tune and send | Receive and tune only |
|---|---|---|
| [Yaesu](radios/yaesu.md) | **FTX-1 (tested)**, FT-710, FT-991A, FT-991, FT-891, FTDX10, FTDX101D/MP, FTDX3000 | |
| [Icom](radios/icom.md) | IC-7300, IC-7300MK2, IC-705, IC-7610, IC-9700, IC-7100, IC-7600, IC-7850/7851 | IC-7200 |
| [Xiegu](radios/xiegu.md) | | X6100, X6200, G90, X5105 |
| [Kenwood](radios/kenwood.md) | TS-590S, TS-590SG, TS-890S, TS-990S, TS-480 | |
| [Elecraft](radios/elecraft.md) | K3/K3S, K4, KX2/KX3 | |
| [QRP Labs](radios/qrp-labs.md) | QMX | |

FlexRadio (over the network) and radios run through Hamlib's `rigctld` were looked into but not built.

### True for every radio except the FTX-1

- **Transmitting is off** until you turn on **Allow transmitting**.
- **You choose** the CAT port and audio input yourself.
- **The radio is checked** when it connects, so commands do not go to the wrong model. A few models give the same answer; their pages say which.
- **No transmit-on command is used.** In CW it held a steady carrier on the FTX-1. Text goes to the radio's own keyer instead.
- **Break-in** is turned on before sending if it is off, where the radio allows it. It is left on.
- **Keyer speed** is put back after each message.
- **Power and SWR are not shown.** Watch the radio's meters.
- **Filter width** is read back after each change, and an error is shown if the radio did not take it. If a radio does not answer, the choice is not shown.
- **CW pitch:** Yaesu radios are asked for it. For the others the app assumes 650 Hz and listens 250 Hz to either side.
- **Serial format** is 8 data bits, no parity, 1 stop bit.

## Known limits

| Radio | Limit | What to do |
|---|---|---|
| All Yaesu | Sending replaces keyer memory 3 | Keep your own messages in another memory |
| Yaesu FT-991A, FT-991, FT-891, FTDX10, FTDX101, FTDX3000 | Stop takes effect after the piece being sent, about 8 characters | Keep messages short |
| All Kenwood | 4800 baud does not work: the radio expects 2 stop bits and the app uses 1 | Use 9600 or faster, in the radio and in the app |
| Icom IC-9700 | The 1.2 GHz band cannot be tuned from the app | Tune it at the radio. Reading the frequency and receiving there have not been tested |
| Icom IC-7600 | Sending needs firmware 1.11 or later | Update the radio's firmware |
| Icom IC-7200, all Xiegu | No command for sending text was found | Receive and tune only |
| All Xiegu, QRP Labs QMX | No command for setting the filter width was found | Set it at the radio |
| Elecraft K4, KX2/KX3 and QRP Labs QMX | The app cannot turn break-in on | Turn it on at the radio |
| All except the FTX-1 | Power and SWR are not shown | Watch the radio's meters |

## Files the app keeps

The last two hours of receive audio and a log of what was decoded and sent are kept in:

    ~/Library/Containers/org.wonderly.ham.CWnow/Data/Library/Application Support/Recordings

Times are in UTC. They are there for checking doubtful copy afterwards.

## Controlling the radio from other programs

Only one program can hold the CAT port, so CWnow passes commands on. Programs on the same Mac can connect to `127.0.0.1`, port `4540`:

    printf 'FA;' | nc -w 1 127.0.0.1 4540

Commands that would transmit are refused. With radios other than the FTX-1, only the frequency, mode and identity can be read, and Icom and Xiegu radios are not available this way.

## Source code

| Folder | Contents |
|---|---|
| `CWnow/` | The app: windows, log and stored frequencies |
| `FTX1Kit/Sources/MorseKit` | The Morse decoder |
| `FTX1Kit/Sources/FTX1Kit` | Radio control, audio and recording |
| `FTX1Kit/Sources/ftx1-tool` | Command-line tool for testing |
| `FTX1Kit/Tests` | Tests, including some off-air recordings |

Run the tests with:

    cd FTX1Kit && swift test

To add a radio, start with `RadioModel` in `Transceiver.swift`. A radio that uses one of the existing command languages mostly needs a new entry there; the commands themselves are in `CATRadio.swift`.
