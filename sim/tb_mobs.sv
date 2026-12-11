`timescale 1ns/1ps
// Mob bench: mob_ctrl against a behavioural tile RAM and surface-height table,
// plus a mob_render snapshot written to build/mobs.ppm.
//
// Terrain (level 0): surface row 20 for columns < 205, row 19 from 205 on
// (a one-block step up). A stone wall stands on column 230, rows 14-18.
module tb_mobs;
    import game_pkg::*;
    logic clk = 0;
    always #20 clk = !clk;
    logic reset = 1;

    logic enable = 0, mob_go = 0, player_level = 0, player_face_right = 1;
    logic [12:0] player_x;
    logic [8:0] player_y;
    logic attack_en = 0;
    logic [3:0] attack_damage = 0;
    logic [4:0] game_tile, height_row;
    logic mob_done, mob_busy, mob_read, mob_write, mob_in_reach, hurt_en, drop_en;
    logic [14:0] mob_addr;
    logic [4:0] mob_wtile, hurt_amount;
    logic [8:0] height_col;
    logic [5:0] d_item;
    logic [6:0] drop_count;
    logic [239:0] mob_bus;

    mob_ctrl dut (.clk, .reset, .enable, .frame_tick(1'b0), .mob_go,
        .player_x, .player_y, .player_level, .player_face_right,
        .attack_en, .attack_damage, .game_tile, .height_row,
        .mob_done, .mob_busy, .mob_read, .mob_write, .mob_addr, .mob_wtile, .height_col,
        .mob_in_reach, .hurt_en, .hurt_amount, .drop_en, .drop_item(d_item), .drop_count, .mob_bus);

    // ---------------- world model
    tile_t ram [0:32767];
    function automatic int surf(input int col);
        return col < 205 ? 20 : 19;
    endfunction
    always @(posedge clk) begin
        if (mob_write) ram[mob_addr] <= mob_wtile;
        else if (mob_read) game_tile <= ram[mob_addr];
        height_row <= 5'(surf(int'(height_col)));
    end
    task automatic build_world();
        for (int c = 0; c < 512; c++)
            for (int r = 0; r < 32; r++) begin
                ram[{1'b0, 9'(c), 5'(r)}] = (c == 0 || c == 399 || r >= 26) ? T_BEDROCK :
                    (r == surf(c) ? T_GRASS : (r > surf(c) ? T_DIRT : T_AIR));
                ram[{1'b1, 9'(c), 5'(r)}] = T_STONE;
            end
        for (int r = 14; r <= 18; r++) ram[{1'b0, 9'd230, 5'(r)}] = T_STONE;
    endtask

    // ---------------- checks
    int errors = 0, max_cycles = 0, cyc = 0, drops = 0, hurts = 0, hurt_total = 0;
    logic [5:0] last_drop;
    task automatic check(input logic cond, input string what);
        if (!cond) begin errors++; $display("FAIL: %s", what); end
        else $display("ok:   %s", what);
    endtask

    always @(posedge clk) begin
        if (mob_busy) cyc++;
        if (mob_done) begin
            if (cyc > max_cycles) max_cycles = cyc;
            cyc = 0;
        end
        if ((mob_read || mob_write) && mob_addr[14]) begin
            errors++;
            $display("FAIL: mob touched the cave level");
        end
        if (mob_write && !(mob_busy)) begin errors++; $display("FAIL: write outside window"); end
        if (drop_en) begin drops++; last_drop = d_item; $display("  drop item %0d x%0d", d_item, drop_count); end
        if (hurt_en) begin hurts++; hurt_total += hurt_amount; end
    end

    // no mob ever below the original surface
    always @(posedge clk) if (mob_done) begin
        for (int i = 0; i < 6; i++) if (dut.act[i]) begin
            int w, h, bot;
            w = dut.mob_w(dut.kind[i]);
            h = dut.mob_h(dut.kind[i]);
            bot = (int'(dut.my[i]) + h - 1) >>> 4;
            if (bot >= surf((int'(dut.mx[i])) >>> 4) || bot >= surf((int'(dut.mx[i]) + w - 1) >>> 4)) begin
                errors++;
                $display("FAIL: mob %0d underground at x %0d y %0d", i, dut.mx[i], dut.my[i]);
            end
        end
    end

    task automatic frames(input int n);
        for (int f = 0; f < n; f++) begin
            @(posedge clk); mob_go <= 1;
            @(posedge clk); mob_go <= 0;
            do @(posedge clk); while (!mob_done);
            repeat (20) @(posedge clk);
        end
    endtask

    task automatic clear_mobs();
        for (int i = 0; i < 6; i++) dut.act[i] = 0;
        dut.aact[0] = 0; dut.aact[1] = 0;
    endtask

    task automatic put(input int i, input logic [1:0] k, input int col, input int y_top);
        dut.act[i] = 1; dut.kind[i] = k; dut.mx[i] = 13'(col*16 + 2); dut.my[i] = 9'(y_top);
        dut.mvy[i] = 0; dut.hp[i] = k == 2 ? 16 : 20; dut.flash[i] = 0; dut.cool[i] = 0;
        dut.fuse[i] = 0; dut.knock[i] = 0; dut.wdir[i] = 0; dut.face[i] = 0;
    endtask

    task automatic no_spawn();
        dut.spawn_timer = 0;
    endtask

    // ---------------- mob_render snapshot
    logic [13:0] r_wx;
    logic [9:0] r_sy;
    logic [239:0] r_bus;
    logic r_hit;
    logic [23:0] r_rgb;
    mob_render render (.wx(r_wx), .sy(r_sy), .level(1'b0), .mob_bus(r_bus), .hit(r_hit), .rgb(r_rgb));

    function automatic logic [31:0] mobword(input logic [1:0] k, input int x, input int y,
                                           input logic fr, input logic red, input logic white);
        return {1'b1, k, 13'(x), 9'(y), fr, red, white, 1'b0, 3'b000};
    endfunction

    task automatic snapshot();
        int fd;
        // row 1 faces right, row 2 faces left, row 3 shows hurt / fuse flashes
        r_bus = '0;
        r_bus[0*32 +: 32] = mobword(0, 40, 20, 1, 0, 0);
        r_bus[1*32 +: 32] = mobword(1, 80, 20, 1, 0, 0);
        r_bus[2*32 +: 32] = mobword(2, 120, 36, 1, 0, 0);
        r_bus[3*32 +: 32] = mobword(3, 180, 22, 1, 0, 0);
        r_bus[4*32 +: 32] = mobword(0, 40, 70, 0, 1, 0);
        r_bus[5*32 +: 32] = mobword(3, 180, 72, 0, 0, 1);
        r_bus[192 +: 24] = {1'b1, 13'd100, 9'd80, 1'b1};
        r_bus[216 +: 24] = {1'b1, 13'd130, 9'd84, 1'b0};
        fd = $fopen("build/mobs.ppm", "wb");
        $fwrite(fd, "P6\n240 120\n255\n");
        for (int y = 0; y < 120; y++)
            for (int x = 0; x < 240; x++) begin
                r_wx = 14'(x);
                r_sy = 10'(y);
                #1;
                if (r_hit) $fwrite(fd, "%c%c%c", r_rgb[23:16], r_rgb[15:8], r_rgb[7:0]);
                else if (y >= 48 && y < 50 || y >= 100) $fwrite(fd, "%c%c%c", 8'h5B, 8'hB3, 8'h3A);
                else $fwrite(fd, "%c%c%c", 8'h8C, 8'hC8, 8'hF0);
            end
        $fclose(fd);
        // second picture: left-facing versions of everything
        r_bus = '0;
        r_bus[0*32 +: 32] = mobword(0, 40, 20, 0, 0, 0);
        r_bus[1*32 +: 32] = mobword(1, 80, 20, 0, 0, 0);
        r_bus[2*32 +: 32] = mobword(2, 120, 36, 0, 0, 0);
        r_bus[3*32 +: 32] = mobword(3, 180, 22, 0, 0, 0);
        fd = $fopen("build/mobs_left.ppm", "wb");
        $fwrite(fd, "P6\n240 60\n255\n");
        for (int y = 0; y < 60; y++)
            for (int x = 0; x < 240; x++) begin
                r_wx = 14'(x);
                r_sy = 10'(y);
                #1;
                if (r_hit) $fwrite(fd, "%c%c%c", r_rgb[23:16], r_rgb[15:8], r_rgb[7:0]);
                else if (y >= 48) $fwrite(fd, "%c%c%c", 8'h5B, 8'hB3, 8'h3A);
                else $fwrite(fd, "%c%c%c", 8'h8C, 8'hC8, 8'hF0);
            end
        $fclose(fd);
    endtask

    int x0, y0, kills;
    initial begin
        build_world();
        player_x = 13'(200*16 + 2);
        player_y = 9'(20*16 - PLAYER_H);
        repeat (5) @(posedge clk);
        reset = 0;
        enable = 1;

        // ---- 1. spawning on the surface, out of view
        frames(400);
        begin
            int n;
            n = 0;
            for (int i = 0; i < 6; i++) if (dut.act[i]) begin
                n++;
                $display("  mob %0d kind %0d at col %0d y %0d", i, dut.kind[i], dut.mx[i] >> 4, dut.my[i]);
            end
            check(n >= 2, "mobs spawn over time");
        end
        check(max_cycles < 8000, "update fits the 8,000-clock budget");

        // ---- 2. a zombie walks toward the player and climbs the step
        clear_mobs();
        player_x = 13'(215*16 + 2);
        player_y = 9'(19*16 - PLAYER_H);
        put(0, 0, 200, 20*16 - 28);
        x0 = dut.mx[0];
        for (int f = 0; f < 300; f++) begin no_spawn(); frames(1); end
        $display("  zombie x %0d -> %0d, y %0d", x0, dut.mx[0], dut.my[0]);
        check(dut.mx[0] > 205*16, "zombie walked toward the player and climbed the 1-block step");
        check(dut.my[0] == 19*16 - 28, "zombie stands on the upper surface");
        check(hurts > 0, "zombie hurt the player on contact");

        // ---- 3. a spider climbs the wall
        clear_mobs();
        player_x = 13'(238*16 + 2);
        put(0, 2, 222, 19*16 - 12);
        for (int f = 0; f < 400; f++) begin no_spawn(); frames(1); end
        $display("  spider x %0d y %0d", dut.mx[0], dut.my[0]);
        check(dut.mx[0] > 231*16, "spider climbed over the wall");

        // ---- 4. attacks kill a skeleton and it drops loot
        clear_mobs();
        player_x = 13'(210*16 + 2);
        player_face_right = 1;
        kills = 0;
        drops = 0;
        for (int t = 0; t < 6 && drops == 0; t++) begin
            put(1, 1, 212, 19*16 - 28);
            dut.cool[1] = 7'd127;
            for (int f = 0; f < 12 && dut.act[1]; f++) begin
                no_spawn();
                dut.mx[1] = 13'(212*16 + 2);
                #1;
                if (f == 0) check(mob_in_reach, "skeleton in reach in front");
                @(posedge clk); attack_en <= 1; attack_damage <= 6;
                @(posedge clk); attack_en <= 0;
                frames(1);
            end
            if (!dut.act[1]) kills++;
        end
        check(kills > 0, "4 sword hits kill a skeleton");
        check(drops > 0 && (last_drop == 61 || last_drop == 62), "skeleton dropped bones or arrows");
        player_face_right = 0;
        put(2, 0, 212, 19*16 - 28);
        #1;
        check(!mob_in_reach, "no reach when facing away");
        player_face_right = 1;

        // ---- 5. a skeleton shoots the player
        clear_mobs();
        hurts = 0;
        put(1, 1, 216, 19*16 - 28);
        for (int f = 0; f < 200 && hurts == 0; f++) begin
            no_spawn();
            dut.mx[1] = 13'(216*16 + 2);
            frames(1);
        end
        check(hurts > 0, "skeleton arrow hits the player");

        // ---- 6. creeper explodes, clears blocks, hurts the player
        clear_mobs();
        hurts = 0;
        hurt_total = 0;
        ram[{1'b0, 9'd212, 5'd17}] = T_OAK_PLANK;
        ram[{1'b0, 9'd213, 5'd18}] = T_STONE;
        ram[{1'b0, 9'd213, 5'd19}] = T_BEDROCK;
        put(3, 3, 212, 19*16 - 26);
        for (int f = 0; f < 120 && dut.act[3]; f++) begin no_spawn(); frames(1); end
        frames(1);
        check(!dut.act[3], "creeper exploded after its fuse");
        $display("  explosion damage %0d half-hearts", hurt_total);
        check(hurt_total >= 7, "explosion hurts the player");
        check(ram[{1'b0, 9'd212, 5'd17}] == T_AIR && ram[{1'b0, 9'd213, 5'd18}] == T_AIR,
              "explosion cleared nearby blocks");
        check(ram[{1'b0, 9'd213, 5'd19}] == T_BEDROCK, "bedrock survives the explosion");

        // ---- 7. caves: everything freezes, nothing touches level 1
        player_level = 1;
        frames(200);
        player_level = 0;

        check(max_cycles < 8000, "worst-case update within budget");
        $display("  worst-case update %0d clocks", max_cycles);
        snapshot();
        if (errors == 0) $display("PASS tb_mobs");
        else $display("FAILED tb_mobs: %0d", errors);
        $finish;
    end
endmodule
