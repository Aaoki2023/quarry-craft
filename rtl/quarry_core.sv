module quarry_core #(
    parameter int STABLE_CYCLES = 126000,
    parameter bit ENABLE_MOBS = 1
) (
    input logic pixel_clk, video_reset,
    input logic [3:0] key_n,
    input logic reset_switch,
    input logic ps2_clk, ps2_dat,
    input logic [16:0] usb_keys,       // already in the pixel clock domain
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
    logic update_done, mob_go, mob_busy, mob_done, mob_read, mob_write;
    addr_t mob_addr;
    tile_t mob_wtile;
    logic [8:0] mob_col;
    logic [4:0] mob_height;
    logic [239:0] mob_bus;
    logic mob_hurt_en, mob_reach, mob_drop_en;
    logic [4:0] mob_hurt_amount;
    item_t mob_drop_item;
    logic [6:0] mob_drop_count;

    stable_input #(.STABLE_CYCLES(STABLE_CYCLES)) reset_filter (
        .clk(pixel_clk), .reset(video_reset), .raw_value(reset_switch),
        .value(game_reset), .valid(reset_valid), .rising()
    );
    assign sys_reset = game_reset || !reset_valid;

    vga_timing timing (.clk(pixel_clk), .reset(video_reset),
        .x, .y, .active, .hs, .vs, .vblank, .frame_tick);

    logic [16:0] ps2_keys;
    ps2_keyboard keyboard (.clk(pixel_clk), .reset(video_reset),
        .ps2_clk, .ps2_dat, .keys(ps2_keys), .last_byte(kb_last_byte),
        .byte_strobe(kb_strobe), .frame_error(kb_error));

    assign kb_keys = ps2_keys | usb_keys;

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
        .mob_col, .mob_height,
        .spawn_row, .ent_x, .ent_row);

    logic game_read, game_write, render_read;
    addr_t game_addr, render_addr;
    tile_t write_tile, game_tile, render_tile;
    tile_ram world (.clk(pixel_clk), .render_read, .render_addr, .render_tile,
        .game_read(gen_busy ? 1'b0 : (mob_busy ? mob_read : game_read)),
        .game_write(gen_busy ? gen_wr : (mob_busy ? mob_write : game_write)),
        .game_addr(gen_busy ? gen_addr : (mob_busy ? mob_addr : game_addr)),
        .write_tile(gen_busy ? gen_tile : (mob_busy ? mob_wtile : write_tile)),
        .game_tile);

    // ---------------- mob interface (MOB_INTERFACE.md), tied off until the
    // mob controller is integrated
    // (public_flat_rw keeps Verilator from folding the tie-offs, so a
    // testbench can force them; synthesis ignores the comment)
    logic hurt_en /*verilator public_flat_rw*/;
    logic mob_in_reach /*verilator public_flat_rw*/;
    logic attack_en /*verilator public_flat_rw*/;
    logic drop_en;
    logic [4:0] hurt_amount /*verilator public_flat_rw*/;
    logic [3:0] attack_damage /*verilator public_flat_rw*/;
    item_t drop_item_w;
    logic [6:0] drop_count;
    // ---------------- mobs: run after each PLAY update, in vertical blank
    always_ff @(posedge pixel_clk) mob_go <= ENABLE_MOBS && update_done;
    mob_ctrl mobs (.clk(pixel_clk), .reset(video_reset || sys_reset),
        .enable(scene.mode == M_PLAY), .frame_tick, .mob_go,
        .player_x(scene.x), .player_y(scene.y), .player_level(scene.level),
        .player_face_right(scene.face_right), .attack_en, .attack_damage,
        .game_tile, .height_row(mob_height), .mob_done, .mob_busy,
        .mob_read, .mob_write, .mob_addr, .mob_wtile, .height_col(mob_col),
        .mob_in_reach(mob_reach), .hurt_en(mob_hurt_en), .hurt_amount(mob_hurt_amount),
        .drop_en(mob_drop_en), .drop_item(mob_drop_item), .drop_count(mob_drop_count),
        .mob_bus);
    assign hurt_en = ENABLE_MOBS && mob_hurt_en;
    assign hurt_amount = mob_hurt_amount;
    assign mob_in_reach = ENABLE_MOBS && mob_reach;
    assign drop_en = ENABLE_MOBS && mob_drop_en;
    assign drop_item_w = mob_drop_item;
    assign drop_count = mob_drop_count;

    // ---------------- inventory
    item_t sel_item, inv_add_item, held_item, slot_item;
    logic inv_add, inv_use_one, inv_open, inv_close, inv_click, inv_move;
    logic inv_open_table, inv_open_furnace, inv_wear, furnace_burning;
    logic [1:0] inv_wear_amount;
    logic [6:0] inv_add_count;
    logic [7:0] held_count, slot_count, furnace_cook;
    logic [1:0] inv_dir;
    logic [5:0] cursor_slot, slot_rd;
    inventory inv (.clk(pixel_clk), .reset(video_reset || sys_reset), .frame_tick,
        .selected(scene.selected), .sel_item,
        .add_en(inv_add), .add_item(inv_add_item), .add_count(inv_add_count),
        .add2_en(drop_en), .add2_item(drop_item_w), .add2_count(drop_count),
        .use_one(inv_use_one), .wear_en(inv_wear), .wear_amount(inv_wear_amount),
        .ui_open(inv_open), .ui_table(inv_open_table), .ui_furnace(inv_open_furnace),
        .ui_close(inv_close), .ui_click(inv_click), .ui_dir(inv_dir), .ui_move(inv_move),
        .cursor_slot, .held_item, .held_count, .furnace_cook, .furnace_burning,
        .rd_slot(slot_rd), .rd_item(slot_item), .rd_count(slot_count));

    game_ctrl game (.clk(pixel_clk), .video_reset, .game_reset(sys_reset),
        .frame_tick, .vblank, .controls, .consume, .fault,
        .game_read, .game_write, .game_addr, .write_tile, .game_tile,
        .gen_start, .gen_busy, .gen_done, .spawn_row, .ent_x, .ent_row,
        .sel_item, .inv_add, .inv_use_one, .inv_open, .inv_close, .inv_click,
        .inv_move, .inv_open_table, .inv_open_furnace, .inv_wear, .inv_wear_amount,
        .inv_add_item, .inv_add_count, .inv_dir,
        .hurt_en, .hurt_amount, .mob_in_reach, .update_done, .attack_en, .attack_damage, .scene);

    tile_renderer renderer (.clk(pixel_clk), .reset(video_reset), .x, .y, .active,
        .hs, .vs, .scene, .render_read, .render_addr, .render_tile,
        .height_col, .height_row,
        .slot_rd, .slot_item, .slot_count, .cursor_slot, .held_item, .held_count,
        .furnace_cook, .furnace_burning, .mob_bus,
        .rgb, .out_active(vga_active), .out_hs(vga_hs), .out_vs(vga_vs));

    assign session = scene.mode;
endmodule
