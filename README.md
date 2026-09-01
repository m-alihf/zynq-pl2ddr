# Zynq 7020 — Writing from FPGA to DDR and Reading via ARM

Writing a 32-bit word from the PL into DDR through the `S_AXI_HP0` port, then reading it back from the ARM.

| Item | Value |
|---|---|
| Tools | Vivado 2019.1 + Xilinx SDK 2019.1 |
| Part | xc7z020clg400-2 (Mitra-7020 / Artemis Karia) |
| Target address | `0x10000000` |
| Value | `0xDEADBEEF` |
| Path | `axi_ddr_writer` → AXI Interconnect → `S_AXI_HP0` → DDR Controller → DDR3 |

## Why 0x10000000 and not 0x00100000?

The BSP's default linker script loads the ARM program into DDR starting at `0x00100000`.
Writing the FPGA to that address would corrupt the code the ARM is currently running.
`0x10000000` (256MB) is well outside the program's range.

## Files

```
src/axi_ddr_writer.v        AXI4 Master — the heart of the project
src/board_leds.xdc          status LED pins (currently commented out)
sdk/main.c                  ARM-side program (quick-reference copy)
sdk/ddr_reader/             full Xilinx SDK application project (importable as-is)
sdk/bsp_settings.mss        BSP configuration used for the ddr_reader_bsp (stdin/stdout, driver versions)
scripts/build_project.tcl   unattended build of the whole project (optional)
```

## Building the ARM application

`sdk/ddr_reader/` is a complete Xilinx SDK 2019.1 application project (`.project`, `.cproject`,
and `src/`), ready to import directly:

1. Xilinx SDK → **File → Import → General → Existing Projects into Workspace** → point it at `sdk/ddr_reader`.
2. Also create the matching BSP: **File → New → Board Support Package**, target `standalone`,
   OS/driver versions per `sdk/bsp_settings.mss`, and set `stdin`/`stdout` to `ps7_uart_0` (see
   the UART note below). Name it `ddr_reader_bsp` to match the project reference, or update
   `sdk/ddr_reader/.cproject`'s BSP path if you name it differently.
3. Build. The BSP itself isn't tracked in git — Xilinx regenerates it from the hardware platform
   (`.hdf`/`.xsa`) each time, so committing it would just be stale, regenerable binary noise.

`sdk/main.c` stays as a plain-text copy of the same code for quick reading without opening SDK —
it's identical to `sdk/ddr_reader/src/helloworld.c`.

## Configurable parameters in `axi_ddr_writer.v`

| Parameter | Default | Description |
|---|---|---|
| `C_TARGET_ADDR` | `0x10000000` | Target address |
| `C_WRITE_DATA` | `0xDEADBEEF` | Value written |
| `C_START_DELAY` | `1000` | Delay after reset (clocks) |
| `C_PERIODIC` | `0` | `1` = write repeatedly with an incrementing value (useful for debugging) |
| `C_PERIOD_CYCLES` | `100000000` | Interval between writes in periodic mode |

If you change `C_TARGET_ADDR`, also change `TARGET_ADDR` in `sdk/main.c`.

## Quick steps

1. New Vivado project using your board's board file (Mitra-7020).
2. Add Sources: `axi_ddr_writer.v`.
3. Build a Block Design → `ZYNQ7 Processing System` → Run Block Automation.
4. Double-click PS → **PS-PL Configuration → HP Slave AXI Interface → S AXI HP0 = ✔**, data width = **32**.
5. Right-click the canvas → **Add Module** → `axi_ddr_writer`.
6. Run Connection Automation (adds the interconnect and proc_sys_reset automatically).
7. (Optional) Make `o_done` and `o_error` external — only if you know the board's real LED pins.
8. Address Editor: make sure `S_AXI_HP0_DDR_LOWOCM` is mapped from `0x00000000` with a range of at least `512M`.
9. Validate → Create HDL Wrapper → Generate Bitstream.
10. File → Export → Export Hardware (**Include bitstream ✔**) → Launch SDK.
11. In SDK: New Application Project (Hello World) → replace the contents of `helloworld.c` with `sdk/main.c`.
12. Program FPGA → Run As → Launch on Hardware → watch the output on UART (115200).

