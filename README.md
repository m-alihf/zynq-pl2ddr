# Zynq 7020 — نوشتن از FPGA در DDR و خواندن با ARM

نوشتن یک کلمه ۳۲ بیتی از PL در DDR از طریق پورت `S_AXI_HP0` و خواندن آن توسط ARM.

| مورد | مقدار |
|---|---|
| ابزار | Vivado 2019.1 + Xilinx SDK 2019.1 |
| قطعه | xc7z020clg400-2 (Mitra-7020 / Artemis Karia) |
| آدرس مقصد | `0x10000000` |
| مقدار | `0xDEADBEEF` |
| مسیر | `axi_ddr_writer` → AXI Interconnect → `S_AXI_HP0` → DDR Controller → DDR3 |

## چرا 0x10000000 و نه 0x00100000؟

linker script پیش‌فرض BSP در Zynq، برنامه ARM را از `0x00100000` در DDR لود می‌کند.
نوشتن FPGA در آن آدرس یعنی خراب کردن کد در حال اجرای ARM.
`0x10000000` (۲۵۶MB) کاملاً خارج از محدوده برنامه است.

## فایل‌ها

```
src/axi_ddr_writer.v        AXI4 Master — قلب پروژه
src/board_leds.xdc          پین LEDهای وضعیت (فعلاً کامنت‌شده)
sdk/main.c                  برنامه ARM
scripts/build_project.tcl   ساخت خودکار کل پروژه (اختیاری)
```

## پارامترهای قابل تنظیم در `axi_ddr_writer.v`

| پارامتر | پیش‌فرض | توضیح |
|---|---|---|
| `C_TARGET_ADDR` | `0x10000000` | آدرس مقصد |
| `C_WRITE_DATA` | `0xDEADBEEF` | مقدار نوشته‌شده |
| `C_START_DELAY` | `1000` | تاخیر بعد از reset (کلاک) |
| `C_PERIODIC` | `0` | `1` = نوشتن تکراری با مقدار افزایشی (برای دیباگ) |
| `C_PERIOD_CYCLES` | `100000000` | فاصله نوشتن‌ها در حالت periodic |

اگر `C_TARGET_ADDR` را عوض کردید، `TARGET_ADDR` در `sdk/main.c` را هم عوض کنید.

## مراحل کوتاه

1. پروژه جدید Vivado با board file خودِ برد (Mitra-7020).
2. `axi_ddr_writer.v` را Add Sources کنید.
3. Block Design بسازید → `ZYNQ7 Processing System` → Run Block Automation.
4. دابل‌کلیک روی PS → **PS-PL Configuration → HP Slave AXI Interface → S AXI HP0 = ✔**، عرض داده = **32**.
5. راست‌کلیک روی canvas → **Add Module** → `axi_ddr_writer`.
6. Run Connection Automation (اینترکانکت و proc_sys_reset خودکار اضافه می‌شود).
7. (اختیاری) `o_done` و `o_error` را Make External کنید — فقط اگر پین LED برد را می‌دانید.
8. Address Editor: مطمئن شوید `S_AXI_HP0_DDR_LOWOCM` از `0x00000000` با range حداقل `512M` مپ شده.
9. Validate → Create HDL Wrapper → Generate Bitstream.
10. File → Export → Export Hardware (**Include bitstream ✔**) → Launch SDK.
11. در SDK: New Application Project (Hello World) → محتوای `helloworld.c` را با `sdk/main.c` جایگزین کنید.
12. Program FPGA → Run As → Launch on Hardware → خروجی را روی UART (115200) ببینید.

یا به‌جای مراحل ۱ تا ۹: `vivado -mode batch -source scripts/build_project.tcl`

## ✅ وضعیت: تست‌شده و کارکرده روی سخت‌افزار (۲۰۲۶/۰۸/۳۱)

روی Mitra-7020 با Vivado/SDK 2019.1 در **هر دو حالت** اجرا و تأیید شد:
- تک‌شات (`C_PERIODIC=0`): ARM دقیقاً `0xDEADBEEF` را خواند → `[PASS]`
- تکراری (`C_PERIODIC=1`): صدها تراکنش پشت‌سرهم بدون یک خطای AXI
- ARM با `Xil_DCacheInvalidateRange` مقدار به‌روز را می‌خواند
- کلاک PL از روی نرخ شمارنده تأیید شد: دقیقاً ۱۰۰ مگاهرتز

