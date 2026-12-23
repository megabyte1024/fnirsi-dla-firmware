# FPGA design for FNIRSI DLA-16 Plus

Design for the analyzer's FPGA, a Pango PGL22G in package MBG324: streaming capture of 1 to 16 inputs at every
rate from 1 MS/s to 1 GS/s, up to 2 Gbit/s of samples (2 inputs at 1 GS/s, 16 inputs at 125 MS/s), sent to the MCU
over HSPI as raw samples in numbered blocks; a glitch filter on the 1 GS/s samples of
every input; four signal generator outputs, input threshold and RGB LED. The board's
DDR3 memory (512 MB, DDR3-800 without any vendor IP) is a ring that every block passes through. It holds
the last 2.1 seconds of samples at 2 Gbit/s, so a block is still there when the computer takes it late or has to get it
again after USB broke. Every block carries its number and a checksum.

- Sources: `rtl/` (Verilog, top module `dla16_top`), `constraints/dla16.fdc` (pins and clocks).
- Build: `python fpga/build.py [--pds-bin DIR] [--jobs N]` gives `build-fpga/dla16_fpga.bin`. Install it with
  `python tools/dla16_flash.py fpga build-fpga/dla16_fpga.bin`. The build adds the text "megabyte DLA16 FPGA design
  XXXX" after the bitstream; install tools (this repository's scripts, bitoscope) know the image by it.

- It is built with Pango Design Suite (PDS) and its licence, by a script of its own; the CMake build of the MCU
  firmware does not need PDS.
- Files that PDS generates (IP cores, simulation models, reports, bitstreams, project folders) are not kept in this
  repository; the build makes them again.
- Licence: MIT, like the rest of the repository.
