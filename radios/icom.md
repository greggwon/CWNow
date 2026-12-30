# Icom

[Back to the README](../README.md)

**None of these has been tried with a real radio.**

| Radio | CI-V address | Sends text | Speed range | CAT speed in the app |
|---|---|---|---|---|
| [IC-7300](#ic-7300) | 94h | Yes | 6–48 WPM | 19200 |
| [IC-7300MK2](#ic-7300mk2) | B6h | Yes | 6–48 WPM | 19200 |
| [IC-705](#ic-705) | A4h | Yes | 6–48 WPM | 19200 |
| [IC-7610](#ic-7610) | 98h | Yes | 6–48 WPM | 19200 |
| [IC-9700](#ic-9700) | A2h | Yes | 6–48 WPM | 19200 |
| [IC-7100](#ic-7100) | 88h | Yes | 6–48 WPM | 19200 |
| [IC-7600](#ic-7600) | 7Ah | Firmware 1.11 or later | 6–48 WPM | 19200 |
| [IC-7850/7851](#ic-7850-and-ic-7851) | 8Eh | Yes | 6–48 WPM | 19200 |
| [IC-7200](#ic-7200) | 76h | **No** | – | 19200 |

## Before you connect

> **Turn USB SEND and USB Keying (CW) off in the radio's menu.** They are often turned on for digital modes. With them on, opening the USB port can key the transmitter. The app keeps RTS and DTR off, but there may be a brief pulse when the port opens.

Then check:

- **CI-V address:** it must be the factory address in the table. There is no setting for another address in the app.
- **CI-V baud rate:** the same as in the app, 19200 to begin with.
- **USB audio output:** on, and carrying the receiver's audio.

## Assumptions for all of them

- **The address is the only identity check.** An Icom radio does not give its model name. The Xiegu X6100 and X6200 answer like the IC-705, so choose the right radio yourself.
- **Text** goes to the radio with command `17`, up to 30 characters at a time. `17 FF` stops it at once.
- **Break-in** must be on for text to go on the air. The app sets it to semi if it is off.
- **Speed** is assumed to be even between the slowest and fastest settings. The end points are in the manual, the steps between are not.
- **CW pitch** is not read. The app assumes 650 Hz, so set the radio's pitch between about 450 and 850 Hz.
- **The number of the USB port** to use is not known for radios that show two. Try the first; if nothing answers, try the other.

## IC-7300

- **CI-V:** if CI-V USB is linked to the REMOTE jack, 19200 is the fastest. Unlinked, it goes up to 115200.
- **USB SEND and USB Keying:** off from the factory.

## IC-7300MK2

- **Two USB ports**, A and B.
- **USB SEND and USB Keying:** off.

## IC-705

- **Address** comes from Hamlib, not from Icom's own document.
- **Two USB ports:** which one carries CI-V was not confirmed.

## IC-7610

- **Address** comes from Hamlib, not from Icom's own document.
- **Two USB ports**, A and B, on USB1.
- **Assumption:** the app works with whichever receiver is selected, normally MAIN.

## IC-9700

- **Two USB ports**, A and B.
- **The 1.2 GHz band cannot be tuned from the app.** It accepts only frequencies below 1000 MHz. 144 and 430 MHz are within its range.
- **On 1.2 GHz,** tune at the radio. Reading the frequency and receiving there have not been tested.

## IC-7100

- **One USB cable** carries CI-V and audio.
- **Address 88h** is also used by the Xiegu G90.

## IC-7600

- **Firmware 1.11 or later is needed to send.** Older firmware rejects the command, and the app shows an error.
- **One USB cable** carries CI-V and audio.

## IC-7850 and IC-7851

- **USB SEND and USB Keying:** off from the factory. Check them for both USB1 and USB2.
- **CI-V USB** goes up to 115200.

## IC-7200

- **Receive and tune only.** The radio has no command for sending text.
- **Not confirmed:** receive audio over USB. The manual describes USB audio only into the radio.

## Not confirmed

- USB audio is documented for the IC-7100, IC-7600 and IC-7850/7851. For the IC-7300, IC-7300MK2, IC-705, IC-7610 and IC-9700 it is widely known, but no manual page was noted.
- What each of these radios does with the transmit command in CW. The app does not use it.

## Sources

[IC-7300](https://www.rigpix.com/icom/ic7300_full_manual_v9.pdf),
[IC-7300MK2](https://www.rigpix.com/icom/ic7300mk2_civ-reference.pdf),
[IC-705](https://www.manualslib.com/manual/2012725/Icom-Ic-705.html),
[IC-7610](https://www.manualslib.com/manual/1339390/Icom-Ic-7610.html),
[IC-9700](https://www.rigpix.com/icom/ic9700_civ_v2.pdf),
[IC-7100](https://www.rigpix.com/icom/ic7100_advanced_manual.pdf),
[IC-7600](https://www.rigpix.com/icom/ic7600_manual.pdf) and its [firmware 1.11 sheet](https://www.qsl.net/ab4oj/icom/ic7600/ic7600fw1_11.pdf),
[IC-7850/7851](https://www.rigpix.com/icom/ic7850-7851_manual.pdf),
[IC-7200](https://www.rigpix.com/icom/ic7200_manual.pdf).
Also [Hamlib](https://github.com/Hamlib/Hamlib), for facts only.

## Filter width

The command is `1A 03`, or `1A 02` on the IC-7200, with a number for the width. Offered: 250, 500 and 800 Hz, which are 04, 09 and 12. It changes the filter in use (FIL1, FIL2 or FIL3), and the radio remembers that.

- **From Icom's manuals:** IC-7300, IC-7300MK2, IC-9700, IC-7600, IC-7850/7851. For the IC-7200 the widths are, and the number `1A 02` comes from Hamlib.
- **Assumed to be the same:** IC-705, IC-7610 and IC-7100.
