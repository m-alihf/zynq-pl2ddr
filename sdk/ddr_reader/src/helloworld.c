/*****************************************************************************
 * main.c  --  Zynq PS (ARM Cortex-A9) side
 *
 * Reads back the value that the PL (FPGA) wrote into DDR through S_AXI_HP0.
 *
 * IMPORTANT - the cache:
 *   The PL writes to DDR through the HP port, which does NOT snoop the
 *   ARM L1/L2 caches. If the ARM has that address cached, Xil_In32() would
 *   return a stale value. Xil_DCacheInvalidateRange() forces the CPU to
 *   drop its cached copy and re-fetch from real DDR.
 *
 * Build in Xilinx SDK 2019.1: replace helloworld.c with this file.
 *****************************************************************************/

#include <stdio.h>
#include "platform.h"
#include "xil_printf.h"
#include "xil_cache.h"
#include "xil_io.h"
#include "xparameters.h"
#include "sleep.h"

/* Must match C_TARGET_ADDR in axi_ddr_writer.v */
#define TARGET_ADDR     0x10000000U

/* Must match C_WRITE_DATA in axi_ddr_writer.v */
#define EXPECTED_VALUE  0xDEADBEEFU

/* Must match C_PERIODIC in axi_ddr_writer.v.
 * With C_PERIODIC = 1 the PL writes EXPECTED_VALUE + n, where n is its write
 * counter. So the test is not "equal to" but "EXPECTED_VALUE plus a small n".
 * A byte mask does not work here: the counter carries out of the low byte
 * after 256 writes (0xDEADBEFF -> 0xDEADBF00). */
#define PL_PERIODIC     0

#if PL_PERIODIC
  #define PL_COUNT_LIMIT 0x00100000U  /* ~1M writes = ~12 days at 1 Hz */
#else
  #define PL_COUNT_LIMIT 0x00000001U  /* single-shot: only n == 0 is valid */
#endif

/* Unsigned wrap makes this reject anything below EXPECTED_VALUE too. */
#define IS_PL_VALUE(v)  (((u32)((v) - EXPECTED_VALUE)) < PL_COUNT_LIMIT)

/* Cortex-A9 cache line = 32 bytes. Invalidate at least one full line. */
#define CACHE_LINE_SIZE 32U

/* A value the PL would never write - used to prove the write is live */
#define SENTINEL        0xA5A5A5A5U

/*---------------------------------------------------------------------------*/
static u32 ddr_read_uncached(u32 addr)
{
    Xil_DCacheInvalidateRange((INTPTR)addr, CACHE_LINE_SIZE);
    return Xil_In32(addr);
}

static void ddr_write_flushed(u32 addr, u32 value)
{
    Xil_Out32(addr, value);
    Xil_DCacheFlushRange((INTPTR)addr, CACHE_LINE_SIZE);
}

/*---------------------------------------------------------------------------*/
int main(void)
{
    u32 value;
    int i;

    init_platform();

    xil_printf("\r\n");
    xil_printf("==================================================\r\n");
    xil_printf("  Zynq 7020 : PL -> DDR -> PS demo\r\n");
    xil_printf("  Target address : 0x%08X\r\n", TARGET_ADDR);
    xil_printf("  Expected value : 0x%08X\r\n", EXPECTED_VALUE);
    xil_printf("==================================================\r\n\r\n");

    /*-----------------------------------------------------------------------
     * STEP 1 - read what is already there.
     * The PL writes right after the bitstream is loaded, which happens
     * BEFORE this ELF starts running, so the value should already be in DDR.
     *----------------------------------------------------------------------*/
    xil_printf("[1] Reading current DDR content...\r\n");

    for (i = 0; i < 10; i++) {
        value = ddr_read_uncached(TARGET_ADDR);
        xil_printf("    attempt %2d : 0x%08X", i, value);
        if (IS_PL_VALUE(value)) {
            xil_printf("   <-- MATCH\r\n");
            break;
        }
        xil_printf("\r\n");
        usleep(200000);   /* 200 ms */
    }

    if (!IS_PL_VALUE(value)) {
        xil_printf("\r\n    [FAIL] PL value not found in DDR.\r\n");
        xil_printf("           See the debug checklist in README.md\r\n");
    } else {
        xil_printf("\r\n    [PASS] The FPGA successfully wrote to DDR!\r\n");
#if PL_PERIODIC
        xil_printf("           (PL write counter n = %d)\r\n",
                   (int)(value - EXPECTED_VALUE));
#endif
    }

    /*-----------------------------------------------------------------------
     * STEP 2 - prove the write is really coming from the PL.
     * Overwrite the location with a sentinel and keep polling. If the PL is
     * built with C_PERIODIC = 1 you will see the sentinel get replaced.
     * With C_PERIODIC = 0 (single-shot) the sentinel stays until you
     * re-program the FPGA from SDK, which re-triggers the write.
     *----------------------------------------------------------------------*/
    xil_printf("\r\n[2] Writing sentinel 0x%08X and watching...\r\n", SENTINEL);
    xil_printf("    (re-program the FPGA now to see it change in single-shot mode)\r\n\r\n");

    ddr_write_flushed(TARGET_ADDR, SENTINEL);

    while (1) {
        value = ddr_read_uncached(TARGET_ADDR);

        if (value == SENTINEL) {
            xil_printf("    0x%08X  (still sentinel - PL has not written yet)\r\n", value);
        } else if (!IS_PL_VALUE(value)) {
            xil_printf("    0x%08X  <-- UNEXPECTED, not a PL value\r\n", value);
        } else {
            xil_printf("    0x%08X  <-- PL wrote this!\r\n", value);
        }

        sleep(1);
    }

    cleanup_platform();
    return 0;
}
