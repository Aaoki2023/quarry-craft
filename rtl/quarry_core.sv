module quarry_core #(
    parameter int STABLE_CYCLES = 126000
) (
    input logic pixel_clk, video_reset,
    input logic [3:0] key_n,
    input logic reset_switch,
    input logic ps2_clk, ps2_dat,
    output logic [23:0] rgb,
    output logic vga_active, vga_hs, vga_vs,
    output logic fault,
    output logic [2:0] session,
    output logic [7:0] kb_last_byte,
    output logic kb_strobe, kb_error,
    output logic [16:0] kb_keys
);
    import game_pkg::*;
    logic game_reset, reset_valid, sys_reset;
    logic [9:0] x, y;
    logic active, hs, vs, vblank, frame_tick;
    logic consume;
    controls_t controls;
    scene_t scene;

    stable_input #(.STABLE_CYCLES(STABLE_CYCLES)) reset_filter (
        .clk(pixel_clk), .reset(video_reset), .raw_value(reset_switch),
        .value(game_reset), .valid(reset_valid), .rising()
    );
    assign sys_reset = game_reset || !reset_valid;

    vga_timing timing (.clk(pixel_clk), .reset(video_reset),
        .x, .y, .active, .hs, .vs, .vblank, .frame_tick);

    ps2_keyboard keyboard (.clk(pixel_clk), .reset(video_reset),
        .ps2_clk, .ps2_dat, .keys(kb_keys), .last_byte(kb_last_byte),
        .byte_strobe(kb_strobe), .frame_error(kb_error));

    input_adapter #(.STABLE_CYCLES(STABLE_CYCLES)) inputs (
        .clk(pixel_clk), .reset(video_reset || sys_reset), .consume,
        .key_n, .kb_keys, .controls
    );

    // ---------------- world generator and tile RAM
    logic gen_start, gen_busy, gen_done, gen_wr;
    addr_t gen_addr;
    tile_t gen_tile;
    logic [8:0] height_col;
    logic [4:0] height_row, spawn_row;
    logic [NUM_CAVES-1:0][8:0] ent_x;
    logic [NUM_CAVES-1:0][4:0] ent_row;
    world_gen gen (.clk(pixel_clk), .reset(video_reset || sys_reset), .start(gen_start),
        .busy(gen_busy), .done(gen_done), .wr_en(gen_wr), .wr_addr(gen_addr),
        .wr_tile(gen_tile), .render_col(height_col), .render_height(height_row),
        .spawn_row, .ent_x, .ent_row);

    logic game_read, game_write, render_read;
    addr_t game_addr, render_addr;
    tile_t write_tile, game_tile, render_tile;
    tile_ram world (.clk(pixel_clk), .render_read, .render_addr, .render_tile,
        .game_read(gen_busy ? 1'b0 : game_read),
        .game_write(gen_busy ? gen_wr : game_write),
        .game_addr(gen_busy ? gen_addr : game_addr),
        .write_tile(gen_busy ? gen_tile : write_tile),
        .game_tile);

    // ---------------- inventory
    item_t sel_item, inv_add_item, held_item, slot_item;
    logic inv_add, inv_use_one, inv_open, inv_close, inv_click, inv_move;
    logic [6:0] inv_add_count, held_count, slot_count;
    logic [1:0] inv_dir;
    logic [5:0] cursor_slot, slot_rd;
    inventory inv (.clk(pixel_clk), .reset(video_reset || sys_reset),
        .selected(scene.selected), .sel_item,
        .add_en(inv_add), .add_item(inv_add_item), .add_count(inv_add_count),
        .use_one(inv_use_one), .ui_open(inv_open), .ui_close(inv_close),
        .ui_click(inv_click), .ui_dir(inv_dir), .ui_move(inv_move),
        .cursor_slot, .held_item, .held_count,
        .rd_slot(slot_rd), .rd_item(slot_item), .rd_count(slot_count));

    game_ctrl game (.clk(pixel_clk), .video_reset, .game_reset(sys_reset),
        .frame_tick, .vblank, .controls, .consume, .fault,
        .game_read, .game_write, .game_addr, .write_tile, .game_tile,
        .gen_start, .gen_busy, .gen_done, .spawn_row, .ent_x, .ent_row,
        .sel_item, .inv_add, .inv_use_one, .inv_open, .inv_close, .inv_click,
        .inv_move, .inv_add_item, .inv_add_count, .inv_dir, .scene);

    tile_renderer renderer (.clk(pixel_clk), .reset(video_reset), .x, .y, .active,
        .hs, .vs, .scene, .render_read, .render_addr, .render_tile,
        .height_col, .height_row,
        .slot_rd, .slot_item, .slot_count, .cursor_slot, .held_item, .held_count,
        .rgb, .out_active(vga_active), .out_hs(vga_hs), .out_vs(vga_vs));

    assign session = scene.mode;
endmodule