Or instead of steps 1–9: `vivado -mode batch -source scripts/build_project.tcl`

## ✅ Status: tested and working on hardware (2026-08-31)

Verified on a Mitra-7020 with Vivado/SDK 2019.1 in **both** modes:
- Single-shot (`C_PERIODIC=0`): the ARM read exactly `0xDEADBEEF` → `[PASS]`
- Periodic (`C_PERIODIC=1`): hundreds of consecutive transactions with zero AXI errors
- The ARM reads the up-to-date value via `Xil_DCacheInvalidateRange`
- PL clock verified from the counter rate: exactly 100 MHz

## ⚠️ Time-sink gotcha: stale bitstream in SDK

When SDK is open, `Export Hardware` in Vivado 2019.1 **silently fails to update**
`<proj>.sdk/design_1_wrapper_hw_platform_0/design_1_wrapper.bit` —
the mtime changes but the content stays stale.

**Diagnosis** — read the synthesis date inside the bit file's header (not the mtime):
```bash
head -c 160 "<path>/design_1_wrapper.bit" | strings | tail -2
```
It should match the time of the last Generate Bitstream.

**Prevention** — in the `Program FPGA` window, always Browse directly to:
```
<proj>/<proj>.runs/impl_1/design_1_wrapper.bit
```
This path is never stale.

### Two operating modes

| | `C_PERIODIC = 0` | `C_PERIODIC = 1` |
|---|---|---|
| PL behavior | writes once | increments the value every second |
| Value in DDR | exactly `0xDEADBEEF` | `0xDEADBEEF + n` |
| In `main.c` | `PL_PERIODIC 0` | `PL_PERIODIC 1` |
| Use case | primary goal | debugging / proving it's alive |

⚠️ `C_PERIODIC` in the Block Design and `PL_PERIODIC` in `main.c` must always match.

## Verified board specs (Mitra-7020 / Artemis Karia)

Extracted and confirmed from `get_property` on the PS block:

| Item | Value | Result |
|---|---|---|
| Part | `xc7z020clg400-2` | — |
| DDR chip | `MT41K256M16 RE-125` | DDR3 |
| Capacity | 4096 Mbits × 16-bit = **512 MB** | — |
| Highest DDR address | `0x1FFFFFFF` | ✅ `0x10000000` is safe |
| Active UART | **UART0** on `MIO 10..11` | ⚠️ `stdout` must be `ps7_uart_0` |
| Bank0 / Bank1 I/O | LVCMOS 3.3 / LVCMOS 1.8 | — |

### UART note
The board has no UART1. In SDK, after creating the application, open `system.mss` →
`Modify this BSP's Settings` → `standalone` → make sure:
```
stdin  = ps7_uart_0
stdout = ps7_uart_0
```

### LED note
The LED pins are still unknown. Do not make `o_done`/`o_error` external
(`board_leds.xdc` is commented out). Correctness is verified via the UART output.

## Debug checklist

| Symptom | Likely cause |
|---|---|
| `o_done` never lights (LD0 off) | `AWREADY` never arrived — clock/reset not connected to the Interconnect |
| `o_error` is lit (LD1) | `BRESP = DECERR` — address not mapped in the Address Editor |
| ARM reads the old value | forgot `Xil_DCacheInvalidateRange` |
| ARM reads zero | `S_AXI_HP0_ACLK` not connected, or HP0 not enabled in the PS |
| ARM reads garbage | address overlaps the ARM program's own memory region |
| No UART output at all | UART1 not enabled on the MIO, or wrong baud rate |

For deep debugging: right-click `M_AXI` → **Debug** → add an ILA and
watch `AWVALID/AWREADY/WVALID/WREADY/BVALID/BRESP`.
Trigger on `AWVALID = 1`.
