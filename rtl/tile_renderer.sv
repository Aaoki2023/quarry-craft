module tile_renderer (
    input logic clk, reset,
    input logic [9:0] x, y,
    input logic active, hs, vs,
    input game_pkg::scene_t scene,
    input game_pkg::tile_t render_tile,
    output logic render_read,
    output logic [10:0] render_addr,
    output logic [23:0] rgb,
    output logic out_active, out_hs, out_vs
);
    import game_pkg::*;
    logic [9:0] pixel_x, pixel_y;
    logic pixel_active, pixel_hs, pixel_vs;
    logic [23:0] color;
    logic [127:0] status_text;
    logic [7:0] character;
    logic [4:0] glyph;
    logic [3:0] character_index;
    logic [2:0] letter_x, letter_y;
    logic interior, terminal_text, hud_text;
    int signed screen_x, screen_y;

    assign render_read = active && !reset && (scene.mode == PLAY ||
        scene.mode == CLEAR || scene.mode == FALL);
    assign render_addr = render_read ? address(int'(x >> 4), int'(y >> 4)) : 11'd0;
    assign screen_x = int'(pixel_x);
    assign screen_y = int'(pixel_y);
    assign interior = scene.mode == PLAY || scene.mode == FALL || scene.mode == CLEAR;
    assign terminal_text = scene.mode != PLAY && screen_x >= 192 && screen_x < 448 &&
        screen_y >= 224 && screen_y < 240;
    assign hud_text = scene.mode == PLAY && screen_x >= 24 && screen_x < 216 &&
        screen_y >= 16 && screen_y < 32;

    always @* begin
        case (scene.mode)
            PLAY: status_text = scene.build ? "BUILD:          " : "MINE:           ";
            FALL: status_text = "RETRY:PRESS ACT ";
            CLEAR: status_text = "CLEAR:PRESS ACT ";
            READY: status_text = "READY:PRESS ACT ";
            default: status_text = "LOAD            ";
        endcase
        character_index = hud_text ? (screen_x-24) >> 4 : (screen_x-192) >> 4;
        letter_x = hud_text ? (screen_x-24) >> 1 : (screen_x-192) >> 1;
        letter_y = hud_text ? (screen_y-16) >> 1 : (screen_y-224) >> 1;
        character = status_text[127-character_index*8 -: 8];
        if (hud_text && character_index == 7)
            character = scene.stock >= 10 ? "1" : " ";
        if (hud_text && character_index == 8)
            character = "0" + (scene.stock >= 10 ? scene.stock - 10 : scene.stock);
    end

    hud_glyph_rom font (.character, .row(letter_y), .pixels(glyph));

    always @* begin
        color = 24'h142239;
        if (interior) begin
            case (render_tile)
                DIRT: color = pixel_x[3:0] == 0 || pixel_y[3:0] == 0 ?
                    24'h704326 : 24'hA76638;
                STONE: color = pixel_x[3:0] == 0 || pixel_y[3:0] == 0 ?
                    24'h393B49 : 24'h535767;
                default: begin
                    color = 24'h26394C;
                    if (screen_x >= 272 && screen_x < 368 && screen_y >= 384)
                        color = pixel_y[3] ? 24'h441E2C : 24'h602537;
                end
            endcase
            if (screen_x >= 576 && screen_x < 608 && screen_y >= 352 && screen_y < 384)
                color = 24'h339875;
            if (overlaps(screen_x, screen_y, 1, 1, int'($signed(scene.x)),
                         int'($signed(scene.y)), PLAYER_W, PLAYER_H))
                color = 24'hF6CD61;
            if (scene.target_valid &&
                (screen_x >>> 4) == int'($signed(scene.target_x)) &&
                (screen_y >>> 4) == int'($signed(scene.target_y)) &&
                (pixel_x[3:0] == 0 || pixel_x[3:0] == 15 ||
                 pixel_y[3:0] == 0 || pixel_y[3:0] == 15))
                color = scene.target_legal ? 24'h79EEF5 : 24'hF38383;
        end
        if (terminal_text || hud_text) begin
            color = 24'h101923;
            if (letter_x < 5 && glyph[4-letter_x])
                color = 24'hF3F5E9;
        end
    end

    always_ff @(posedge clk) begin
        if (reset) begin
            pixel_x <= 0;
            pixel_y <= 0;
            pixel_active <= 0;
            pixel_hs <= 1;
            pixel_vs <= 1;
            {out_active, out_hs, out_vs} <= 3'b011;
            rgb <= 0;
        end else begin
            {pixel_x, pixel_y, pixel_active, pixel_hs, pixel_vs} <= {x, y, active, hs, vs};
            {out_active, out_hs, out_vs} <= {pixel_active, pixel_hs, pixel_vs};
            rgb <= pixel_active ? color : 24'd0;
        end
    end
endmodule
