# FPGA design for FNIRSI DLA-16 Plus and DLA-32 Plus

Design for the analyzer's FPGA, a Pango PGL22G in package MBG324: streaming capture of 1 to 16 inputs at every
rate from 1 MS/s to 1 GS/s, up to 2 Gbit/s of samples (2 inputs at 1 GS/s, 16 inputs at 125 MS/s), sent to the MCU
over HSPI as raw samples in numbered blocks; a glitch filter on the 1 GS/s samples of
every input; four signal generator outputs, input threshold and RGB LED. The board's
DDR3 memory (512 MB, DDR3-800) is a ring that every block passes through. It holds
the last 2.1 seconds of samples at 2 Gbit/s, so a block is still there when the computer takes it late or has to get it
again after USB broke. Every block carries its number and a checksum, which the computer checks.

The memory runs on the controller and the PHY that are built into the FPGA, used through the chip's primitives without any
vendor IP. They start and train by themselves in less than a millisecond at every start of the FPGA; a capture started before
is held until then. Register 0xC0 shows the state: bit 0 memory ready, bit 1 start failed or not done within 42 ms, bit 2
still starting, bit 3 this capture overflowed, bit 4 memory stopped during a capture (stays set until the FPGA is loaded
again), bit 5 going back to an earlier block. While bit 1 or bit 4 is set, every capture ends with one block that is marked
for it.

The same sources make the design for DLA-32 Plus (parameter `CHANNELS`), which has the same FPGA and the same pins for
everything but the inputs. Design 32009 was tested on one DLA-32 Plus: all 32 inputs and all fast modes, no wrong samples.
Newer ones were not.

- 1, 2, 4, 8 or 16 lanes at the rates above, each from any of the 32 inputs; 32 lanes at up to 50 MS/s (1.6 Gbit/s).
  Register 0x19 is 5 for 32 lanes, and the order registers hold input numbers up to 31.
- Register 0xE4 has the glitch filter's bypass for inputs 17 to 32, as 0xE3 has it for 1 to 16.
- Register 0xE1 reads the design number: 32012 (DLA-16 Plus: 16012), inputs of the model times 1000 plus the version of the
  design. MCU firmware starts a capture only with the design of its model, otherwise stream fault 13.
- The start command (frame 0x12) has inputs 17 to 32 of the channel mask in payload bytes 6 and 7, which are 0 for DLA-16
  Plus and ignored there. With 17 or more inputs in the mask all 32 lanes are sent.

Registers the MCU writes (16 bits each). Every write may be repeated without harm. A write is the word `register << 16 | value`, a
read has bit 31 set.

| Register | Meaning |
|---|---|
| 0x0A | spacing of the samples in ns: 1, 2, 4, 5, 8, 10, 20, 25, 40, 50, 100, 200, 250, 500 or 1000 |
| 0x0B | 1 stops, 0 starts a capture. While one runs, 0 does nothing |
| 0x19 | number of lanes as power of two, 0 to 5. Lanes times 1'000 / spacing may be 2'000 at most |
| 0x20 to 0x2F | inputs of lanes 0 and 1 (low and high byte), 2 and 3, and so on |
| 0x42 | status light: bits 0 to 2 switch red, green and blue off |
| 0x60 to 0x77 | outputs, four words each: low time minus 2 (low half, high half), high time minus 2, in ticks of 5 ns; 0 ticks is -2 and 1 tick is -1. Outputs 0 to 3 are the signal generators, 4 and 5 make the input threshold. Word 0 begins a setting, word 3 makes it active: a generator begins at once with its high time, a threshold output changes at the end of a phase |
| 0xC7, 0xC8 | go back to this block number (low half, high half) |
| 0xD1 | number of blocks kept after they were sent |
| 0xE2 to 0xE4 | glitch filter: width in ns, inputs without filter |

Register 0xF5 shows the capture: bit 0 running, bit 1 a block waits for its acknowledgement, bit 2 input clock lost, bit 4 overflow.

- Sources: `rtl/` (Verilog, top module `dla_top`), `constraints/shared.fdc` (clocks, timing of the lines between FPGA and MCU, pins
  that both models have in common), `constraints/dla16.fdc` and `constraints/dla32.fdc` (pins of the inputs).
- PDS checks the lines between FPGA and MCU: each of the 32 data lines, valid, request and ready keeps 2 ns before and after the
  clock edge, in both directions; `build.py` writes no image otherwise.
- Build: `python fpga/build.py [--model 16|32] [--pds-bin DIR] [--jobs N]` gives `build-fpga/dla16_fpga.bin`, or
  `build-fpga-32/dla32_fpga.bin` with `--model 32`. Install it with `python tools/dla_flash.py fpga FILE`. The build
  adds the text "megabyte DLA16 FPGA design 16012" (or "DLA32" and 32012) after the bitstream; install tools (this repository's
  scripts, bitoscope) know the image by it.

- It is built with Pango Design Suite (PDS), the FPGA design program of the chip's maker, Pango Microsystems, which needs a
  license file from them (see "FPGA firmware" in the main `README.md`). The CMake build of the MCU firmware does not need it.
- Files that PDS generates (IP cores, simulation models, reports, bitstreams, project folders) are not kept in this
  repository; the build makes them again.
- License: MIT, like the rest of the repository.
