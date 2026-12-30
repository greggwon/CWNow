# Yaesu

[Back to the README](../README.md)

> **Sending replaces the message in keyer memory 3, on every Yaesu radio, and does not put it back.** Keep messages you want to save in another memory.

**Only the FTX-1 has been tested.**

| Radio | Status | CAT speed in the app | Identity (`ID;`) | Stop |
|---|---|---|---|---|
| [FTX-1](#ftx-1) | **Tested on a real radio** | 38400 | 0840 | At once |
| [FT-710](#ft-710) | Not tested | 38400 | 0800 | At once |
| [FT-991A](#ft-991a) | Not tested | 38400 | 0670 | After the piece being sent |
| [FT-991](#ft-991) | Not tested | 38400 | 0570 | After the piece being sent |
| [FT-891](#ft-891) | Not tested | 4800 | 0650 | After the piece being sent |
| [FTDX10](#ftdx10) | Not tested | 38400 | 0761 | After the piece being sent |
| [FTDX101D/MP](#ftdx101d-and-ftdx101mp) | Not tested | 38400 | 0681 / 0682 | After the piece being sent |
| [FTDX3000](#ftdx3000) | Not tested | 4800 | 0462 | After the piece being sent |

"CAT speed in the app" is what the app starts with. Set it to match the radio's menu.

## True for all of them

- **Your stored message is overwritten.** The app sends through **keyer memory 3** and does not put back what was there.
- **Use the "Enhanced" USB port for CAT.** The "Standard" port can key the transmitter when it is opened. The app leaves it out of the list when it recognises the radio's USB chip (CP2105), but check before choosing.
- **Break-in** must be on, or the radio only plays the message in its sidetone. The app turns it on.
- **Avoid the transmit command.** On the FTX-1 it holds the key down in CW. The app assumes that it does on the others too, and never sends it.
- **Keyer speed** can be 4 to 60 WPM.

### Assumptions for the untested radios

- **Memory 3 is set to TEXT** in the radio's menu, not MESSAGE. The app checks and corrects this only on the FTX-1.
- **Stored text ends with `}`.** The FT-710 CAT manual requires it. For the others it comes from the operating manuals.

### Assumptions for the radios without a stop command

This applies to the FT-991A, FT-991, FT-891, FTDX10, FTDX101 and FTDX3000.

- **No command to stop a message is documented.** The app sends about 8 characters at a time, so Stop takes effect after the piece being sent.
- **There may be small gaps** between the pieces.
- **Memory 3 is played with `KY8;`.** The CAT manuals are not clear about this. It follows how other programs do it. If the radio sends the wrong message, this is the first thing to check.

## FTX-1

**The only radio tested so far**, with the Optima amplifier.

**Setup**
- Move anything you want to keep out of keyer memory 3.
- Connect one USB cable. Port and audio are found automatically.
- CAT-1 RATE: 38400, the factory setting.
- Set the receive level with the USB output level menu. The volume knob does not change it.

**What the app does before the first message on each connection**
- Turns BK-IN on, MOX off and PC KEYING off, and sets CW memory 3 to TEXT.
- Warns if split or the transmit clarifier is on.

**Known from testing**
- Text is sent in parts of up to 49 characters, because the radio needs the 50th for its end mark. Stop works at once.
- Peak power, SWR meter level and the radio's high-SWR warning are shown after sending. They are parts of the meter's full scale, not watts or an SWR ratio.
- Receive audio is silent while transmitting.

## FT-710

**Setup**
- CAT goes to CAT-1, the Enhanced port. The radio allows 4800 to 115200.
- Set RPTT SELECT and PC KEYING so that RTS and DTR do not key the radio.
- Keyer memory 3: TEXT.

**Assumptions**
- It works like the FTX-1: messages are played with `KY03;` and stopped with `KY00;`. Both are in Yaesu's manual, though Hamlib plays them differently.

**Not confirmed:** the factory CAT speed.

## FT-991A

**Setup**
- Menu 031 CAT RATE: the same speed as in the app.
- Menu 033 CAT RTS: either setting should work, because the app turns RTS on.
- Menu 060 PC KEYING: OFF.
- Keyer memory 3: TEXT. The message menus start at 018, for memory 1.

**Not confirmed:** the factory CAT speed, and how the audio device is named on the Mac.

## FT-991

**Setup**
- As for the [FT-991A](#ft-991a). Its CAT manual gives the menus the same numbers.

**Assumptions**
- Same commands as the FT-991A. The app tells the two apart by identity, so choose the right one.

**Not confirmed:** the factory CAT speed, and how the audio device is named on the Mac.

## FT-891

**Setup**
- Menu 05-06 CAT RATE: 4800 from the factory. A higher speed makes the app respond faster; set both to match.
- Menu 05-08 CAT RTS: ENABLE from the factory, which is fine.
- Menu 07-12 PC KEYING: OFF, the factory setting.
- Menus 04-07 to 04-11 set the memories to TEXT, the factory setting.

**Documented:** one USB cable carries CAT and audio.

## FTDX10

**Setup**
- CAT goes to the Enhanced port, at 4800 to 38400.
- PC KEYING: OFF.
- Keyer memory 3: TEXT.

**Not confirmed:** the factory CAT speed.

## FTDX101D and FTDX101MP

**Setup**
- CAT goes to the Enhanced port, at 4800 to 38400.
- PC KEYING: OFF.
- Keyer memory 3: TEXT.

**Assumptions**
- The app uses the main receiver only.

**Not confirmed:** the factory CAT speed, and USB receive audio.

## FTDX3000

**Setup**
- Menu 037 CAT SELECT: USB, the factory setting.
- CAT RATE: 4800 from the factory.
- Menu 040 CAT RTS: ENABLE from the factory, which is fine.
- Menu 065 PC KEYING: OFF, the factory setting.
- Menus 026 to 030 set the memories to TEXT.

**Different from the others:** frequencies have 8 digits instead of 9, and the CW modes are called CW and CW-R. The app allows for both.

## Looked into, not built

| Radio | Why |
|---|---|
| FT-817, FT-818, FT-857D, FT-897D | A different, binary command language with no command for sending text. They could receive and tune. They need a CAT cable and a separate audio interface. |
| FT-450D | Probably close to the FT-991 group, with fewer memories. Parts of the manual could not be read. |
| FT-950, FTDX1200 | Their CAT manuals could not be found. |

## Sources

CAT manuals:
[FT-991A](https://www.rigpix.com/yaesu/ft991a_cat_manual.pdf),
[FT-991](https://www.rigpix.com/yaesu/ft991_cat_manual.pdf),
[FT-891](https://www.rigpix.com/yaesu/ft891_cat_manual.pdf),
[FTDX10](https://www.rigpix.com/yaesu/ftdx10_cat_manual.pdf),
[FTDX101](https://www.ure.es/wp-content/uploads/wpforo/attachments/1424/5853-FTDX101MPCATOMENG1912-D.pdf),
[FTDX3000](https://www.rigpix.com/yaesu/ftdx3000_cat_reference.pdf),
[FT-710, in Japanese](https://exseli.com/pdf/uploaded/manual_trn_809495519.pdf).

Operating manuals:
[FT-891](https://www.rigpix.com/yaesu/ft891_manual.pdf),
[FTDX10](https://www.rigpix.com/yaesu/ftdx10_manual.pdf),
[FTDX3000](https://www.rigpix.com/yaesu/ftdx3000_manual.pdf),
[FT-991A](https://www.manualslib.com/manual/2717394/Yaesu-Ft-991a.html).

Also [N3FJP's notes on Yaesu CW](https://n3fjp.com/help/CWRIYAESU.pdf) and [Hamlib](https://github.com/Hamlib/Hamlib), for facts only.

## Filter width

The command is `SH0`, with a number for the width. Offered: 250, 500 and 800 Hz.

| Radio | 250 / 500 / 800 Hz | Source |
|---|---|---|
| FTX-1 | 05 / 10 / 12 | **Works on a real radio** |
| FTDX10, FTDX101D/MP | 05 / 10 / 12 | Yaesu's CAT manuals |
| FT-710 | 05 / 10 / 12 | Hamlib. The CAT manual was not checked for this |
| FT-991A, FT-991, FT-891, FTDX3000 | 05 / 10 / 11 | Yaesu's CAT manuals |

**Assumptions**
- FT-991A, FT-991, FT-891 and FTDX3000: widths up to 500 Hz need Narrow on, and wider ones Narrow off. The app sets `NA0` to match, so the radio's NAR indicator changes.
- FT-891: Yaesu's manual gives `SH0` two digits. Hamlib sends one more before them. The app follows the form of the radio's own answer.
