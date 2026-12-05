# FPGA design for FNIRSI DLA-16 Plus

Design for the analyzer's FPGA, a Pango PGL22G in package MBG324: streaming capture of 16 inputs at up to
1 GS/s, sent to the MCU over HSPI as raw samples or packed (only changed bytes); four signal generator outputs,
input threshold and RGB LED. The board's DDR3 memory (512 MB, run at 100 MHz without any vendor IP) buffers the
samples while the computer does not read them, with a checksum on every group of lines.

- Sources: `rtl/` (Verilog, top module `dla16_top`), `constraints/dla16.fdc` (pins and clocks).
- Build: `python fpga/build.py [--pds-bin DIR] [--jobs N]` gives `build-fpga/dla16_fpga.bin`. Install it with
  `python tools/dla16_flash.py fpga build-fpga/dla16_fpga.bin`. The build adds the text "megabyte DLA16 FPGA design
  XXXX" after the bitstream; install tools (this repository's scripts, bitoscope) know the image by it.

- It is built with Pango Design Suite (PDS) and its licence, by a script of its own; the CMake build of the MCU
  firmware does not need PDS.
- Files that PDS generates (IP cores, simulation models, reports, bitstreams, project folders) are not kept in this
  repository; the build makes them again.
- Licence: MIT, like the rest of the repository.
