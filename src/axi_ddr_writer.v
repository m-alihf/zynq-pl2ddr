`timescale 1ns / 1ps
//=============================================================================
//  axi_ddr_writer.v
//-----------------------------------------------------------------------------
//  Simple AXI4 (Full) Master
//  Job: after coming out of reset, automatically writes one 32-bit word
//       into a fixed address in DDR.
//
//  Data path:  PL --> M_AXI --> AXI Interconnect --> S_AXI_HP0 --> DDR
//
//  Note: the ID signals (AWID/BID) are intentionally omitted. Per the AXI4
//        spec they are optional, and the AXI Interconnect drives 0 for them.
//=============================================================================
module axi_ddr_writer #(
    // Bus widths
    parameter integer C_M_AXI_ADDR_WIDTH = 32,
    parameter integer C_M_AXI_DATA_WIDTH = 32,

    // Destination address in DDR (physical address the ARM reads too)
    parameter [31:0]  C_TARGET_ADDR      = 32'h1000_0000,

    // The value that gets written
    parameter [31:0]  C_WRITE_DATA       = 32'hDEAD_BEEF,

    // How many clocks to wait after reset (1000 clk = 10us @100MHz)
    parameter integer C_START_DELAY      = 1000,

    // 0 = write once only (single-shot)
    // 1 = write every C_PERIOD_CYCLES clocks, incrementing the value
    //     (very useful for debug - ARM can watch the number change)
    parameter integer C_PERIODIC         = 0,
    parameter integer C_PERIOD_CYCLES    = 100000000   // 1 second @100MHz
)(
    //---------------- Clock & Reset -----------------------------------------
    input  wire                                M_AXI_ACLK,
    input  wire                                M_AXI_ARESETN,

    //---------------- Status (wire to LEDs or an ILA) -----------------------
    output wire                                o_done,        // wrote at least once
    output wire                                o_error,       // BRESP reported error
    output wire [31:0]                         o_write_count, // number of writes

    //---------------- AXI4 Write Address Channel ----------------------------
    output wire [C_M_AXI_ADDR_WIDTH-1:0]       M_AXI_AWADDR,
    output wire [7:0]                          M_AXI_AWLEN,
    output wire [2:0]                          M_AXI_AWSIZE,
    output wire [1:0]                          M_AXI_AWBURST,
    output wire                                M_AXI_AWLOCK,
    output wire [3:0]                          M_AXI_AWCACHE,
    output wire [2:0]                          M_AXI_AWPROT,
    output wire [3:0]                          M_AXI_AWQOS,
    output wire                                M_AXI_AWVALID,
    input  wire                                M_AXI_AWREADY,

    //---------------- AXI4 Write Data Channel -------------------------------
    output wire [C_M_AXI_DATA_WIDTH-1:0]       M_AXI_WDATA,
    output wire [(C_M_AXI_DATA_WIDTH/8)-1:0]   M_AXI_WSTRB,
    output wire                                M_AXI_WLAST,
    output wire                                M_AXI_WVALID,
    input  wire                                M_AXI_WREADY,

    //---------------- AXI4 Write Response Channel ---------------------------
    input  wire [1:0]                          M_AXI_BRESP,
    input  wire                                M_AXI_BVALID,
    output wire                                M_AXI_BREADY
);

    //-------------------------------------------------------------------------
    // AWSIZE = log2(number of bytes per beat)
    //   32-bit -> 4 bytes -> 3'b010
    //   64-bit -> 8 bytes -> 3'b011
    //-------------------------------------------------------------------------
    localparam [2:0] AWSIZE_VAL = (C_M_AXI_DATA_WIDTH == 64) ? 3'b011 : 3'b010;

    //-------------------------------------------------------------------------
    // State machine
    //-------------------------------------------------------------------------
    localparam [2:0] ST_WAIT  = 3'd0;  // initial delay after reset
    localparam [2:0] ST_ARM   = 3'd1;  // set up one write transaction
    localparam [2:0] ST_WRITE = 3'd2;  // handshake on AW and W
    localparam [2:0] ST_RESP  = 3'd3;  // wait for the B response
    localparam [2:0] ST_DONE  = 3'd4;  // finished

    reg [2:0]  state;
    reg [31:0] delay_cnt;
    reg [31:0] wr_count;

    reg        awvalid_r;
    reg        wvalid_r;
    reg        bready_r;
    reg        aw_hs_done;   // AW handshake completed
    reg        w_hs_done;    // W  handshake completed
    reg        err_r;
    reg        done_r;

    always @(posedge M_AXI_ACLK) begin
        if (!M_AXI_ARESETN) begin
            state       <= ST_WAIT;
            delay_cnt   <= 32'd0;
            wr_count    <= 32'd0;
            awvalid_r   <= 1'b0;
            wvalid_r    <= 1'b0;
            bready_r    <= 1'b0;
            aw_hs_done  <= 1'b0;
            w_hs_done   <= 1'b0;
            err_r       <= 1'b0;
            done_r      <= 1'b0;
        end
        else begin
            case (state)

            //-----------------------------------------------------------------
            // Give the interconnect and DDR a moment to settle
            //-----------------------------------------------------------------
            ST_WAIT: begin
                if (delay_cnt >= C_START_DELAY) begin
                    delay_cnt <= 32'd0;
                    state     <= ST_ARM;
                end
                else begin
                    delay_cnt <= delay_cnt + 32'd1;
                end
            end

            //-----------------------------------------------------------------
            // Drive AW and W valid at the same time (AXI allows this)
            //-----------------------------------------------------------------
            ST_ARM: begin
                awvalid_r  <= 1'b1;
                wvalid_r   <= 1'b1;
                aw_hs_done <= 1'b0;
                w_hs_done  <= 1'b0;
                bready_r   <= 1'b0;
                state      <= ST_WRITE;
            end

            //-----------------------------------------------------------------
            // AXI golden rule: once VALID is asserted you may not deassert it
            // or change the payload until READY has been seen.
            //-----------------------------------------------------------------
            ST_WRITE: begin
                if (awvalid_r && M_AXI_AWREADY) begin
                    awvalid_r  <= 1'b0;
                    aw_hs_done <= 1'b1;
                end
                if (wvalid_r && M_AXI_WREADY) begin
                    wvalid_r  <= 1'b0;
                    w_hs_done <= 1'b1;
                end
                if (aw_hs_done && w_hs_done) begin
                    bready_r <= 1'b1;
                    state    <= ST_RESP;
                end
            end

            //-----------------------------------------------------------------
            // BRESP: 00=OKAY  01=EXOKAY  10=SLVERR  11=DECERR
            // If the top bit is 1 something went wrong (bad address / slave error)
            //-----------------------------------------------------------------
            ST_RESP: begin
                if (M_AXI_BVALID) begin
                    bready_r <= 1'b0;
                    err_r    <= err_r | M_AXI_BRESP[1];
                    wr_count <= wr_count + 32'd1;
                    state    <= ST_DONE;
                end
            end

            //-----------------------------------------------------------------
            ST_DONE: begin
                done_r <= 1'b1;
                if (C_PERIODIC != 0) begin
                    if (delay_cnt >= C_PERIOD_CYCLES) begin
                        delay_cnt <= 32'd0;
                        state     <= ST_ARM;      // write again
                    end
                    else begin
                        delay_cnt <= delay_cnt + 32'd1;
                    end
                end
                // in single-shot mode it stays here forever
            end

            default: state <= ST_WAIT;
            endcase
        end
    end

    //-------------------------------------------------------------------------
    // Constant AXI outputs
    //-------------------------------------------------------------------------
    assign M_AXI_AWADDR  = C_TARGET_ADDR;
    assign M_AXI_AWLEN   = 8'd0;          // AWLEN=0 means a 1-beat burst
    assign M_AXI_AWSIZE  = AWSIZE_VAL;
    assign M_AXI_AWBURST = 2'b01;         // INCR
    assign M_AXI_AWLOCK  = 1'b0;          // normal access
    assign M_AXI_AWCACHE = 4'b0011;       // bufferable + modifiable
    assign M_AXI_AWPROT  = 3'b000;        // unprivileged, secure, data
    assign M_AXI_AWQOS   = 4'b0000;
    assign M_AXI_AWVALID = awvalid_r;

    // In periodic mode the value increments each time so the change is visible
    assign M_AXI_WDATA   = (C_PERIODIC != 0) ? (C_WRITE_DATA + wr_count)
                                             :  C_WRITE_DATA;
    assign M_AXI_WSTRB   = {(C_M_AXI_DATA_WIDTH/8){1'b1}};  // all bytes valid
    assign M_AXI_WLAST   = 1'b1;          // only 1 beat
    assign M_AXI_WVALID  = wvalid_r;

    assign M_AXI_BREADY  = bready_r;

    //-------------------------------------------------------------------------
    assign o_done        = done_r;
    assign o_error       = err_r;
    assign o_write_count = wr_count;

endmodule
