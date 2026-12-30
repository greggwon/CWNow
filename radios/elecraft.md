# Elecraft

[Back to the README](../README.md)

**None of these has been tried with a real radio.**

| Radio | Identity (`ID;`) | CAT speed in the app | Break-in | Stop command |
|---|---|---|---|---|
| [K3/K3S](#k3-and-k3s) | 017 | 38400 | Turned on by the app | `RX;` |
| [K4](#k4) | 017 | 38400 | Set it at the radio | `RX;` |
| [KX2/KX3](#kx2-and-kx3) | 017 | 38400 | Set it at the radio | `RX;` |

## Setup for all of them

- **CAT speed:** set the radio and the app to the same speed.
- **CW pitch:** the app does not read it and assumes 650 Hz, so set the radio's pitch between about 450 and 850 Hz.
- **Keying lines:** turn off any setting that lets RTS or DTR key the radio. The app keeps both off.

## Assumptions for all of them

- **All of them give the same identity,** so the app cannot tell if you chose the wrong one. Check the choice yourself. It matters for break-in.
- **Text** is sent up to 24 characters at a time.
- **Speed** is kept between 10 and 50 WPM. The radios go further than that.
- **Stop:** `RX;` ends a message at once, according to the manual.
- **Characters** with a special meaning are refused. In particular, `<` would put the radio in a test mode with no output.

## K3 and K3S

- **Break-in** is turned on with `VX1;`.
- **Audio:** USB audio was not found in the documents. Plan on a separate audio interface unless your radio has it.

## K4

- **Break-in:** the radio uses a different command, which the app does not send. Turn break-in on at the radio. The app reminds you before the first message.
- **USB** gives two serial ports and a sound card. Each port can be set up to key the radio with RTS or DTR; turn that off for both.
- **Speed:** the serial ports go up to 115200.
- **Not built:** connecting over Ethernet.

## KX2 and KX3

- **Break-in** can be read but not changed by CAT. Turn it on at the radio. The app reminds you before the first message.
- **Audio:** plan on a separate audio interface.

## Sources

[K3S, K3, KX3 and KX2](https://ftp.elecraft.com/K3S/Manuals%20Downloads/K3S&K3&KX3&KX2%20Pgmrs%20Ref,%20G5.pdf),
[K4](https://ftp.elecraft.com/K4/Manuals%20Downloads/K4%20Programmer's%20Reference,%20rev.%20D5.pdf).
Also [Hamlib](https://github.com/Hamlib/Hamlib), for facts only.

## Filter width

The command is `BW` and the width in tens of Hz, from Elecraft's manuals. Offered: 250, 500 and 800 Hz. The radio may round it to a width it has. If it does, the app reports that the width was not taken, although the filter did change.
