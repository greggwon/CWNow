# QRP Labs

[Back to the README](../README.md)

**Not tried with a real radio.**

| Radio | Identity (`ID;`) | Connection | CAT speed in the app | Stop command |
|---|---|---|---|---|
| [QMX](#qmx) | 020 | USB, with audio | 38400 | `RX;` |

## QMX

**Setup**
- **USB:** one cable carries CAT and audio. The radio can show up to three serial ports. If the first does not answer, try another.
- **Break-in:** set it at the radio. The app does not change it, and reminds you before the first message.
- **CW pitch:** the app does not read it and assumes 650 Hz, so set the radio's pitch between about 450 and 850 Hz.
- **TS-480 compatibility:** leave it **off**. It changes how text has to be sent.

**Assumptions**
- **Firmware:** the commands were checked against the document for version 1_04_003.
- **Text** is sent up to 24 characters at a time, and speed is kept between 10 and 50 WPM.
- **Same identity as the Kenwood TS-480.** Choose the right radio yourself.

**Dangers the app avoids**
- `TX;`, `TQ1;` and `KD1;` hold the key down.
- Mode 8 is an SWR test, which transmits.
- A carriage return switches the port to a terminal.

## Looked into, not built

| Radio | Why |
|---|---|
| QCX+, QCX-mini | Nearly the same commands, but no USB and no audio connection. They would need a serial cable and an audio interface. |

## Sources

[QMX CAT commands](https://qrp-labs.com/images/qmx/manuals/cat_1_04_003.pdf),
[QCX+ manual](https://www.qrp-labs.com/images/qcxp/firmware/1.07/OpMan107.pdf).
Also [Hamlib](https://github.com/Hamlib/Hamlib), for facts only.

## Filter width

It cannot be set from the app. The QMX answers `FW` with 300 Hz in CW, but its manual gives no way to set it.
