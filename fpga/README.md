# FPGA design for FNIRSI DLA-16 Plus and DLA-32 Plus

Design for the analyzer's FPGA, a Pango PGL22G in package MBG324: streaming capture of 1 to 16 inputs at every
rate from 1 MS/s to 1 GS/s, up to 2 Gbit/s of samples (2 inputs at 1 GS/s, 16 inputs at 125 MS/s), sent to the MCU
over HSPI as raw samples in numbered blocks; a glitch filter on the 1 GS/s samples of
every input; four signal generator outputs, input threshold and RGB LED. The board's
DDR3 memory (512 MB, DDR3-800 without any vendor IP) is a ring that every block passes through. It holds
the last 2.1 seconds of samples at 2 Gbit/s, so a block is still there when the computer takes it late or has to get it
again after USB broke. Every block carries its number and a checksum.

At every start the FPGA finds the read timing of the memory itself: it writes and reads test blocks at 24 positions of the
read window, 0.625 ns apart, takes the middle of those that work, and then checks the whole memory. Register 0xB8 holds the
first position that worked and their number, 0xB9 the position in use. A DLA-16 Plus finds 3 or 4 of them and uses 39.

The same sources make the design for DLA-32 Plus (parameter `CHANNELS`), which has the same FPGA and the same pins for
everything but the inputs. The design as it is now has not been tested on a DLA-32 Plus: it meets timing and passes the
simulations, and an earlier version (commit c26c9c1) worked on one DLA-32 Plus.

- 1, 2, 4, 8 or 16 lanes at the rates above, each from any of the 32 inputs; 32 lanes at up to 50 MS/s (1.6 Gbit/s), input
  n in lane n. Channel count register 0x19 takes 0x40 for 32 lanes. Order registers 0x1A to 0x21 hold input numbers up to
  31.
- Register 0xE4 has the glitch filter's bypass for inputs 17 to 32, as 0xE3 has it for 1 to 16.
- Register 0xE1 reads the design number: 32009 (DLA-16 Plus: 16009), inputs of the model times 1000 plus the version of the
  design. Up to firmware 0.90 it was 8. MCU firmware starts a capture only with the design of its model,
  otherwise stream fault 13.
- The start command (frame 0x12) has inputs 17 to 32 of the channel mask in payload bytes 6 and 7, which are 0 for DLA-16
  Plus and ignored there. With 17 or more inputs in the mask all 32 lanes are sent.

- Sources: `rtl/` (Verilog, top module `dla_top`), `constraints/dla16.fdc` and `constraints/dla32.fdc` (pins and clocks).
- Build: `python fpga/build.py [--model 16|32] [--pds-bin DIR] [--jobs N]` gives `build-fpga/dla16_fpga.bin`, or
  `build-fpga-32/dla32_fpga.bin` with `--model 32`. Install it with `python tools/dla_flash.py fpga FILE`. The build
  adds the text "megabyte DLA16 FPGA design 16009" (or "DLA32" and 32009) after the bitstream; install tools (this repository's
  scripts, bitoscope) know the image by it.

- It is built with Pango Design Suite (PDS), the FPGA design program of the chip's maker, Pango Microsystems, which needs a
  licence file from them (see "FPGA firmware" in the main `README.md`). The CMake build of the MCU firmware does not need it.
- Files that PDS generates (IP cores, simulation models, reports, bitstreams, project folders) are not kept in this
  repository; the build makes them again.
- Licence: MIT, like the rest of the repository.
