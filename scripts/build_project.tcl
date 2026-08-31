#=============================================================================
#  build_project.tcl  --  Vivado 2019.1
#
#  Builds the whole project non-interactively:
#     Zynq PS  +  axi_ddr_writer  +  AXI Interconnect  ->  S_AXI_HP0  ->  DDR
#
#  PREREQUISITE:
#     Your board's board file must be installed, otherwise the PS gets no
#     DDR / MIO preset and DDR will not work at all.
#     Vendor board files go into:
#        <Vivado>/2019.1/data/boards/board_files/
#
#  FINDING YOUR board_part STRING:
#     In the Vivado Tcl Console, run:
#        get_board_parts -filter {NAME =~ "*7020*"}
#     Copy the exact string it prints into board_part below.
#     If you leave board_part empty ("") the script still works, but the PS
#     gets NO DDR preset - you would have to enter the DDR timing by hand.
#
#  RUN:
#     Vivado GUI  -> Tools > Run Tcl Script...
#     or on the shell:
#        vivado -mode batch -source build_project.tcl
#=============================================================================

#--- edit these three lines for a different board -----------------------------
set proj_name   "fpga_ddr_arm"
set part_name   "xc7z020clg400-2"
set board_part  ""
#   Mitra-7020 (Artemis Karia) -> xc7z020clg400-2 / run get_board_parts to find it
#   Zybo Z7-20                 -> xc7z020clg400-1 / digilentinc.com:zybo-z7-20:part0:1.0
#   ZedBoard                   -> xc7z020clg484-1 / em.avnet.com:zed:part0:1.4
#------------------------------------------------------------------------------

set script_dir [file dirname [file normalize [info script]]]
set src_dir    [file normalize "$script_dir/../src"]
set out_dir    [file normalize "$script_dir/../vivado"]

file mkdir $out_dir

# set to 1 only after you have filled in the real LED pins in board_leds.xdc
set expose_leds 0

create_project $proj_name $out_dir/$proj_name -part $part_name -force

set have_board 0
if {[string length $board_part] > 0} {
    if {[catch { set_property board_part $board_part [current_project] } msg]} {
        puts "WARNING: could not set board_part '$board_part' : $msg"
    } else {
        set have_board 1
    }
}
if {!$have_board} {
    puts "WARNING: no board_part set - the PS will NOT get a DDR preset."
    puts "         Run 'get_board_parts' and fill in board_part at the top."
}

# ---- 1. add our RTL --------------------------------------------------------
add_files -norecurse [glob $src_dir/*.v]
add_files -fileset constrs_1 -norecurse [glob $src_dir/*.xdc]
update_compile_order -fileset sources_1

# ---- 2. block design -------------------------------------------------------
create_bd_design "design_1"

# ---- 2a. Zynq PS -----------------------------------------------------------
create_bd_cell -type ip -vlnv xilinx.com:ip:processing_system7 ps7
apply_bd_automation -rule xilinx.com:bd_rule:processing_system7 \
    -config [list make_external "FIXED_IO, DDR" \
                  apply_board_preset $have_board \
                  Master "Disable" Slave "Disable" ] [get_bd_cells ps7]

# enable the High-Performance slave port, 32-bit wide
set_property -dict [list \
    CONFIG.PCW_USE_S_AXI_HP0        {1} \
    CONFIG.PCW_S_AXI_HP0_DATA_WIDTH {32} \
] [get_bd_cells ps7]

# ---- 2b. our AXI master (added as a plain RTL module) ----------------------
create_bd_cell -type module -reference axi_ddr_writer writer_0

# parameters - change the target address / value here
set_property -dict [list \
    CONFIG.C_TARGET_ADDR {0x10000000} \
    CONFIG.C_WRITE_DATA  {0xDEADBEEF} \
    CONFIG.C_PERIODIC    {0} \
] [get_bd_cells writer_0]

# ---- 2c. let Vivado insert the interconnect + reset block ------------------
apply_bd_automation -rule xilinx.com:bd_rule:axi4 \
    -config [list Clk_master {/ps7/FCLK_CLK0 (100 MHz)} \
                  Clk_slave  {/ps7/FCLK_CLK0 (100 MHz)} \
                  Clk_xbar   {/ps7/FCLK_CLK0 (100 MHz)} \
                  Master     {/writer_0/M_AXI} \
                  Slave      {/ps7/S_AXI_HP0} \
                  ddr_seg    {Auto} \
                  intc_ip    {New AXI Interconnect} \
                  master_apm {0} ] [get_bd_intf_pins ps7/S_AXI_HP0]

# ---- 2d. status pins out to LEDs (only if you have real pin constraints) ---
if {$expose_leds} {
    make_bd_pins_external -name o_done_0  [get_bd_pins writer_0/o_done]
    make_bd_pins_external -name o_error_0 [get_bd_pins writer_0/o_error]
} else {
    puts "INFO: LEDs not exposed. Verify via the ARM serial output / ILA."
}

# ---- 3. address map --------------------------------------------------------
assign_bd_address
# make sure HP0 covers our target address (0x00000000 .. 0x3FFFFFFF)
catch {
    set_property offset 0x00000000 [get_bd_addr_segs {writer_0/M_AXI/SEG_ps7_HP0_DDR_LOWOCM}]
    set_property range  1G         [get_bd_addr_segs {writer_0/M_AXI/SEG_ps7_HP0_DDR_LOWOCM}]
}

regenerate_bd_layout
validate_bd_design
save_bd_design

# ---- 4. wrapper + bitstream -----------------------------------------------
set bd_file [get_files design_1.bd]
make_wrapper -files $bd_file -top
add_files -norecurse [file dirname $bd_file]/hdl/design_1_wrapper.v
set_property top design_1_wrapper [current_fileset]
update_compile_order -fileset sources_1

launch_runs impl_1 -to_step write_bitstream -jobs 4
wait_on_run impl_1

puts "=================================================="
puts " Bitstream done."
puts " Now: File > Export > Export Hardware (include bitstream)"
puts " Then: File > Launch SDK"
puts "=================================================="
