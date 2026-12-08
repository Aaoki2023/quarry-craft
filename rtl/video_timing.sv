module vga_timing (
    input logic clk, reset,
    output logic [9:0] x, y,
    output logic active, hs, vs, vblank, frame_tick
);
    always_ff @(posedge clk) begin
        if (reset) begin
            x <= 0;
            y <= 0;
        end else if (x == 799) begin
            x <= 0;
            y <= y == 524 ? 10'd0 : y + 1'b1;
        end else begin
            x <= x + 1'b1;
        end
    end

    assign active = x < 640 && y < 480;
    assign hs = !(x >= 656 && x < 752);
    assign vs = !(y >= 490 && y < 492);
    assign vblank = y >= 480;
    assign frame_tick = vblank && y == 480 && x == 0;
endmodule
