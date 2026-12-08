module tb_game;
    import game_pkg::*;
    logic clk = 0;
    always #5 clk = ~clk;
    logic video_reset = 1, game_reset = 0, tick = 0, vblank = 0;
    controls_t controls = '0;
    scene_t scene;
    tile_t seed_tile, game_tile, write_tile;
    logic consume, flush, fault, game_read, game_write;
    logic [10:0] game_addr, seed_addr;
    int cycles, edits;
    logic expect_fault = 0;

    game_ctrl dut (.clk, .video_reset, .game_reset, .frame_tick(tick), .vblank,
        .controls, .seed_tile, .game_tile, .consume, .flush, .fault,
        .game_read, .game_write, .game_addr, .seed_addr, .write_tile, .scene);
    level_seed seed (.addr(seed_addr), .tile(seed_tile));
    tile_ram world (.clk, .render_read(1'b0), .render_addr(11'd0), .render_tile(),
        .game_read, .game_write, .game_addr, .write_tile, .game_tile);

    always @(posedge clk) begin
        if (!video_reset && !game_reset) begin
            if (game_read || game_write)
                assert (vblank && game_addr < MAP_SIZE) else $fatal(1, "Bad RAM request");
            if (game_write && scene.mode == PLAY)
                edits++;
            assert (!fault || expect_fault) else $fatal(1, "Game watchdog fault");
        end
    end

    task automatic frame(input logic left, right, jump, action, build);
        scene_t stable_scene;
        @(negedge clk);
        controls = {left, right, jump, action, build};
        vblank = 1;
        tick = 1;
        edits = 0;
        @(negedge clk);
        tick = 0;
        cycles = 1;
        while (dut.step != dut.IDLE || dut.mode == LOAD) begin
            @(negedge clk);
            cycles++;
            assert (cycles <= 1202) else $fatal(1, "Frame did not finish");
        end
        assert (edits <= 1) else $fatal(1, "Multiple edits");
        if (scene.mode != READY && cycles < 1200)
            assert (cycles <= 256) else $fatal(1, "PLAY update exceeded budget");
        vblank = 0;
        stable_scene = scene;
        repeat (3) @(negedge clk);
        assert (stable_scene === scene) else $fatal(1, "Scene changed while visible");
    endtask

    task automatic move_center(input int column, input logic build);
        int attempts;
        attempts = 0;
        while ((int'(scene.x) + 6) / 16 < column) begin
            frame(0,1,0,0,build);
            attempts++;
            assert (attempts < 160 && scene.mode == PLAY)
                else $fatal(1, "Could not reach column %0d from x=%0d y=%0d",
                    column, scene.x, scene.y);
        end
    endtask

    initial begin
        repeat (3) @(negedge clk);
        video_reset = 0;
        frame(0,0,0,0,0);
        assert (scene.mode == READY) else $fatal(1, "Missing READY");
        frame(0,0,0,1,0);
        assert (scene.mode == PLAY && scene.x == SPAWN_X && scene.stock == 0)
            else $fatal(1, "Bad spawn");
        frame(1,1,0,0,0);
        assert (scene.x == SPAWN_X) else $fatal(1, "Both directions must cancel");
        frame(0,0,1,0,0);
        assert (scene.y == SPAWN_Y-8) else $fatal(1, "Jump failed");
        frame(0,0,1,0,0);
        assert (scene.vy == -7) else $fatal(1, "Midair jump was accepted");
        repeat (20) frame(0,0,0,0,0);
        assert (scene.y == SPAWN_Y) else $fatal(1, "Landing failed");

        for (int tx = 7; tx <= 14; tx++) begin
            move_center(tx-1, 0);
            frame(0,0,0,1,0);
            assert (scene.stock == tx-6 && world.cells[address(tx,23)] == AIR)
                else $fatal(1, "Mining column %0d failed", tx);
            frame(0,0,0,1,0);
            assert (scene.stock == tx-6 && edits == 0)
                else $fatal(1, "An empty tile yielded stock");
        end
        move_center(16, 1);
        for (int tx = 17; tx <= 22; tx++) begin
            assert (scene.target_valid && scene.target_legal &&
                scene.target_x == tx && scene.target_y == 24)
                else $fatal(1, "Bad reticle for bridge column %0d", tx);
            frame(0,0,0,1,1);
            assert (scene.stock == 24-tx && world.cells[address(tx,24)] == DIRT &&
                !scene.target_legal) else $fatal(1, "Bridge edit failed at %0d", tx);
            frame(0,0,0,1,1);
            assert (edits == 0) else $fatal(1, "Occupied build target accepted");
            move_center(tx, 1);
        end
        for (int i = 0; i < 100 && scene.mode == PLAY; i++)
            frame(0,1,0,0,1);
        assert (scene.mode == CLEAR) else $fatal(1, "Exit failed");

        frame(0,0,0,1,0);
        assert (scene.mode == PLAY && scene.stock == 0 &&
            world.cells[address(7,23)] == DIRT && world.cells[address(17,24)] == AIR)
            else $fatal(1, "Retry did not restore the level");
        for (int tx = 7; tx <= 14; tx++) begin
            move_center(tx-1, 0);
            frame(0,0,0,1,0);
        end
        for (int i = 0; i < 100 && scene.mode == PLAY; i++)
            frame(0,1,0,0,0);
        assert (scene.mode == FALL) else $fatal(1, "Pit did not end run");
        frame(0,0,0,1,0);
        assert (scene.mode == PLAY && scene.stock == 0) else $fatal(1, "Fall retry failed");
        game_reset = 1;
        repeat (2) @(negedge clk);
        game_reset = 0;
        frame(0,0,0,0,0);
        assert (scene.mode == READY) else $fatal(1, "Reset did not return to READY");
        frame(0,0,0,1,0);
        expect_fault = 1;
        vblank = 1;
        tick = 1;
        @(negedge clk);
        tick = 0;
        vblank = 0;
        repeat (2) @(negedge clk);
        assert (fault && !game_write && scene.x == SPAWN_X)
            else $fatal(1, "End of blank did not abort the transaction");
        game_reset = 1;
        repeat (2) @(negedge clk);
        game_reset = 0;
        expect_fault = 0;
        frame(0,0,0,0,0);
        assert (scene.mode == READY && !fault) else $fatal(1, "Watchdog recovery failed");
        $display("PASS game: jump, mine, six-tile bridge, win, fall, retry, reset, watchdog recovery");
        $finish;
    end
endmodule
