module board_top (
    input logic CLOCK_50,
    input logic [3:0] KEY,
    input logic [9:0] SW,
    output logic [3:0] LEDR,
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

    quarry_core #(.STABLE_CYCLES(125000)) game (
        .pixel_clk, .video_reset(!startup[3]), .key_n(KEY),
        .build_switch(SW[0]), .reset_switch(SW[9]),
        .rgb({VGA_R, VGA_G, VGA_B}), .vga_active(VGA_BLANK_N),
        .vga_hs(VGA_HS), .vga_vs(VGA_VS), .fault(LEDR[3]), .session(LEDR[2:0])
    );
endmodule
