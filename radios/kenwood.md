# Kenwood

[Back to the README](../README.md)

**None of these has been tried with a real radio.**

> **Do not use 4800 baud.** At that speed these radios expect 2 stop bits, and the app always uses 1, so they will not understand each other. Use 9600 or faster, set the same in the radio and in the app.

| Radio | Identity (`ID;`) | Connection | CAT speed in the app | Stop command |
|---|---|---|---|---|
| [TS-590S](#ts-590s-and-ts-590sg) | 021 | USB, with audio | 115200 | `KY0;` |
| [TS-590SG](#ts-590s-and-ts-590sg) | 023 | USB, with audio | 115200 | `KY0;` |
| [TS-890S](#ts-890s) | 024 | USB | 115200 | `KY0;` |
| [TS-990S](#ts-990s) | 022 | USB | 115200 | `KY0;` |
| [TS-480](#ts-480) | 020 | Serial cable, separate audio | 9600 | `KY` and 24 spaces |

## Setup for all of them

- **CAT speed:** set the radio's menu and the app to the same speed, 9600 or faster.
- **CW pitch:** the app does not read it and assumes 650 Hz, so set the radio's pitch between about 450 and 850 Hz.
- **Keying lines:** turn off any menu setting that lets RTS or DTR key the radio.

## Assumptions for all of them

- **Text** is sent 24 characters at a time, filled up with spaces at the end. Hamlib puts the spaces first on the TS-590S, so if messages start late or come out wrong, check this first.
- **Speed** is kept between 10 and 50 WPM, which all of them can do.
- **Stop** is sent as soon as you press the button. It follows the manuals.
- **End of message:** the app asks the radio whether it is still transmitting.

## TS-590S and TS-590SG

- **Break-in** is turned on with `VX1;`, which means break-in in CW mode.
- **USB** carries CAT and audio. Set the USB audio output level in the menu.
- **The two models** are told apart by identity, so choose the right one.

## TS-890S

- **Break-in** is turned on with `BI1;`.
- **Two USB serial ports**, Standard and Enhanced. Which one to use was not confirmed; make sure that opening it cannot key the radio.
- **Mode** uses a newer command (`OM`) than the TS-590.
- **Not confirmed:** the transmit status the app relies on to tell when a message has ended.

## TS-990S

- **Break-in** is turned on with `BI1;`, which is semi break-in.
- **Mode** uses a newer command (`OM`) than the TS-590.
- **Assumption:** the app uses the main receiver only.
- **Not confirmed:** the transmit status the app relies on to tell when a message has ended.

## TS-480

- **Serial cable:** it has a 9-pin serial port and no USB, so use a USB serial adapter. The cable must carry RTS, because the radio answers only while RTS is on. The app turns it on.
- **Audio:** needs a separate audio interface to the Mac.
- **Break-in:** the app sends `VX1;`. The manual calls it the VOX function and does not say that it controls break-in. Turn break-in on at the radio to be sure.
- **Same identity as the QRP Labs QMX.** Choose the right radio yourself.

## Looked into, not built

| Radio | Why |
|---|---|
| TS-2000 | No command to stop a message is documented. It could be added in the same way as the Yaesu radios that cannot stop at once. |

## Sources

[TS-590S/SG](https://git.sdf.org/scrape/ubitx-v5x/raw/branch/new-main-dev/References/ts_590_g_pc_command_e.pdf),
[TS-890S](https://kasc.kenwood.com/files/prod/3340/5/ts890_pc_command_e.pdf),
[TS-990S](https://www.kenwood.com/i/products/info/amateur/pdf/ts990_pc_command_e_rev1.pdf),
[TS-480](https://www.radioamatore.info/attachments/059_TS-480_pc_control_command.pdf),
[TS-2000](https://www.rigpix.com/kenwood/ts2000_manualrev2.pdf).
Also [Hamlib](https://github.com/Hamlib/Hamlib), for facts only.

## Filter width

| Radio | Command | Offered |
|---|---|---|
| TS-590S, TS-590SG | `FW` and the width in Hz | 250, 500 and 1000 Hz |
| TS-480 | `FW` and the width in Hz | 300, 500 and 1000 Hz |
| TS-890S | `SL0` and a number: 05, 10, 13 | 250, 500 and 800 Hz |
| TS-990S | `SL0` and a number: 05, 08, 10, for the main band | 250, 500 and 1000 Hz |

All from Kenwood's command manuals. The TS-590, TS-480 and TS-990S have no 800 Hz, and the TS-480 no 250 Hz.
