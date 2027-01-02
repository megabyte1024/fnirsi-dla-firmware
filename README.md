# Open source firmware and bootloader for FNIRSI DLA-16 Plus and DLA-32 Plus

## Features

Firmware:

- Captures at up to 1 GHz on 1 or 2 inputs, 500 MHz on 4, 250 MHz on 8 and 125 MHz on 16, for as long as the
  computer's memory holds the samples.
- Works over USB 3 and over USB 2 (FNIRSI firmware: only USB 3 with bitoscope).
- On DLA-32 Plus, with an FPGA firmware of its own: 32 inputs at up to 50 MHz, and 1 to 16 inputs, any of the 32, at
  the rates above. Firmware 0.91 was tested on a DLA-32 Plus, newer versions were not (see "Before you start").
- Glitch filter, off by default.
- Adjustable input threshold and four signal generator outputs (P0 to P3), as with FNIRSI firmware. An output stays on
  after the program that started it has ended, until it is stopped or the analyzer is unplugged.
- Ready for captures sooner after power-up than with FNIRSI firmware.
- More stable: long, fast captures complete more often than with FNIRSI firmware.
- Each analyzer reports a USB serial number of its own, made from its chip's unique ID (FNIRSI firmware reports
  0123456789 on every analyzer).

Bootloader:

- Robust updates: FPGA firmware is read back and checked, interrupted updates are retried, and a hung firmware can
  always be replaced.
- FNIRSI firmware can be installed again at any time.

## Sample rates

The analyzer works over USB 3 and over USB 2. The fastest rate depends on how many inputs are used.

| Inputs used | Sample rates over USB 3, MHz |
|---|---|
| 1 to 2 | 1000, 500, 250, 200, 125, 100, 50, 40, 25, 20, 10, 5, 4, 2, 1 |
| 3 to 4 | 500, 250, 200, 125, 100, 50, 40, 25, 20, 10, 5, 4, 2, 1 |
| 5 to 8 | 250, 200, 125, 100, 50, 40, 25, 20, 10, 5, 4, 2, 1 |
| 9 to 16 | 125, 100, 50, 40, 25, 20, 10, 5, 4, 2, 1 |
| 17 to 32 (DLA-32 Plus) | 50, 40, 25, 20, 10, 5, 4, 2, 1 |

Over USB 2 the analyzer is slower. Firmware older than 0.92 works only over USB 3.

| Inputs used | Sample rates over USB 2, MHz |
|---|---|
| 1 | 250, 200, 125, 100, 50, 40, 25, 20, 10, 5, 4, 2, 1 |
| 2 | 125, 100, 50, 40, 25, 20, 10, 5, 4, 2, 1 |
| 3 to 4 | 50, 40, 25, 20, 10, 5, 4, 2, 1 |
| 5 to 8 | 40, 25, 20, 10, 5, 4, 2, 1 |
| 9 to 16 | 20, 10, 5, 4, 2, 1 |
| 17 to 32 (DLA-32 Plus) | 10, 5, 4, 2, 1 |

For the fast sample rates use a USB 3 port and a USB 3 cable. Many USB-C cables carry only USB 2.

## Host software

