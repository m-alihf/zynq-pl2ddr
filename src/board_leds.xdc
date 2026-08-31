## ---------------------------------------------------------------------------
##  Status LED constraints  --  Mitra-7020 (Artemis Karia), xc7z020clg400-2
##
##  !!! EVERYTHING BELOW IS COMMENTED OUT ON PURPOSE !!!
##
##  Do NOT uncomment until you know the real LED pin numbers for YOUR board.
##  Constraining a signal to the wrong pin can drive a pin that is an input
##  on the board (clock, button, transceiver...) and cause pin contention.
##
##  Until you have the pins: do NOT "Make External" o_done / o_error in the
##  Block Design. Use the ILA + the ARM serial output instead - they prove
##  the design works just as well. The LEDs are only a convenience.
##
##  HOW TO FIND THE PINS
##  --------------------
##  1) Ask the vendor for the board master XDC (usually shipped with the
##     board files, in a "constraints" or "xdc" folder).
##
##  2) Or check whether the board file already declares the LEDs. In the
##     Vivado Tcl Console:
##
##        get_board_part_interfaces -of_objects [get_board_parts -of_objects [current_project]]
##
##     If you see something like "leds_4bits" or "led_8bits", you do not need
##     this file at all - open the Block Design, go to the "Board" tab in the
##     Sources window, and drag the LED interface straight onto the canvas.
##     Vivado then writes the pin constraints for you.
##
##  3) Or dump the pin locations the board file knows about:
##
##        set bp [get_board_parts -of_objects [current_project]]
##        foreach i [get_board_part_interfaces -of_objects $bp] {
##            puts "$i  ->  [get_property PREFERRED_IPS $i]"
##        }
## ---------------------------------------------------------------------------


## ---- once you know the pins, replace <PIN> and uncomment ------------------

## o_done  : goes high after the AXI write completed with BRESP = OKAY
# set_property -dict { PACKAGE_PIN <PIN>  IOSTANDARD LVCMOS33 } [get_ports { o_done_0 }]

## o_error : goes high if BRESP reported SLVERR / DECERR
# set_property -dict { PACKAGE_PIN <PIN>  IOSTANDARD LVCMOS33 } [get_ports { o_error_0 }]


## ---------------------------------------------------------------------------
## NOTE on port names
## When you "Make External" a pin in the Block Design, Vivado appends the cell
## instance suffix, e.g. o_done -> o_done_0. Open the generated wrapper
## (design_1_wrapper.v) and copy the exact names you see there.
## ---------------------------------------------------------------------------

## ---------------------------------------------------------------------------
## IOSTANDARD
## LVCMOS33 assumes the bank is powered at 3.3 V. Many Zynq boards run PL
## banks at 1.8 V or 2.5 V. Check the board schematic - a wrong IOSTANDARD is
## a hard implementation error, so Vivado will tell you if it is wrong.
## ---------------------------------------------------------------------------
