# Third-party code

The firmware compiles no third-party source. One file is derived from a library, and the firmware contains two
functions of the toolchain's C library; their license texts are in `licenses/`.

`mcu/src/usb3_link.c` is derived from `wch-ch56x-lib` (https://github.com/hydrausb3/wch-ch56x-lib, commit
`3b056b5246eba7e6a20af828d0284a59e3799883`, 2025-02-24; Apache-2.0; copyright Nanjing Qinheng Microelectronics (WCH),
Benjamin Vernoux, Quarkslab). Apache-2.0 section 4: modified files carry this notice here and in the file. It follows the
link bring-up, link interrupt and bus reset sequences of the library's `usb/usb30.c` (`usb30_init`, `usb30_deinit`,
`LINK_IRQHandler`, `USB30_BusReset`), rewritten as plain functions without the library's device state; it keeps the
library's license, copyright lines and license notice. The rest of the USB 3 device layer (`mcu/src/usb3*.c`) is the
project's own. The register addresses and bit values of `mcu/src/usb3_registers.h` were checked against `drv/CH56xSFR.h`
of `wch-ch56x-bsp` (https://github.com/hydrausb3/wch-ch56x-bsp, commit `eb6318d0c61c05baa527f59c47e5b967e4e9b00e`).

The firmware also contains `memcpy` and `memset` from newlib, the C library that comes with the RISC-V toolchain (xPack GNU
RISC-V Embedded GCC 15.2.0, newlib 4.5.0.20241231). newlib's code is under several BSD-style licenses, all collected in its
`COPYING.NEWLIB`.

License texts, copied unchanged, in `licenses/`:

| File | License of |
|---|---|
| `wch-ch56x-lib-LICENSE` | `mcu/src/usb3_link.c` (Apache-2.0), from `LICENSE` of `wch-ch56x-lib` at the commit above |
| `newlib-COPYING.NEWLIB` | newlib, from the toolchain's `distro-info/licenses/newlib-4.5.0.20241231/COPYING.NEWLIB` |
