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

- 1, 2, 4, 8 or 16 lanes at the rates above, each from any of the 32 inputs; 32 lanes at up to 50 MS/s (1.6 Gbit/s), input
  n in lane n. Channel count register 0x19 takes 0x40 for 32 lanes. Order registers 0x1A to 0x21 hold input numbers up to
  31.
- Register 0xE4 has the glitch filter's bypass for inputs 17 to 32, as 0xE3 has it for 1 to 16.
- Register 0xE1 reads the design number: 32011 (DLA-16 Plus: 16011), inputs of the model times 1000 plus the version of the
  design. MCU firmware starts a capture only with the design of its model, otherwise stream fault 13.
- The start command (frame 0x12) has inputs 17 to 32 of the channel mask in payload bytes 6 and 7, which are 0 for DLA-16
  Plus and ignored there. With 17 or more inputs in the mask all 32 lanes are sent.

- Sources: `rtl/` (Verilog, top module `dla_top`), `constraints/dla16.fdc` and `constraints/dla32.fdc` (pins and clocks).
- Build: `python fpga/build.py [--model 16|32] [--pds-bin DIR] [--jobs N]` gives `build-fpga/dla16_fpga.bin`, or
  `build-fpga-32/dla32_fpga.bin` with `--model 32`. Install it with `python tools/dla_flash.py fpga FILE`. The build
  adds the text "megabyte DLA16 FPGA design 16011" (or "DLA32" and 32011) after the bitstream; install tools (this repository's
  scripts, bitoscope) know the image by it.

- It is built with Pango Design Suite (PDS), the FPGA design program of the chip's maker, Pango Microsystems, which needs a
  license file from them (see "FPGA firmware" in the main `README.md`). The CMake build of the MCU firmware does not need it.
- Files that PDS generates (IP cores, simulation models, reports, bitstreams, project folders) are not kept in this
  repository; the build makes them again.
- License: MIT, like the rest of the repository.
