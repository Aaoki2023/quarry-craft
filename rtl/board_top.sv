module board_top (
    input logic CLOCK_50,
    input logic [3:0] KEY,
    input logic [9:0] SW,
    inout wire PS2_CLK, PS2_DAT,
    output logic [9:0] LEDR,
    output logic [6:0] HEX0, HEX1,
    output logic [7:0] VGA_R, VGA_G, VGA_B,
    output logic VGA_CLK, VGA_BLANK_N, VGA_HS, VGA_VS, VGA_SYNC_N
);
    logic pixel_clk = 0;
    logic [3:0] startup = 0;

    // The divider output uses the global clock network. All game and video
    // registers are in this 25 MHz domain.
    always_ff @(posedge CLOCK_50)
        pixel_clk <= !pixel_clk;

    always_ff @(posedge pixel_clk)
        startup <= {startup[2:0], 1'b1};

    // The DAC samples on the opposite edge from the color registers.
    assign VGA_CLK = !pixel_clk;
    assign VGA_SYNC_N = 1'b0;

    // The keyboard drives the PS/2 lines; the FPGA only listens.
    assign PS2_CLK = 1'bz;
    assign PS2_DAT = 1'bz;

    logic [7:0] kb_byte;
    logic kb_strobe, kb_error;
    logic [16:0] kb_keys;
    logic [21:0] kb_blink;

    quarry_core #(.STABLE_CYCLES(125000)) game (
        .pixel_clk, .video_reset(!startup[3]), .key_n(KEY),
        .reset_switch(SW[9]), .ps2_clk(PS2_CLK), .ps2_dat(PS2_DAT),
        .rgb({VGA_R, VGA_G, VGA_B}), .vga_active(VGA_BLANK_N),
        .vga_hs(VGA_HS), .vga_vs(VGA_VS), .fault(LEDR[3]), .session(LEDR[2:0]),
        .kb_last_byte(kb_byte), .kb_strobe, .kb_error, .kb_keys
    );

    // Keyboard debug: LEDR[4] flashes on each received byte, LEDR[5] latches
    // a framing/parity error, LEDR[9:6] show A, D, W, S held. HEX1:HEX0 show
    // the last scan-code byte.
    always_ff @(posedge pixel_clk) begin
        if (kb_strobe) kb_blink <= '1;
        else if (kb_blink != 0) kb_blink <= kb_blink - 1'b1;
    end
    assign LEDR[4] = kb_blink != 0;
    assign LEDR[5] = kb_error;
    assign LEDR[9:6] = {kb_keys[0], kb_keys[1], kb_keys[2], kb_keys[3]};

    function automatic logic [6:0] seg(input logic [3:0] v);   // active low
        case (v)
            4'h0: return 7'b1000000; 4'h1: return 7'b1111001;
            4'h2: return 7'b0100100; 4'h3: return 7'b0110000;
            4'h4: return 7'b0011001; 4'h5: return 7'b0010010;
            4'h6: return 7'b0000010; 4'h7: return 7'b1111000;
            4'h8: return 7'b0000000; 4'h9: return 7'b0010000;
            4'hA: return 7'b0001000; 4'hB: return 7'b0000011;
            4'hC: return 7'b1000110; 4'hD: return 7'b0100001;
            4'hE: return 7'b0000110; default: return 7'b0001110;
        endcase
    endfunction
    assign HEX0 = seg(kb_byte[3:0]);
    assign HEX1 = seg(kb_byte[7:4]);
endmodule
