# Xiegu

[Back to the README](../README.md)

**These radios can receive and tune only, and none has been tried with a real radio.** Xiegu uses part of Icom's command language, and no command for sending text was found.

| Radio | CI-V address | Connection | CAT speed in the app |
|---|---|---|---|
| [X6100](#x6100) | A4h | USB, with audio | 19200 |
| [X6200](#x6200) | A4h | USB | 19200 |
| [G90](#g90) | 88h | CAT cable and separate audio interface | 19200 |
| [X5105](#x5105) | 70h | CAT cable | 19200 |

## Before you connect

> **Set low power or connect a dummy load, even though CWnow does not send with these radios.** RTS on the X6100's CAT port can key the radio, and its manual says it may transmit for a few seconds the first time a control program connects. The app keeps RTS and DTR off, but there may be a brief pulse when the port opens.

## Assumptions for all of them

- **The address is the only identity check.** The X6100 and X6200 answer like an Icom IC-705, and the G90 like an IC-7100. Choose the right radio yourself.
- **Frequency and mode** use the same commands as an Icom radio.
- **CW pitch** is not read. The app assumes 650 Hz, so set the radio's pitch between about 450 and 850 Hz.

## X6100

- **CAT port:** the radio shows two serial ports. Choose **SERIAL-B**.
- **Audio:** built-in USB audio.
- **Address** comes from Hamlib.

## X6200

- **CAT port:** choose **SERIAL-B**, 19200. SERIAL-A is a terminal, not CAT.
- **Firmware:** the commands were checked against the document for version 1.0.6.
- **Not confirmed:** USB receive audio.

## G90

- **CAT cable:** it has no USB. It needs a cable made for the G90 (3.3 V serial). An Icom CI-V cable is not the same thing.
- **Audio:** needs a separate audio interface to the Mac.
- **Address:** some units are said to answer 70h or A4h instead of 88h. The app will not connect to those.

## X5105

- **CAT cable:** needed.
- **Audio:** plan on a separate audio interface.
- **Address** comes from Hamlib. The manual says only that it uses standard CI-V commands.

## Looked into, not built

| Radio | Why |
|---|---|
| G106 | Its address was not found. It seems to use the same commands as the G90. |

**Sending later:** the X6100's firmware notes say RTS can key CW, so the Mac might be able to time the dits and dahs itself. That has not been checked or built.

## Sources

[X6200](https://radioddity.s3.amazonaws.com/2025-06-20_Xiegu_X6200_CI-V_Implementation_of_Firmware_V1.0.6.pdf),
[X6100](https://www.n5dux.com/ham/files/pdf/Xiegu%20X6100%20-%20Extended%20Manual%20-%20V1.1.8.pdf),
[X5105](https://www.rigpix.com/xiegu/xiegu_x5105_manual_v3.pdf),
G90: [Radioddity](https://radioddity.com/blogs/all/xiegu-g90-cat-and-digital-modes) and [Digirig forum](https://forum.digirig.net/t/xiegu-g90-logic-levels-or-ci-v-for-cat-control/5584).
Also [Hamlib](https://github.com/Hamlib/Hamlib), for facts only.

## Filter width

It cannot be set from the app. The X6200 manual lists widths, but no command to set one was found, and none is known for the others.
