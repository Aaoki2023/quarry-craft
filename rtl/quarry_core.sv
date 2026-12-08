module quarry_core #(
    parameter int STABLE_CYCLES = 126000
) (
    input logic pixel_clk, video_reset,
    input logic [3:0] key_n,
    input logic build_switch, reset_switch,
    output logic [23:0] rgb,
    output logic vga_active, vga_hs, vga_vs,
    output logic fault,
    output logic [2:0] session
);
    import game_pkg::*;
    logic game_reset, reset_valid;
    logic [9:0] x, y;
    logic active, hs, vs, vblank, frame_tick;
    logic consume, flush, game_read, game_write, render_read;
    logic [10:0] game_addr, seed_addr, render_addr;
    tile_t seed_tile, game_tile, write_tile, render_tile;
    controls_t controls;
    scene_t scene;

    stable_input #(.STABLE_CYCLES(STABLE_CYCLES)) reset_filter (
        .clk(pixel_clk), .reset(video_reset), .raw_value(reset_switch),
        .value(game_reset), .valid(reset_valid), .rising()
    );

    vga_timing timing (.clk(pixel_clk), .reset(video_reset),
        .x, .y, .active, .hs, .vs, .vblank, .frame_tick);
    input_adapter #(.STABLE_CYCLES(STABLE_CYCLES)) inputs (
        .clk(pixel_clk), .reset(video_reset || game_reset || !reset_valid),
        .flush, .consume, .key_n, .build_switch, .controls
    );
    level_seed seed (.addr(seed_addr), .tile(seed_tile));
    tile_ram world (.clk(pixel_clk), .render_read, .render_addr, .render_tile,
        .game_read, .game_write, .game_addr, .write_tile, .game_tile);
    game_ctrl game (.clk(pixel_clk), .video_reset,
        .game_reset(game_reset || !reset_valid), .frame_tick, .vblank,
        .controls, .seed_tile, .game_tile, .consume, .flush, .fault,
        .game_read, .game_write, .game_addr, .seed_addr, .write_tile, .scene);
    tile_renderer renderer (.clk(pixel_clk), .reset(video_reset), .x, .y, .active,
        .hs, .vs, .scene, .render_tile, .render_read, .render_addr, .rgb,
        .out_active(vga_active), .out_hs(vga_hs), .out_vs(vga_vs));

    assign session = scene.mode;
endmodule