## ⚠️ تله‌ای که وقت گرفت: bitstream کهنه در SDK

`Export Hardware` در Vivado 2019.1 وقتی SDK باز است، نسخه‌ی
`<proj>.sdk/design_1_wrapper_hw_platform_0/design_1_wrapper.bit` را
**بی‌صدا به‌روز نمی‌کند** — mtime عوض می‌شود ولی محتوا کهنه می‌ماند.

**تشخیص** — تاریخ سنتز داخل هدر bit فایل را بخوانید (نه mtime):
```bash
head -c 160 "<path>/design_1_wrapper.bit" | strings | tail -2
```
باید با زمان آخرین Generate Bitstream بخواند.

**پیشگیری** — در پنجره `Program FPGA` همیشه با Browse مستقیم این را بدهید:
```
<proj>/<proj>.runs/impl_1/design_1_wrapper.bit
```
این مسیر هیچ‌وقت کهنه نمی‌شود.

### دو حالت کاری

| | `C_PERIODIC = 0` | `C_PERIODIC = 1` |
|---|---|---|
| رفتار PL | یک بار می‌نویسد | هر ثانیه، مقدار افزایشی |
| مقدار در DDR | دقیقاً `0xDEADBEEF` | `0xDEADBEEF + n` |
| در `main.c` | `PL_PERIODIC 0` | `PL_PERIODIC 1` |
| کاربرد | خواسته اصلی | دیباگ و اثبات زنده بودن |

⚠️ `C_PERIODIC` در Block Design و `PL_PERIODIC` در `main.c` باید همیشه یکی باشند.

## مشخصات تأییدشده برد (Mitra-7020 / Artemis Karia)

از `get_property` روی بلوک PS استخراج و تأیید شد:

| مورد | مقدار | نتیجه |
|---|---|---|
| قطعه | `xc7z020clg400-2` | — |
| تراشه DDR | `MT41K256M16 RE-125` | DDR3 |
| ظرفیت | 4096 Mbits × 16-bit = **512 MB** | — |
| بالاترین آدرس DDR | `0x1FFFFFFF` | ✅ `0x10000000` امن است |
| UART فعال | **UART0** روی `MIO 10..11` | ⚠️ `stdout` باید `ps7_uart_0` باشد |
| Bank0 / Bank1 I/O | LVCMOS 3.3 / LVCMOS 1.8 | — |

### نکته UART
برد UART1 ندارد. در SDK بعد از ساخت اپلیکیشن، `system.mss` را باز کنید →
`Modify this BSP's Settings` → `standalone` → مطمئن شوید:
```
stdin  = ps7_uart_0
stdout = ps7_uart_0
```

### نکته LED
پین‌های LED هنوز نامعلوم است. `o_done`/`o_error` را External نکنید
(فایل `board_leds.xdc` کامنت شده است). صحت کار از خروجی UART تأیید می‌شود.

## چک‌لیست دیباگ

| نشانه | علت محتمل |
|---|---|
| `o_done` روشن نمی‌شود (LD0 خاموش) | `AWREADY` هرگز نیامده — کلاک/ریست به Interconnect وصل نیست |
| `o_error` روشن است (LD1) | `BRESP = DECERR` — آدرس در Address Editor مپ نشده |
| ARM مقدار قدیمی می‌خواند | `Xil_DCacheInvalidateRange` فراموش شده |
| ARM صفر می‌خواند | `S_AXI_HP0_ACLK` وصل نیست، یا HP0 در PS فعال نشده |
| ARM چیز تصادفی می‌خواند | آدرس با ناحیه برنامه ARM تداخل دارد |
| هیچ خروجی UART نیست | UART1 در MIO فعال نیست یا baud غلط است |

برای دیباگ عمیق: روی `M_AXI` راست‌کلیک → **Debug** → ILA اضافه کنید و
`AWVALID/AWREADY/WVALID/WREADY/BVALID/BRESP` را ببینید.
تریگر روی `AWVALID = 1`.
