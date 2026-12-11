`timescale 1ns/1ps
// Full-system bench: drives the real PS/2 serial protocol into quarry_core,
// plays through title, help, gameplay and inventory, checks invariants and
// writes PPM screenshots to build/.
module tb_play_mobs;
    import game_pkg::*;
    logic clk = 0;
    logic video_reset = 1;
    logic [3:0] key_n = 4'hF;
    logic reset_switch = 0;
    tri1 ps2_clk, ps2_dat;
    logic drive_clk = 0, drive_dat = 0;
    assign ps2_clk = drive_clk ? 1'b0 : 1'bz;
    assign ps2_dat = drive_dat ? 1'b0 : 1'bz;
    logic [23:0] rgb;
    logic vga_active, vga_hs, vga_vs, fault, kb_strobe, kb_error;
    logic [2:0] session;
    logic [7:0] kb_last_byte;
    logic [16:0] kb_keys;
    int errors = 0;
    int attacks = 0;          // written only here
    logic [3:0] seen_dmg = 0;
    always @(posedge clk) if (dut.attack_en) begin
        attacks <= attacks + 1;
        seen_dmg <= dut.attack_damage;
    end
    int attacks_before;

    always #20 clk = !clk;

    quarry_core #(.STABLE_CYCLES(4), .ENABLE_MOBS(1)) dut (
        .pixel_clk(clk), .video_reset, .key_n, .reset_switch, .ps2_clk, .ps2_dat,
        .usb_keys(17'd0), .rgb, .vga_active, .vga_hs, .vga_vs, .fault, .session,
        .kb_last_byte, .kb_strobe, .kb_error, .kb_keys);

    // ---------------- PS/2 device model (keyboard -> host)
    task automatic ps2_byte(input logic [7:0] b);
        logic [10:0] frame;
        frame = {1'b1, ~^b, b, 1'b0};
        for (int i = 0; i < 11; i++) begin
            drive_dat = !frame[i];
            repeat (500) @(posedge clk);
            drive_clk = 1;
            repeat (500) @(posedge clk);
            drive_clk = 0;
        end
        drive_dat = 0;
        repeat (1500) @(posedge clk);
    endtask

    task automatic press(input logic [7:0] code);
        ps2_byte(code);
    endtask
    task automatic release_key(input logic [7:0] code);
        ps2_byte(8'hF0);
        ps2_byte(code);
    endtask
    task automatic tap(input logic [7:0] code);
        press(code);
        wait_frames(2);
        release_key(code);
        wait_frames(1);
    endtask

    task automatic wait_frames(input int n);
        for (int i = 0; i < n; i++) begin
            @(posedge clk iff dut.frame_tick);
            @(posedge clk);
        end
    endtask

    // ---------------- screenshot
    task automatic shot(input string name);
        int fd, count;
        fd = $fopen({"build/", name, ".ppm"}, "wb");
        $fwrite(fd, "P6\n640 480\n255\n");
        // start at the top of a frame
        @(posedge clk iff (dut.x == 0 && dut.y == 0));
        count = 0;
        while (count < 640*480) begin
            @(posedge clk);
            if (vga_active) begin
                $fwrite(fd, "%c%c%c", rgb[23:16], rgb[15:8], rgb[7:0]);
                count++;
            end
        end
        $fclose(fd);
        $display("shot %s at mode %0d", name, session);
    endtask

    task automatic check(input logic cond, input string what);
        if (!cond) begin
            errors++;
            $display("FAIL: %s", what);
        end else
            $display("ok:   %s", what);
    endtask

    logic last_lvl = 0;
    always @(posedge clk) begin
        if (dut.game.lvl !== last_lvl) begin
            $display("  level %0d -> %0d at t=%0t step=%0d down_press=%0d jump=%0d", last_lvl, dut.game.lvl, $time,
                     dut.game.step, dut.game.cap.down_press, dut.game.cap.jump);
            last_lvl = dut.game.lvl;
        end
        if (0 && dut.game.step == 10 && dut.game.cap.use_held && dut.game.mode == M_PLAY && $time > 64'd3400000000)
            $display("  ACT tt=%0d ti=%0d res=%0d,%0d,%0d frames=%0d prog=%0d place=%0d sel=%0d", dut.game.tt, dut.game.ti,
                dut.game.res[0], dut.game.res[1], dut.game.res[2], dut.game.frames, dut.game.prog, dut.game.act_place, dut.game.sel_item);
        if (dut.inv_add) $display("  inv add item %0d x%0d", dut.inv_add_item, dut.inv_add_count);
        if (dut.inv_use_one) $display("  inv use one from slot %0d", dut.scene.selected);
    end

    // ---------------- writes only in vertical blank
    always @(posedge clk) begin
        if (dut.game.game_write && !dut.vblank) begin
            errors++;
            $display("FAIL: game write outside vblank");
        end
    end

    function automatic tile_t tile_at(input logic level, input int tx, input int ty);
        return dut.world.cells[{level, 9'(tx), 5'(ty)}];
    endfunction

    int tx, ty, prev_val;
    tile_t t;
    int active, hurts, onscreen, shots;
    always @(posedge clk) if (dut.hurt_en) hurts++;
    initial begin
        hurts = 0; shots = 0;
        repeat (20) @(posedge clk);
        video_reset = 0;
        wait (session == M_PLAY - 0 || session == M_TITLE);
        wait (session == M_TITLE);
        tap(8'h29);
        wait_frames(3);
        check(session == M_PLAY, "game started with mobs enabled");
        // stand still and let mobs come; walk a bit so they get in view
        for (int f = 0; f < 900 && shots < 2; f += 20) begin
            wait_frames(20);
            active = 0; onscreen = 0;
            for (int m = 0; m < 6; m++) if (dut.mob_bus[32*m + 31]) begin
                int mx;
                active++;
                mx = dut.mob_bus[32*m + 16 +: 13];
                if (mx > dut.scene.cam_x && mx < dut.scene.cam_x + 620) onscreen++;
            end
            if (onscreen > 0 && (f > 300 || shots == 0)) begin
                shot(shots == 0 ? "20_mobs_a" : "21_mobs_b");
                shots++;
            end
        end
        $display("active mobs %0d, hurt pulses %0d, health %0d", active, hurts, dut.scene.health);
        check(active > 0, "mobs spawned in the real system");
        check(shots > 0, "a mob walked into view");
        check(!fault, "no watchdog fault with mobs running");
        if (errors == 0) $display("PASS tb_play_mobs");
        else $display("FAILED tb_play_mobs with %0d errors", errors);
        $finish;
    end
endmodule
