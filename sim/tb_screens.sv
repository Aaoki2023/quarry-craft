`timescale 1ns/1ps
// Full-system bench: drives the real PS/2 serial protocol into quarry_core,
// plays through title, help, gameplay and inventory, checks invariants and
// writes PPM screenshots to build/.
module tb_screens;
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

    always #20 clk = !clk;

    quarry_core #(.STABLE_CYCLES(4)) dut (
        .pixel_clk(clk), .video_reset, .key_n, .reset_switch, .ps2_clk, .ps2_dat,
        .rgb, .vga_active, .vga_hs, .vga_vs, .fault, .session,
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
    initial begin
        repeat (20) @(posedge clk);
        video_reset = 0;
        // boot -> generation -> title
        wait (session == M_TITLE);
        check(1, "reached title");
        // world checks
        check(tile_at(0, 0, 5) == T_BEDROCK && tile_at(0, 399, 5) == T_BEDROCK, "side walls are bedrock");
        check(tile_at(0, 100, 26) == T_BEDROCK && tile_at(1, 100, 0) == T_BEDROCK, "floor and cave roof are bedrock");
        begin
            int passages, trees, iron, gold, sand, gravel, cave_air;
            passages = 0; trees = 0; iron = 0; gold = 0; sand = 0; gravel = 0; cave_air = 0;
            for (int x = 0; x < 400; x++)
                for (int y = 0; y < 27; y++) begin
                    t = tile_at(0, x, y);
                    if (t == T_PASSAGE) passages++;
                    if (is_tree(t)) trees++;
                    if (t == T_IRON || tile_at(1, x, y) == T_IRON) iron++;
                    if (t == T_GOLD || tile_at(1, x, y) == T_GOLD) gold++;
                    if (t == T_SAND) sand++;
                    if (t == T_GRAVEL || tile_at(1, x, y) == T_GRAVEL) gravel++;
                    if (tile_at(1, x, y) == T_AIR) cave_air++;
                end
            $display("world: passages=%0d tree tiles=%0d iron=%0d gold=%0d sand=%0d gravel=%0d cave air=%0d",
                     passages, trees, iron, gold, sand, gravel, cave_air);
            check(passages == 24, "8 cave entrances x 3 gray tiles");
            check(trees > 20 && iron > 20 && gold > 5 && sand > 20 && gravel > 20 && cave_air > 500,
                  "world has trees, ores, sand, gravel and caves");
        end
        shot("01_title");
        tap(8'h33);   // H
        wait_frames(2);
        check(session == M_HELP, "H opens help from title");
        shot("02_help");
        tap(8'h33);
        wait_frames(2);
        check(session == M_TITLE, "H returns to title");
        tap(8'h29);   // SPACE
        wait_frames(3);
        check(session == M_PLAY, "SPACE starts the game");
        check(dut.scene.cam_x == 13'(200*16 + 2 + 6 - 320), "camera centred on spawn");
        shot("03_play_spawn");

        // walk right for a while: the camera should follow
        prev_val = dut.scene.cam_x;
        press(8'h23);    // D
        wait_frames(40);
        release_key(8'h23);
        wait_frames(2);
        check(dut.scene.cam_x > prev_val + 40, "camera scrolls with the player");
        check(dut.scene.face_right, "facing right after D");
        shot("04_walked_right");

        // hold space to dig the block in front (sneak to aim down-front)
        press(8'h1B);    // S (sneak)
        press(8'h29);    // SPACE
        wait_frames(40);
        release_key(8'h29);
        release_key(8'h1B);
        wait_frames(2);
        check(dut.inv.items[0] != 0, "mined block went into hotbar slot 1");
        $display("slot0 item %0d count %0d", dut.inv.items[0], dut.inv.counts[0]);

        // still facing right: sneak + tap puts a block back into the hole
        wait_frames(2);
        prev_val = dut.inv.counts[0];
        press(8'h1B);
        tap(8'h29);
        release_key(8'h1B);
        wait_frames(2);
        $display("after place: count %0d (was %0d)", dut.inv.counts[0], prev_val);
        check(dut.inv.counts[0] == prev_val - 1 || (prev_val == 1 && dut.inv.items[0] == 0), "placing spends one block");
        shot("05_after_mine_place");

        // give items to exercise crafting and the inventory screen
        dut.inv.items[1] = T_OAK_LOG;   dut.inv.counts[1] = 5;
        dut.inv.items[2] = T_STONE;     dut.inv.counts[2] = 20;
        dut.inv.items[3] = I_IRON_PICK; dut.inv.counts[3] = 1;
        dut.inv.items[12] = T_BIRCH_PLANK; dut.inv.counts[12] = 32;
        dut.inv.items[13] = I_STICK;    dut.inv.counts[13] = 8;
        dut.inv.items[20] = T_GOLD;     dut.inv.counts[20] = 3;
        dut.inv.items[30] = I_STONE_SWORD; dut.inv.counts[30] = 1;
        dut.inv.items[31] = T_SAND;     dut.inv.counts[31] = 64;
        dut.inv.items[32] = T_GRAVEL;   dut.inv.counts[32] = 9;
        dut.inv.items[33] = T_SPRUCE_LOG; dut.inv.counts[33] = 12;
        wait_frames(2);
        tap(8'h26);      // 3: stone selected
        wait_frames(2);
        check(dut.scene.selected == 2, "digit 3 selects hotbar slot 3");
        shot("06_hotbar");

        // open inventory, move cursor onto the oak logs (hotbar slot 2), pick them up
        tap(8'h24);      // E
        wait_frames(2);
        check(session == M_INV, "E opens inventory");
        check(dut.inv.cursor_slot == 2, "cursor starts on the selected slot");
        tap(8'h1C);      // A -> slot 1 (oak logs)
        tap(8'h29);      // pick up
        check(dut.inv.held_item == T_OAK_LOG && dut.inv.held_count == 5, "picked up 5 oak logs");
        // move to crafting grid centre: up to row 2 col 1, then right to col 10, up to row 1
        tap(8'h1D);      // W -> row 2
        tap(8'h1D);      // W -> row 1
        for (int i = 0; i < 9; i++) tap(8'h23);   // D x9 -> col 10
        check(dut.inv.cursor_slot == 40, "cursor on crafting centre");
        tap(8'h29);      // drop logs into grid
        check(dut.inv.items[40] == T_OAK_LOG, "logs in crafting grid");
        check(dut.inv.craft_item == T_OAK_PLANK && dut.inv.craft_count == 4, "1 log crafts 4 oak planks");
        tap(8'h23);      // D -> col 11
        tap(8'h23);      // D -> output
        check(dut.inv.cursor_slot == 45, "cursor on output slot");
        tap(8'h29);      // take planks
        check(dut.inv.held_item == T_OAK_PLANK && dut.inv.held_count == 4, "took 4 planks");
        check(dut.inv.counts[40] == 4, "one log consumed");
        shot("07_inventory");
        // pickaxe recipe test directly on the grid
        for (int i = 36; i < 45; i++) begin dut.inv.items[i] = 0; dut.inv.counts[i] = 0; end
        dut.inv.items[36] = T_STONE; dut.inv.items[37] = T_STONE; dut.inv.items[38] = T_STONE;
        dut.inv.items[40] = I_STICK; dut.inv.items[43] = I_STICK;
        for (int i = 36; i < 45; i++) if (dut.inv.items[i] != 0) dut.inv.counts[i] = 1;
        repeat (2) @(posedge clk);
        check(dut.inv.craft_item == I_STONE_PICK, "stone pickaxe recipe");
        dut.inv.items[38] = 0; dut.inv.items[37] = T_OAK_PLANK;
        repeat (2) @(posedge clk);
        check(dut.inv.craft_item == I_NONE, "mixed materials rejected");
        for (int i = 36; i < 45; i++) begin dut.inv.items[i] = 0; dut.inv.counts[i] = 0; end
        dut.inv.items[37] = T_IRON; dut.inv.items[36] = T_IRON; dut.inv.items[39] = T_IRON;
        dut.inv.items[40] = I_STICK; dut.inv.items[43] = I_STICK;
        for (int i = 36; i < 45; i++) if (dut.inv.items[i] != 0) dut.inv.counts[i] = 1;
        repeat (2) @(posedge clk);
        check(dut.inv.craft_item == I_IRON_AXE, "iron axe recipe");
        for (int i = 36; i < 45; i++) begin dut.inv.items[i] = 0; dut.inv.counts[i] = 0; end
        dut.inv.items[38] = T_BIRCH_PLANK; dut.inv.items[41] = T_OAK_PLANK;
        dut.inv.counts[38] = 1; dut.inv.counts[41] = 1;
        repeat (2) @(posedge clk);
        check(dut.inv.craft_item == I_STICK && dut.inv.craft_count == 4, "sticks recipe");
        dut.inv.items[38] = 0; dut.inv.items[41] = 0;
        dut.inv.counts[38] = 0; dut.inv.counts[41] = 0;
        tap(8'h24);      // close: held planks get stashed
        wait_frames(2);
        check(session == M_PLAY && dut.inv.held_item == 0, "E closes and stashes the held stack");

        // ---- go down into a cave: teleport the player next to the nearest entrance
        begin
            int e, row;
            e = dut.gen.ent_x[4];
            row = dut.gen.ent_row[4];
            force dut.game.px = 15'(e*16 + 2);
            force dut.game.py = 15'(row*16 - PLAYER_H);
            wait_frames(1);
            release dut.game.px;
            release dut.game.py;
            wait_frames(3);
            shot("08_cave_entrance");
            tap(8'h1B);  // S on the gray block
            wait_frames(3);
            check(dut.scene.level == 1, "S on the gray block enters the caves");
            shot("09_caves");
            tap(8'h1D);  // W under the gray block
            wait_frames(3);
            check(dut.scene.level == 0, "W under the gray block climbs out");
        end

        // ---- chop a tree: find the nearest trunk and stand next to it
        begin
            int found, tcol, base;
            found = 0;
            for (int x = 210; x < 390 && !found; x++)
                for (int y = 3; y < 26; y++)
                    if (!found && is_tree(tile_at(0, x, y)) && tile_at(0, x, y+1) == T_GRASS) begin
                        found = 1;
                        tcol = x;
                        base = y;
                    end
            check(found == 1, "found a tree");
            // stand on the ground to the left of the trunk, level with its base
            begin
                int g;
                g = 0;
                for (int y = 26; y >= 0; y--) if (is_solid(tile_at(0, tcol-1, y))) g = y;
                for (int x = 210; x < 390; x++) begin end
                if (g != base + 1) begin
                    // uneven ground: fill or clear so the step is flat
                    dut.world.cells[{1'b0, 9'(tcol-1), 5'(base+1)}] = T_DIRT;
                    for (int y = base - 2; y <= base; y++) dut.world.cells[{1'b0, 9'(tcol-1), 5'(y)}] = T_AIR;
                end
            end
            force dut.game.px = 15'((tcol-1)*16 + 2);
            force dut.game.py = 15'((base+1)*16 - PLAYER_H);
            wait_frames(1);
            release dut.game.px;
            release dut.game.py;
            press(8'h23);  // D: face right toward trunk (blocked? trunk is not solid)
            wait_frames(1);
            release_key(8'h23);
            force dut.game.px = 15'((tcol-1)*16 + 2);
            wait_frames(1);
            release dut.game.px;
            wait_frames(2);
            shot("10_tree");
            $display("tree col %0d base %0d; player x %0d y %0d lvl %0d face %0d target %0d,%0d res0 %0d",
                     tcol, base, dut.scene.x, dut.scene.y, dut.scene.level, dut.scene.face_right,
                     dut.scene.target_x, dut.scene.target_y, dut.game.res[0]);
            tap(8'h31);  // N: no-op key
            tap(8'h16);  // 1: select slot 1 (empty hand or dirt)
            dut.inv.items[0] = 0; dut.inv.counts[0] = 0;
            press(8'h29);
            wait_frames(30);
            release_key(8'h29);
            wait_frames(2);
            check(!is_tree(tile_at(0, tcol, base)) && !is_tree(tile_at(0, tcol, base-1)),
                  "the whole trunk is felled");
            // the spruce logs stack onto the existing spruce stack in slot 33 (12 before)
            check(dut.inv.counts[33] >= 15, "felling gives one log per trunk tile");
            shot("11_felled");
        end

        check(!fault, "no watchdog fault");
        check(!kb_error, "no PS/2 frame errors");
        if (errors == 0) $display("PASS tb_screens");
        else $display("FAILED tb_screens with %0d errors", errors);
        $finish;
    end

    initial begin
        repeat (8) #4_000_000_000;
        $display("FAIL: timeout");
        $finish;
    end
endmodule