All features of this firmware work only with [bitoscope](https://github.com/megabyte1024/bitoscope) and its DLA driver
[bitoscope-fnirsi-dla](https://github.com/megabyte1024/bitoscope-fnirsi-dla) v0.6.0 or later. FNIRSI's PC
program has never been tried with this firmware.

## Limits

- Streaming only. The buffered mode is not supported.
- The analyzer works over USB 3 on a USB 3 port with a USB 3 cable, otherwise over USB 2. If it is on USB 2 although
  port and cable support USB 3, unplug it and plug it in again.
- Sample streaming over USB 2 has been tested on Linux and on Windows.
- PWM signal generator outputs: high and low parts of 25 ns or more are accurate to about 1 ns. Shorter ones come out
  shorter than set, and a single 5 ns pulse does not appear. Square waves with 50 % duty are accurate up to 100 MHz.

  ```
     high part           high part
   +-----------+       +-----------+
   |           |       |           |
  -+           +-------+           +-------
                low part            low part
  ```

## Compatibility

FNIRSI firmware file holds MCU firmware and FPGA firmware. Project firmware has both too: MCU firmware
(`build/dla_firmware.bin`, the same for DLA-16 Plus and DLA-32 Plus) and FPGA firmware (`build-fpga/dla16_fpga.bin`,
or `build-fpga-32/dla32_fpga.bin` for DLA-32 Plus, see `fpga/README.md`). Install MCU firmware
and FPGA firmware together, both from the same project release or both from FNIRSI. Project MCU firmware captures only
with matching project FPGA firmware for the model it runs on (otherwise bitoscope says so and does not start), and
FNIRSI MCU firmware does not work with project FPGA firmware.

Files that script `dla_flash.py` writes through each bootloader:

| File | FNIRSI bootloader | Project bootloader |
|---|---|---|
| FNIRSI firmware file (`DLA32_V1.1_26052116.bin`, for DLA-32 Plus `DLA32_V1.1_26052132.bin`) | works | works |
| Combined firmware file: project MCU firmware and project FPGA firmware (from a release) | refused: FNIRSI bootloader does not install project firmware | works |
| Project MCU firmware alone (`build/dla_firmware.bin`) | refused | works |
| FNIRSI MCU firmware alone (separate file, taken out of FNIRSI firmware file with script `dla_pack.py`) | refused | works |
| FPGA firmware alone | refused | works |
| FNIRSI firmware file or project FPGA firmware of the other model | refused | refused by `full` and `fpga`; `mcu` takes only MCU firmware, which is the same for both models |
| File with unknown FPGA firmware (for example newer FNIRSI version) | refused unless `--force` | refused unless `--force` |
| Unknown MCU firmware alone (for example firmware from another project) | refused | works |

"Works" means tested on a DLA-16 Plus. FNIRSI bootloader column is based on earlier tests: no analyzer with FNIRSI
bootloader is available for tests now.

## Before you start

- **DLA-32 Plus:** firmware 0.91 was tested on one over USB 3: all 32 inputs and all fast modes, no wrong samples. Newer
  MCU firmware and FPGA firmware have **not been tested** on a DLA-32 Plus, and neither has bitoscope.
- **DLA-32 Plus:** script `dla_flash.py` and project bootloader have **never been tried** on a DLA-32 Plus. The one
  DLA-32 Plus that ran this firmware got it through another bootloader. If you try them, be ready to install
  project bootloader with case open (see "Optional: project bootloader with case open").
- Download FNIRSI firmware file for your model (for example `DLA32_V1.1_26052116.bin` for the DLA-16 Plus) from FNIRSI
  download page. It is needed to restore FNIRSI firmware. FNIRSI names the files of both models `DLA32_...`: the one for
  the DLA-16 Plus ends with `16`, the one for the DLA-32 Plus with `32`.
- **Project firmware needs project bootloader.** It replaces FNIRSI bootloader for good. FNIRSI bootloader cannot be read
  out of the chip first, so there is no way back to it. FNIRSI firmware can always be installed again (see "Back to
  FNIRSI firmware"). Ways to install project bootloader:
  - in place of FNIRSI bootloader, case open, by bridging SW4 (see "Optional: project bootloader with case open");
  - in place of FNIRSI bootloader, case closed, with the bootloader installer: **never tried** (see "With FNIRSI
    bootloader: never tried");
  - in place of an older project bootloader, case closed, with the bootloader installer (see "Install project
    bootloader without opening the case").
- Project firmware cannot be installed through FNIRSI bootloader. Script `dla_flash.py` and bitoscope refuse it there
  before anything is written.
- Opening the case may void your warranty. Disconnect probes and signals, and touch something grounded before you
  touch the board.

## Prerequisites

Common to every platform:

- CMake 3.30 or newer and Ninja. KDE neon's own CMake is new enough; Ubuntu 24.04's own `cmake` package (3.28) is not,
  there install a newer one, for example with `sudo snap install cmake --classic` (without the `cmake` package of
  Ubuntu, which would be found first)
- xPack GNU RISC-V Embedded GCC (built and tested with 15.2.0), its `bin` folder on `PATH`. On Windows GCC 15 of MounRiver Studio 3
  can be used instead (see "How to compile")
- Git, to clone the repository
- Python 3.10 or newer, to build FPGA firmware and to install the firmware on the analyzer (packages: see "Install")

Only for FPGA firmware: Windows and Pango Design Suite (see "FPGA firmware").

## How to compile

An analyzer needs two files: MCU firmware, which is the same for both models, and FPGA firmware for its model.

| Model | MCU firmware | FPGA firmware | Command for FPGA firmware |
|---|---|---|---|
| DLA-16 Plus | `build/dla_firmware.bin` | `build-fpga/dla16_fpga.bin` | `python fpga/build.py --model 16` |
| DLA-32 Plus | `build/dla_firmware.bin` | `build-fpga-32/dla32_fpga.bin` | `python fpga/build.py --model 32` |

MCU firmware reads the model from the analyzer when it starts, so it has no build option for it. The two builds do not
depend on each other; build both from the same version of the sources.

### MCU firmware, for DLA-16 Plus and DLA-32 Plus

The compiler is the [xPack GNU RISC-V Embedded GCC](https://xpack-dev-tools.github.io/riscv-none-elf-gcc-xpack/).
Unpack it in any folder and add its `bin` folder to your `PATH`. Instead of `PATH`, the folder can also be named
in the first `cmake` command: add `-Dxpack_bin=<its bin folder>`, in PowerShell in quotes: `"-Dxpack_bin=<its bin folder>"`.

On Windows GCC 15 of [MounRiver Studio](http://www.mounriver.com/) 3 works as well: add `-Dcompiler=mounriver` to the first `cmake`
command. It is found in `C:/MounRiver`. If it is installed in another folder, add `"-Dmounriver_bin=<its bin folder>"` too. Both
compilers make the same files, byte for byte. To change the compiler of an existing `build` folder, also add `--fresh`.

Linux (macOS should work the same way, but was not tested):

```sh
git clone https://github.com/megabyte1024/fnirsi-dla-firmware.git
cd fnirsi-dla-firmware
cmake -S . -B build -G Ninja -DCMAKE_TOOLCHAIN_FILE=cmake/riscv-none-elf.cmake -DCMAKE_BUILD_TYPE=Release
cmake --build build
```

Windows, Command Prompt:

```bat
git clone https://github.com/megabyte1024/fnirsi-dla-firmware.git
cd fnirsi-dla-firmware
cmake -S . -B build -G Ninja -DCMAKE_TOOLCHAIN_FILE=cmake/riscv-none-elf.cmake -DCMAKE_BUILD_TYPE=Release
cmake --build build
```

Windows, PowerShell:

```powershell
git clone https://github.com/megabyte1024/fnirsi-dla-firmware.git
cd fnirsi-dla-firmware
cmake -S . -B build -G Ninja "-DCMAKE_TOOLCHAIN_FILE=cmake/riscv-none-elf.cmake" "-DCMAKE_BUILD_TYPE=Release"
cmake --build build
```

#### Result

The build makes the three files to install:

- `build/dla_boot.bin`: project bootloader;
- `build/dla_firmware.bin`: project firmware (MCU firmware), for both models;
- `build/dla_installer.bin`: the bootloader installer (see "Install project bootloader without opening the case").

### FPGA firmware

You do not have to build it: [releases](https://github.com/megabyte1024/fnirsi-dla-firmware/releases) hold a ready file with
MCU firmware and FPGA firmware for each model, `dla16_...` for DLA-16 Plus and `dla32_...` for DLA-32 Plus (read
"Before you start" first). They also hold project bootloader and its installer.

To build it you need another tool than for MCU firmware: Pango Design Suite, called PDS below. It is the program that the
maker of the analyzer's FPGA chip, [Pango Microsystems](https://www.pangomicro.com/), offers for building FPGA firmware for
its chips. It needs a license file from Pango Microsystems. This project builds with version 2024.2-SP2 for Windows;
version 2022.2-SP3 works too.

From the repository folder, for DLA-16 Plus:

```
python fpga/build.py --model 16
```

For DLA-32 Plus:

```
python fpga/build.py --model 32
```

Run one after the other. Each takes about 10 to 20 minutes on a computer with 4 CPU cores. The script looks for the
programs of PDS in `C:\pango\PDS_2024.2-SP2-EN-ads\bin`; give another folder with `--pds-bin <folder>` or the
environment variable `PDS_BIN`. It runs at most one PDS process per physical CPU core (`--jobs N` for fewer). If the
result would not run fast enough on the chip, the script says so and writes no file. Without `--model` it builds for DLA-16 Plus.

#### Result

Each build makes one file to install (see "Project firmware"):

- `build-fpga/dla16_fpga.bin`: FPGA firmware for DLA-16 Plus;
- `build-fpga-32/dla32_fpga.bin`: FPGA firmware for DLA-32 Plus. MCU firmware and `dla_flash.py` refuse the file of the
  other model.

## Install

### In one step, case closed: `dla_install_bootloader.py`

For an analyzer with FNIRSI firmware. Script `tools/dla_install_bootloader.py` downloads the files it needs, checks them,
and installs project bootloader and the latest project firmware. Nothing has to be compiled, and the script works
without the rest of this repository.

1. Read "Before you start". **This way has not been tried yet on an analyzer with FNIRSI bootloader.** If it fails, the
   repair needs the case open.
2. Give your computer access to the analyzer (see "Windows drivers" or "Linux permissions") and close bitoscope and FNIRSI
   PC program.
3. Run, with `--model 32` for DLA-32 Plus:

   ```
   pip install pyusb libusb-package
   python tools/dla_install_bootloader.py --model 16
   ```

4. At the end, unplug the analyzer and plug it in again.

If the script stops, do what it says and run it again: it finds out what is on the analyzer and goes on from there. On an
analyzer that has project bootloader already it installs only the latest firmware. `--prepare-only` downloads and checks
the files without touching the analyzer.

### Other ways

bitoscope can install MCU firmware and FPGA firmware too: "Update firmware..." in its window, or
`bitoscope_cli --flash-firmware FILE`. On Windows this works with WinUSB and with WCH's driver. The rest of this section is
about the scripts of this repository, which can also install project bootloader with case open.

### What you need

- Python 3.10 or later and two packages:

  ```
  pip install pyusb libusb-package
  ```

- scripts `tools/dla_flash.py` and `tools/dla_pack.py` from this repository (on Linux, if `pip`
  refuses to install into the system Python, use a virtual environment: `python3 -m venv venv`, then
  `venv/bin/pip install pyusb libusb-package` and run the scripts with `venv/bin/python`);
- to install project bootloader with case open: a small screwdriver and tweezers (or a short wire).

`python tools/dla_flash.py status` shows what runs on the analyzer at any time.

### Windows drivers

The scripts work with WinUSB and with WCH's driver ("USB CH372/CH375" in Device Manager, installed with FNIRSI PC software),
and find out by themselves which one Windows uses. With one of them installed there is nothing to do. Close bitoscope and
FNIRSI PC program first: only one program can use the analyzer.

If Windows has neither driver for the analyzer, install WinUSB: start [Zadig](https://zadig.akeo.ie/), choose Options > List
All Devices, pick the device (check the USB ID), select WinUSB and press Install Driver (or Replace Driver). Windows takes
the analyzer for another device in each of these states and may need the driver for each:

| When | Name of the device | USB ID |
|---|---|---|
| project firmware running | DLA-16 Plus (open firmware) or DLA-32 Plus (open firmware) | 1A86 5537 |
| FNIRSI firmware running | WCH USB3.0 DEVICE | 1A86 5537 |
| FNIRSI bootloader running | WCH USB2.0 DEVICE | 1A86 5537 |
| project bootloader running | reports no name: go by the USB ID | 1A86 5537 |
| WCH's chip bootloader (SW4 bridged, bootloader install only) | USB CH372/CH375 | 4348 55E0 |

WCH's chip bootloader always needs WinUSB. If it disappears before Zadig has installed the driver, unplug, bridge SW4 and
plug in again until the driver is installed. Then unplug and start "Optional: project bootloader with case open".

### Linux permissions

Allow your user to access the analyzer and the chip bootloader, for example with a file
`/etc/udev/rules.d/60-dla.rules`:

```
SUBSYSTEM=="usb", ATTR{idVendor}=="1a86", ATTR{idProduct}=="5537", TAG+="uaccess"
SUBSYSTEM=="usb", ATTR{idVendor}=="4348", ATTR{idProduct}=="55e0", TAG+="uaccess"
```

then `sudo udevadm control --reload` and replug the analyzer.

### Project firmware

With project bootloader:

```
python tools/dla_flash.py mcu build/dla_firmware.bin
python tools/dla_flash.py fpga build-fpga/dla16_fpga.bin
```

On DLA-32 Plus the MCU firmware is the same, the FPGA firmware its own (read "Before you start" first):

```
python tools/dla_flash.py mcu build/dla_firmware.bin
python tools/dla_flash.py fpga build-fpga-32/dla32_fpga.bin
```

A ready file from a release holds both parts and is installed in one step. For DLA-16 Plus, with the two
numbers in the name of the release file in place of `VERSION` and `DESIGN`:

```
python tools/dla_flash.py full dla16_VERSION_fpga_DESIGN.bin
```

The script refuses a firmware file that is incomplete, for example after a broken download, and a file that is no
firmware.

MCU firmware takes about 15 seconds, a file with both parts about half a minute. At the end, unplug the analyzer and
plug it in again: the FPGA loads its firmware only at power-up.

With FNIRSI bootloader, install project bootloader first, best with the case open (see "Optional: project bootloader with
case open"); the way with the case closed has never been tried. The script refuses project firmware while the analyzer
has FNIRSI bootloader, and writes nothing.

### Back to FNIRSI firmware

The commands are for DLA-16 Plus; on DLA-32 Plus use its file, `DLA32_V1.1_26052132.bin`.

With project bootloader:

```
python tools/dla_flash.py full DLA32_V1.1_26052116.bin
```

The script installs MCU firmware and FPGA firmware from FNIRSI firmware file (FNIRSI MCU firmware does not work with
project FPGA firmware). At the end, unplug the analyzer and plug it in again. FNIRSI firmware then runs as before; the
bootloader stays, and project firmware can be installed again at any time.

With FNIRSI bootloader (takes about 4 minutes):

```
python tools/dla_flash.py full DLA32_V1.1_26052116.bin
```

At the end, unplug the analyzer and plug it in again.

### MCU firmware and FPGA firmware: `full`

```
python tools/dla_flash.py full DLA32_V1.1_26052116.bin
```

`full` installs whole firmware file (FNIRSI firmware file, or combined firmware file made by script `dla_pack.py`):
MCU firmware, then FPGA firmware.

- With project bootloader, the script checks FPGA firmware after writing it, and the bootloader checks MCU firmware
  while it writes it (the bootloader of release 0.89 does not). If the analyzer holds the FPGA firmware already,
  only MCU firmware is written; `--rewrite` writes FPGA firmware anyway.
- With FNIRSI bootloader, both parts are written in one go. FPGA firmware cannot be read back there, so the script
  cannot check it. A file with project MCU firmware, project FPGA firmware or the bootloader installer is refused there
  unless you add `--force` (see "With FNIRSI bootloader: never tried").
- With an older build of project bootloader, the script says so and writes nothing.
- FPGA firmware of FNIRSI firmware file for this model and project FPGA firmware for this model (built by
  `fpga/build.py`, which marks it) are written without questions; those of the other model are always refused. Any other
  FPGA firmware is refused unless you add `--force`. The script asks running firmware for the model; the newest
  project bootloader knows it too. Older ones and FNIRSI bootloader do not know it:
  the script then assumes a DLA-16 Plus, says so, and refuses FPGA firmware for DLA-32 Plus. Add `--dla32`
  when a DLA-32 Plus waits in its bootloader, for example to repeat an interrupted write.
- At the end, unplug the analyzer and plug it in again: the FPGA loads its firmware only at power-up.
- If the transfer stops half way, the script says that FPGA firmware is incomplete. Do not unplug the analyzer then: it
  cannot capture until you run the command again. If the script says that the analyzer does not answer, unplug it,
  plug it in again and run the command again.

### FPGA firmware only: `fpga`

```
python tools/dla_flash.py fpga DLA32_V1.1_26052116.bin
```

`fpga` writes FPGA firmware only; MCU firmware on the analyzer stays as it is. Its file is FNIRSI firmware file, combined
firmware file, or a file with FPGA firmware alone.

- Only with project bootloader. With FNIRSI bootloader the script says so and writes nothing; use `full` with FNIRSI
  firmware file there.
- The script checks FPGA firmware after writing it. If the analyzer holds it already, nothing is written; `--rewrite`
  writes it anyway.
- With an older build of project bootloader, the script says so and writes nothing.
- FPGA firmware of FNIRSI firmware file for this model and project FPGA firmware for this model (built by
  `fpga/build.py`, which marks it) are written without questions; those of the other model are always refused. Any other
  FPGA firmware is refused unless you add `--force`. The script asks running firmware for the model; the newest
  project bootloader knows it too. Older ones and FNIRSI bootloader do not know it:
  the script then assumes a DLA-16 Plus, says so, and refuses FPGA firmware for DLA-32 Plus. Add `--dla32`
  when a DLA-32 Plus waits in its bootloader, for example to repeat an interrupted write.
- At the end, unplug the analyzer and plug it in again: the FPGA loads its firmware only at power-up.
- If the transfer stops half way, the script says that FPGA firmware is incomplete. Do not unplug the analyzer then: it
  cannot capture until you run the command again. If the script says that the analyzer does not answer, unplug it,
  plug it in again and run the command again.

`python tools/dla_pack.py info FILE` shows what a firmware file contains; `unpack FILE -d DIR` writes its parts as
files, for example FPGA firmware alone.

### Optional: project bootloader with case open

1. Unplug the analyzer. Remove the screws visible on the back and lift the back plate off.
2. Find SW4 on the bottom side of the board: a button footprint with two pads and no button fitted. One pad is
   ground. Hold the board with the USB socket on the right: SW4 is in the top right corner, above the USB
   socket and a little to the left of it.

   ```
   bottom side of the board, USB socket on the right

   +----------------------------------------------------+
   |  O                                         _    O  |
   |                      o o o o o o        S | |      |
   |                                         W | |      |
   |                                         4  -       |
   |                                                  o |
   |                                                  o |
   |                                                  o |
   |  |||||               X1                            |
   |  |||||                                             |
   |  |||||                                     +-------|
   |  |||||                                     |  USB  |
   |  |||||                                     +-------|
   |  |||||                                             |
   |  |||||                                             |
   |  |||||                                             |
   |  |||||                                             |
   |                                                    |
   |                                                    |
   |                                                    |
   |            U17                                 O   |
   |  O                                                 |
   |                                                    |
   +----------------------------------------------------+
   ```

   The row on the left is the input connector, the six dots at the top are a 6-pin header, O marks the screw posts
   and the three small dots on the right edge are pads.

3. Start the script:

   ```
   python tools/dla_flash.py bootloader build/dla_boot.bin build/dla_firmware.bin
   ```

4. When the script asks: bridge the two SW4 pads (tweezers or a short wire) and, while they are bridged, plug the
   USB cable in. The script waits up to 5 minutes. The SW4 pads are usually oxidized: **press the tweezers firmly onto
   both pads, a light touch often makes no contact.**
5. As soon as the script says "found", remove the tweezers. The script writes the bootloader, checks it, starts it
   and installs the firmware.
6. It ends with a message that the firmware is running. Put the back plate on again. If project FPGA firmware is not in
   the analyzer yet, install it now (see "Project firmware").

If it stops before "Bootloader written and verified", start over: bridging SW4 always works.

If it stops after that line, the bootloader is in place and only the firmware is missing. The analyzer then waits in
its bootloader; continue with "Project firmware".

### Install project bootloader without opening the case

On an analyzer that has project bootloader, the bootloader installer puts the bootloader of your build in place, for
example a newer one. The build makes `build/dla_installer.bin` next to the bootloader and the firmware. Do not unplug
the analyzer while the script runs.

A newer bootloader starts only an image that begins like firmware. With any other file written as MCU firmware the
analyzer waits in its bootloader, so firmware can be installed again.

If the analyzer shows up as bootloader after the computer was switched on, a newer bootloader helps too: it starts the
firmware by itself 10 seconds after the computer has found the analyzer.

1. Install the installer like MCU firmware:

   ```
   python tools/dla_flash.py mcu build/dla_installer.bin
   ```

2. The script waits until the analyzer answers from the new bootloader and ends with "Bootloader installed. Now
   install MCU firmware: python tools/dla_flash.py mcu FILE" and exit code 0.
3. Install the firmware:

   ```
   python tools/dla_flash.py mcu build/dla_firmware.bin
   ```

If the status light alternates red and blue, writing the bootloader failed. The script then ends with an error and exit
code 1 because the analyzer does not come back on USB. The installer goes on trying: leave the analyzer plugged in for
some minutes and run `python tools/dla_flash.py status`. If the light still alternates then, unplug the analyzer and plug
it in again; if it answers, run the installer again. If it does not answer, install the bootloader as in "Optional: project bootloader with case open".

#### With FNIRSI bootloader: never tried

The installer may also replace FNIRSI bootloader with the case closed. **This has never been done on an analyzer.** If it
fails, the analyzer can always be repaired by bridging SW4 with the case open (see "Optional: project bootloader with
case open").

Script `dla_install_bootloader.py` does all of this (see "In one step, case closed"). By hand:

1. Pack the installer with FNIRSI FPGA firmware into combined firmware file (FNIRSI bootloader installs MCU firmware
   only together with FPGA firmware):

   ```
   python tools/dla_pack.py pack --mcu build/dla_installer.bin --vendor DLA32_V1.1_26052116.bin -o installer_combined.bin
   ```

   For DLA-32 Plus use its file, `DLA32_V1.1_26052132.bin`, and add `--model 32`.

2. Install it. Without `--force` the script refuses the file on FNIRSI bootloader:

   ```
   python tools/dla_flash.py full installer_combined.bin --force
   ```

3. If it works, the script ends with "Bootloader installed. Now install MCU firmware: ...". Unplug the analyzer and plug it
   in again.
4. Install project firmware:

   ```
   python tools/dla_flash.py mcu build/dla_firmware.bin
   ```

   Then install project FPGA firmware as in "Project firmware": project MCU firmware does not capture with FNIRSI FPGA
   firmware.

If FNIRSI bootloader refuses the file or the installer does not start, FNIRSI bootloader stays in place: install FNIRSI
firmware file with `full` (see "Back to FNIRSI firmware"). If the analyzer does not answer at all, install project
bootloader with the case open (see "Optional: project bootloader with case open").

### If something goes wrong

- "no DLA-16 or DLA-32 found on USB": check the cable and the port. Firmware older than 0.92 needs a USB 3 port and a USB 3 cable.
- Sample rates are lower than expected: the analyzer is on USB 2. Use a USB 3 port and a USB 3 cable; many USB-C cables
  carry only USB 2.
- Inputs read a constant high level after the analyzer was unplugged and plugged in again: update the MCU firmware to
  0.93 or newer. It appears on USB about 5 seconds after you plug it in.
- "cannot open analyzer": close bitoscope and FNIRSI PC program. If that does not help, see "Windows drivers" or "Linux
  permissions".
- "Analyzer is back on USB, but script cannot open it": the firmware was written. Close bitoscope and FNIRSI PC program
  and run `status`.
- "analyzer runs FNIRSI's bootloader" after `mcu` or `fpga`: nothing was written; use `full` (see
  "MCU firmware and FPGA firmware: `full`").
- A firmware that does not start: the analyzer stays in its bootloader, and `mcu` installs it again.
- Nothing answers at all: install the bootloader again (see "Optional: project bootloader with case open").

## Repository layout

- `mcu/`: MCU firmware, bootloader and bootloader installer (C for the CH569; built by the root `CMakeLists.txt`).
- `fpga/`: FPGA design for the analyzer's Pango PGL22G (see `fpga/README.md`).
- `tools/`: install scripts `dla_install_bootloader.py`, `dla_flash.py` and `dla_pack.py`.
- `cmake/`: toolchain file and build job limit.
- `third_party/`: notice on third-party code (`third_party/README.md`) and its license texts (`third_party/licenses/`).

## License

The firmware, the bootloader and the scripts are MIT licensed (`LICENSE`), except `mcu/src/usb3_link.c`: it is derived
from `wch-ch56x-lib` of the HydraUSB3 project and keeps that library's Apache-2.0 license (see `third_party/README.md`).
The MCU firmware also contains `memcpy` and `memset` from newlib, the C library of the RISC-V toolchain, under newlib's
BSD-style licenses.
