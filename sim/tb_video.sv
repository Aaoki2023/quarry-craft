module tb_video;
    import game_pkg::*;
    logic clk = 0;
    always #5 clk = ~clk;
    logic reset = 1;
    wire [23:0] rgb;
    wire active, hs, vs, fault;
    wire [2:0] session;
    int visible, horizontal_low, vertical_low, ticks;
    logic [3:0] key_n = 4'b1111;
    logic [2:0] expected_timing;
    quarry_core #(.STABLE_CYCLES(4)) dut (
        .pixel_clk(clk), .video_reset(reset), .key_n,
        .build_switch(1'b0), .reset_switch(1'b0), .rgb,
        .vga_active(active), .vga_hs(hs), .vga_vs(vs), .fault, .session
    );

    task automatic video_frame;
        visible = 0;
        horizontal_low = 0;
        vertical_low = 0;
        ticks = 0;
        for (int y = 0; y < 525; y++) begin
            for (int x = 0; x < 800; x++) begin
                assert (dut.x == x && dut.y == y && !fault)
                    else $fatal(1, "Raster mismatch or watchdog fault");
                visible += int'(dut.active);
                horizontal_low += int'(!dut.hs);
                vertical_low += int'(!dut.vs);
                ticks += int'(dut.frame_tick);
                assert (dut.hs == !(x >= 656 && x < 752) &&
                    dut.vs == !(y >= 490 && y < 492)) else $fatal(1, "Bad sync windows");
                expected_timing = {dut.renderer.pixel_active, dut.renderer.pixel_hs,
                    dut.renderer.pixel_vs};
                @(negedge clk);
                assert ({active, hs, vs} == expected_timing)
                    else $fatal(1, "Video pipeline delay mismatch");
                if (!active)
                    assert (rgb == 0) else $fatal(1, "Color leaked into blanking");
            end
        end
        assert (visible == 640*480 && horizontal_low == 96*525 &&
            vertical_low == 2*800 && ticks == 1) else $fatal(1, "Incorrect frame totals");
    endtask

    initial begin
        repeat (3) @(negedge clk);
        reset = 0;
        video_frame();
        assert (session == READY) else $fatal(1, "Initial reload failed");
        key_n[3] = 0;
        video_frame();
        assert (session == PLAY && dut.scene.stock == 0)
            else $fatal(1, "Physical ACTION did not launch PLAY");
        key_n[3] = 1;
        fork
            video_frame();
            begin
                wait (dut.x == 56 && dut.y == 374);
                repeat (2) @(negedge clk);
                assert (active && rgb == 24'hF6CD61)
                    else $fatal(1, "Player color or pixel alignment incorrect");
            end
        join
        $display("PASS video: full raster timing, physical start, rendered player, blanking");
        $finish;
    end
endmodule
