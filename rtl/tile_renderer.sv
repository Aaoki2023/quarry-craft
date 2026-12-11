// Pixel pipeline.
//   stage 0: raster x/y -> tile RAM, height RAM and inventory slot reads
//   stage 1: registered pixel + read data -> combinational color
//   stage 2: registered RGB, blank, HS, VS to the DAC
module tile_renderer (
    input logic clk, reset,
    input logic [9:0] x, y,
    input logic active, hs, vs,
    input game_pkg::scene_t scene,
    // tile RAM render port
    output logic render_read,
    output game_pkg::addr_t render_addr,
    input game_pkg::tile_t render_tile,
    // surface heights
    output logic [8:0] height_col,
    input logic [4:0] height_row,
    // inventory
    output logic [5:0] slot_rd,
    input game_pkg::item_t slot_item,
    input logic [7:0] slot_count,
    input logic [5:0] cursor_slot,
    input game_pkg::item_t held_item,
    input logic [7:0] held_count,
    input logic [7:0] furnace_cook,
    input logic furnace_burning,
    input logic [239:0] mob_bus,
    output logic [23:0] rgb,
    output logic out_active, out_hs, out_vs
);
    import game_pkg::*;
    import text_rom::*;

    // ------------------------------------------------ helpers
    function automatic logic [23:0] shade(input logic [23:0] c, input logic [1:0] amount);
        // 0 none, 1 = 3/4, 2 = 1/2, 3 = 1/4
        logic [23:0] h, q;
        h = {1'b0, c[23:17], 1'b0, c[15:9], 1'b0, c[7:1]};
        q = {2'b0, c[23:18], 2'b0, c[15:10], 2'b0, c[7:2]};
        case (amount)
            2'd1: return h + q;
            2'd2: return h;
            2'd3: return q;
            default: return c;
        endcase
    endfunction

    // Slot under a screen pixel. Returns slot 63 when none.
    function automatic logic [5:0] slot_at(input int px, input int py, input logic panel,
                                           input logic tbl, input logic furn);
        int r, c;
        if (py >= 440 && py < 472 && px >= 176 && px < 464)
            return 6'((px - 176) >> 5);
        if (panel) begin
            if (px >= 64 && px < 352 && py >= 112 && py < 208) begin
                r = (py - 112) >> 5;
                c = (px - 64) >> 5;
                return 6'(9 + r*9 + c);
            end
            if (px >= 64 && px < 352 && py >= 224 && py < 256)
                return 6'((px - 64) >> 5);
            if (furn) begin
                if (px >= 416 && px < 448 && py >= 112 && py < 144) return 6'd46;
                if (px >= 416 && px < 448 && py >= 176 && py < 208) return 6'd47;
                if (px >= 520 && px < 552 && py >= 144 && py < 176) return 6'd48;
            end else begin
                if (px >= 384 && px < 480 && py >= 112 && py < 208) begin
                    r = (py - 112) >> 5;
                    c = (px - 384) >> 5;
                    if (tbl || (r <= 1 && c <= 1)) return 6'(36 + r*3 + c);
                end
                if (px >= 520 && px < 552 && py >= 144 && py < 176)
                    return 6'd45;
            end
        end
        return 6'd63;
    endfunction

    // Top-left pixel of a panel slot (inventory screen layout).
    function automatic logic [19:0] slot_origin(input logic [5:0] s);
        int sx, sy;
        if (s < 9) begin sx = 64 + int'(s)*32; sy = 224; end
        else if (s < 36) begin sx = 64 + ((int'(s) - 9) % 9)*32; sy = 112 + ((int'(s) - 9) / 9)*32; end
        else if (s < 45) begin sx = 384 + ((int'(s) - 36) % 3)*32; sy = 112 + ((int'(s) - 36) / 3)*32; end
        else if (s == 46) begin sx = 416; sy = 112; end
        else if (s == 47) begin sx = 416; sy = 176; end
        else begin sx = 520; sy = 144; end
        return {10'(sx), 10'(sy)};
    endfunction

    // ------------------------------------------------ stage 0
    logic [13:0] wx0;
    logic world_mode, panel;
    assign panel = scene.mode == M_INV || scene.mode == M_FURN;
    assign world_mode = scene.mode == M_PLAY || panel || scene.mode == M_DEAD;
    assign wx0 = 14'(scene.cam_x) + 14'(x);
    assign render_read = active && !reset && world_mode && y < VIEW_H;
    assign render_addr = {scene.level, 9'(wx0 >> 4), 5'(y >> 4)};
    assign height_col = 9'(wx0 >> 4);
    assign slot_rd = scene.mode == M_DEAD ? 6'd63 :
        slot_at(int'(x), int'(y), panel, scene.at_table, scene.mode == M_FURN);

    logic [9:0] px1, py1;
    logic act1, hs1, vs1;
    item_t sitem1;
    logic [7:0] scount1;
    logic [7:0] frame_count;
    always_ff @(posedge clk) begin
        if (reset) begin
            px1 <= 0; py1 <= 0; act1 <= 0; hs1 <= 1; vs1 <= 1;
            sitem1 <= 0; scount1 <= 0; frame_count <= 0;
        end else begin
            {px1, py1, act1, hs1, vs1} <= {x, y, active, hs, vs};
            sitem1 <= slot_item;
            scount1 <= slot_count;
            if (x == 0 && y == 480) frame_count <= frame_count + 1'b1;
        end
    end

    // ------------------------------------------------ stage 1
    int sx, sy;
    logic [13:0] wx1;
    assign sx = int'(px1);
    assign sy = int'(py1);
    assign wx1 = 14'(scene.cam_x) + 14'(px1);

    // world block texture
    tile_t wtile;
    logic [2:0] wu, wv;
    logic [23:0] wrgb;
    logic wclear;
    block_art world_art (.tile(wtile), .u(wu), .v(wv), .rgb(wrgb), .clear(wclear));

    // background textures (dirt wall, stone wall) share a second lookup
    tile_t btile;
    logic [23:0] brgb;
    logic back_clear_unused;
    block_art back_art (.tile(btile), .u(wu), .v(wv), .rgb(brgb), .clear(back_clear_unused));

    // player sprite
    logic [3:0] pcol;
    logic [4:0] prow;
    logic pstride;
    logic [23:0] prgb;
    logic pclear;
    player_art sprite (.col(pcol), .row(prow), .stride(pstride), .rgb(prgb), .clear(pclear));

    // item icons (slot or held stack)
    item_t icon_item;
    logic [2:0] iu, iv;
    logic [23:0] icon_block_rgb, icon_tool_rgb;
    logic icon_block_clear, icon_tool_clear;
    block_art icon_block (.tile(5'(icon_item)), .u(iu), .v(iv), .rgb(icon_block_rgb), .clear(icon_block_clear));
    item_art icon_tool (.item(icon_item), .u(iu), .v(iv), .rgb(icon_tool_rgb), .clear(icon_tool_clear));

    // text
    logic [7:0] ch;
    logic [2:0] gy;
    logic [4:0] glyph;
    font_rom font (.character(ch), .row(gy), .pixels(glyph));

    // crack pattern: stage at which each texel darkens (0 never)
    localparam logic [127:0] CRACK = 128'h0040_0110_0450_1800_0a20_2084_8008_0000;

    // text region description
    function automatic logic [15:0] text_cell(input int dx, input int dy, input int lg, input int n);
        // returns {hit, col[5:0], gx[2:0], gy[2:0], 3'b0}
        int col, rem, sc;
        sc = 1 << lg;
        if (dx < 0 || dy < 0 || dy >= 7*sc || dx >= n*6*sc) return 16'd0;
        col = (dx * 683) >> (12 + lg);
        rem = dx - col*6*sc;
        return {1'b1, 6'(col), 3'(rem >> lg), 3'(dy >> lg), 3'b0};
    endfunction

    logic [23:0] color;
    logic [15:0] tc;
    logic text_hit;
    logic [23:0] text_color;
    logic [5:0] sl;           // slot under this pixel
    logic [4:0] lx, ly;       // position inside the slot
    logic [19:0] org;
    int hx, hy;               // held icon origin
    logic in_held;
    logic [7:0] show_count;
    logic [7:0] dur_w;        // durability bar width 0-16
    logic [3:0] tens, ones;
    logic [319:0] line;
    int tx, ty;
    logic is_target, outline;
    logic [1:0] crack_at;
    logic [2:0] gxs;
    int n;

    // ---------- art lookup inputs, kept apart from the color mux
    logic player_hit, title_mode;
    int prx, pry;
    assign title_mode = scene.mode == M_BOOT || scene.mode == M_GEN || scene.mode == M_TITLE;
    always_comb begin
        sl = scene.mode == M_DEAD ? 6'd63 : slot_at(sx, sy, panel, scene.at_table, scene.mode == M_FURN);
        lx = 0; ly = 0;
        if (sl != 63) begin
            if (sy >= 440 && sy < 472 && sx >= 176 && sx < 464) begin
                lx = 5'(sx - 176);
                ly = 5'(sy - 440);
            end else begin
                lx = 5'(sx - int'(slot_origin(sl) >> 10));
                ly = 5'(sy - int'(slot_origin(sl) & 20'h3FF));
            end
        end
        org = slot_origin(cursor_slot);
        hx = int'(org[19:10]) + 14;
        hy = int'(org[9:0]) - 6;

        // block textures
        wu = world_mode ? wx1[3:1] : px1[3:1];
        wv = py1[3:1];
        btile = scene.level ? T_STONE : T_DIRT;
        if (world_mode)
            wtile = render_tile;
        else if ((sy >> 4) == 22)
            wtile = T_GRASS;
        else if ((sy >> 4) <= 24)
            wtile = T_DIRT;
        else if ((sx >> 4) % 7 == 3 && (sy >> 4) == 27)
            wtile = T_IRON;
        else if ((sx >> 4) % 11 == 5 && (sy >> 4) == 28)
            wtile = T_GOLD;
        else
            wtile = T_STONE;

        // player sprite
        if (world_mode) begin
            prx = int'(wx1) - int'(scene.x);
            pry = sy - int'(scene.y);
        end else begin
            prx = sx - 314;
            pry = sy - (352 - PLAYER_H);
        end
        player_hit = (world_mode ? sy < VIEW_H : title_mode) &&
            prx >= 0 && prx < PLAYER_W && pry >= 0 && pry < PLAYER_H;
        pcol = 4'((world_mode && !scene.face_right) ? PLAYER_W-1 - prx : prx);
        prow = 5'(pry);
        pstride = world_mode && scene.anim[2];

        // item icon: held stack over the slot icon
        in_held = panel && held_item != I_NONE &&
            sx >= hx && sx < hx + 16 && sy >= hy && sy < hy + 16;
        icon_item = I_NONE;
        iu = 0;
        iv = 0;
        if (in_held) begin
            icon_item = held_item;
            iu = 3'((sx - hx) >> 1);
            iv = 3'((sy - hy) >> 1);
        end else if (world_mode && sl != 63 && sitem1 != I_NONE &&
                     lx >= 8 && lx < 24 && ly >= 6 && ly < 22) begin
            icon_item = sitem1;
            iu = 3'((lx - 8) >> 1);
            iv = 3'((ly - 6) >> 1);
        end

        // hearts above the hotbar: 10 x 16 px from x = 176, y = 414
        hi = (sx - 176) >> 4;
        heart_hit = (scene.mode == M_PLAY || panel) && sx >= 176 && sx < 336 && sy >= 414 && sy < 430;
        hu = 3'(((sx - 176) & 15) >> 1);
        hv = 3'((sy - 414) >> 1);
        hkind = int'(scene.health) >= 2*hi + 2 ? 2'd2 : (int'(scene.health) == 2*hi + 1 ? 2'd1 : 2'd0);
        // furnace flame between the input and fuel slots
        fu = 3'((sx - 424) >> 1);
        fv = 3'((sy - 152) >> 1);
        flame_hit = scene.mode == M_FURN && sx >= 424 && sx < 440 && sy >= 152 && sy < 168;
    end

    int hi;
    logic heart_hit, flame_hit;
    logic [2:0] hu, hv, fu, fv;
    logic [1:0] hkind;
    logic [23:0] heart_rgb, flame_rgb;
    logic heart_clear, flame_clear;
    heart_art hearts (.kind(hkind), .u(hu), .v(hv), .rgb(heart_rgb), .clear(heart_clear));
    flame_art flame (.lit(furnace_burning), .u(fu), .v(fv), .rgb(flame_rgb), .clear(flame_clear));

    always_comb begin
        ch = 8'h20; gy = 0; gxs = 0; n = 0;
        text_hit = 0;
        text_color = 24'hFFFFFF;
        tc = 0;
        line = '0;
        color = 24'h000000;
        show_count = 0;
        dur_w = 0;
        tens = 0; ones = 0;
        tx = 0; ty = 0;
        is_target = 0; outline = 0;
        crack_at = 0;

        if (world_mode) begin
            // ================= world view
            if (sy < VIEW_H) begin
                ty = sy >> 4;
                tx = int'(wx1 >> 4);
                // background
                if (scene.level) color = shade(brgb, 2'd2);
                else if (ty >= int'(height_row)) color = shade(brgb, 2'd2);
                else color = {8'(8'h6A + (sy >> 3)), 8'(8'hB2 + (sy >> 4)), 8'hEE};
                // tile
                if (render_tile != T_AIR && !wclear) begin
                    color = wrgb;
                    if (is_solid(render_tile) && (wx1[3:0] == 4'hF || py1[3:0] == 4'hF))
                        color = shade(wrgb, 2'd1);
                end
                // mining target and crack
                is_target = scene.target_valid && scene.mode != M_DEAD && tx == int'(scene.target_x) && ty == int'(scene.target_y);
                outline = is_target && (wx1[3:0] == 0 || wx1[3:0] == 15 || py1[3:0] == 0 || py1[3:0] == 15);
                crack_at = CRACK[127 - {py1[3:1], wx1[3:1], 1'b0} -: 2];
                if (is_target && scene.crack != 0 && crack_at != 0 && crack_at <= scene.crack)
                    color = 24'h1A1A1A;
                // mobs, above the tiles and below the player
                if (mob_hit) color = mob_rgb;
                // player
                if (player_hit && !pclear) begin
                    color = scene.sneak ? shade(prgb, 2'd1) : prgb;
                    if (scene.hurt_flash)
                        color = {8'hFF, 1'b0, color[15:9], 1'b0, color[7:1]};
                end
                if (outline)
                    color = scene.target_legal ? 24'hFFFFFF : 24'hE04040;
            end else begin
                // ================= HUD band
                color = sy == VIEW_H ? 24'h4A4A5C : 24'h1C1C26;
            end

            if (heart_hit && !heart_clear) color = heart_rgb;

            if (scene.mode == M_DEAD && sy < VIEW_H)
                color = {1'b1, color[23:17], 2'b0, color[15:10], 2'b0, color[7:2]};

            if (panel && sy < VIEW_H) begin
                color = shade(color, 2'd2);
                if (sx >= 48 && sx < 576 && sy >= 72 && sy < 288) begin
                    color = 24'hC6C6C6;
                    if (sx < 50 || sy < 74) color = 24'hFFFFFF;
                    if (sx >= 574 || sy >= 286) color = 24'h555555;
                end
            end

            // ---------- slots
            if (sl != 63) begin
                color = 24'h8B8B8B;
                if (lx == 0 || ly == 0) color = 24'h373737;
                if (lx == 31 || ly == 31) color = 24'hFFFFFF;
                if ((sl == 45 || sl == 48) && panel) color = (lx == 0 || ly == 0) ? 24'h373737 :
                    ((lx == 31 || ly == 31) ? 24'hFFFFFF : 24'hA0A0A0);
                // selected hotbar slot in the HUD band
                if (sy >= 440 && 4'(sl) == scene.selected && sl < 9 &&
                    (lx <= 1 || ly <= 1 || lx >= 30 || ly >= 30))
                    color = 24'hFFFFFF;
                // inventory cursor
                if (panel && sy < 432 && sl == cursor_slot &&
                    (lx <= 1 || ly <= 1 || lx >= 30 || ly >= 30))
                    color = 24'hFFD800;
                if (sitem1 != I_NONE && !is_tool(sitem1) && scount1 > 1) show_count = scount1;
                // tool durability bar under the icon
                if (is_tool(sitem1)) begin
                    case (tool_tier(sitem1))
                        2'd0: dur_w = 8'((int'(scount1) * 1111) >> 12);   // 16/59
                        2'd1: dur_w = 8'((int'(scount1) * 501) >> 12);    // 16/131
                        2'd2: dur_w = 8'((int'(scount1) * 263) >> 12);    // 16/250
                        default: dur_w = 8'((int'(scount1) * 2048) >> 12); // 16/32
                    endcase
                    if (dur_w < 16 && ly >= 23 && ly < 25 && lx >= 8 && lx < 24)
                        color = int'(lx) - 8 < int'(dur_w) ?
                            (dur_w > 8 ? 24'h40D040 : (dur_w > 4 ? 24'hE0D040 : 24'hE04040)) : 24'h202020;
                end
            end
            if (flame_hit && !flame_clear) color = flame_rgb;
            // furnace progress arrow
            if (scene.mode == M_FURN && sy >= 154 && sy < 166 && sx >= 456 && sx < 512) begin
                if ((sx < 500 && sy >= 157 && sy < 163) ||
                    (sx >= 500 && (sy - 160 < 0 ? 160 - sy : sy - 159) <= 6 - ((sx - 500) >> 1)))
                    color = sx - 456 < ((int'(furnace_cook) * 56) >> 8) ? 24'hFFFFFF : 24'h8B8B8B;
            end

            if (icon_item != I_NONE) begin
                if (is_block_item(icon_item)) begin
                    if (!icon_block_clear) begin
                        color = icon_block_rgb;
                        if (iu == 7 || iv == 7) color = shade(icon_block_rgb, 2'd1);
                    end
                end else if (!icon_tool_clear)
                    color = icon_tool_rgb;
            end

            // ---------- text: stack counts first, then labels
            tens = 0;
            ones = 0;
            begin
                n = in_held ? int'(held_count) : int'(show_count);
                if (n >= 60) begin tens = 6; ones = 4'(n - 60); end
                else if (n >= 50) begin tens = 5; ones = 4'(n - 50); end
                else if (n >= 40) begin tens = 4; ones = 4'(n - 40); end
                else if (n >= 30) begin tens = 3; ones = 4'(n - 30); end
                else if (n >= 20) begin tens = 2; ones = 4'(n - 20); end
                else if (n >= 10) begin tens = 1; ones = 4'(n - 10); end
                else ones = 4'(n);
            end
            if (in_held && held_count > 1 && !is_tool(held_item)) begin
                tc = text_cell(sx - (hx + 6), sy - (hy + 14), 0, 2);
                if (tc[15]) begin
                    text_hit = 1;
                    ch = tc[14:9] == 0 ? (tens == 0 ? 8'h20 : 8'h30 + 8'(tens)) : 8'h30 + 8'(ones);
                    gy = tc[5:3]; gxs = tc[8:6];
                end
            end else if (show_count > 1 && !in_held) begin
                tc = text_cell(int'(lx) - 17, int'(ly) - 23, 0, 2);
                if (tc[15]) begin
                    text_hit = 1;
                    ch = tc[14:9] == 0 ? (tens == 0 ? 8'h20 : 8'h30 + 8'(tens)) : 8'h30 + 8'(ones);
                    gy = tc[5:3]; gxs = tc[8:6];
                end
            end else if (sy >= 432) begin
                tc = text_cell(sx - 16, sy - 449, 1, 7);
                if (tc[15]) begin
                    text_hit = 1;
                    line = scene.level ? {"CAVES  ", 264'd0} : {"SURFACE", 264'd0};
                    ch = line[319 - int'(tc[14:9])*8 -: 8];
                    gy = tc[5:3]; gxs = tc[8:6];
                    text_color = scene.level ? 24'hB0B0C8 : 24'h9FE070;
                end else begin
                    tc = text_cell(sx - 536, sy - 449, 1, 7);
                    if (tc[15]) begin
                        text_hit = 1;
                        line = {"H: HELP", 264'd0};
                        ch = line[319 - int'(tc[14:9])*8 -: 8];
                        gy = tc[5:3]; gxs = tc[8:6];
                        text_color = 24'hA0A0B0;
                    end
                end
            end else if (scene.mode == M_DEAD) begin
                tc = text_cell(sx - 212, sy - 160, 2, 9);
                if (tc[15]) begin
                    text_hit = 1;
                    line = {"YOU DIED!", 248'd0};
                    ch = line[319 - int'(tc[14:9])*8 -: 8];
                    gy = tc[5:3]; gxs = tc[8:6];
                    text_color = 24'hFFFFFF;
                end
                tc = text_cell(sx - 188, sy - 240, 1, 22);
                if (tc[15]) begin
                    text_hit = 1;
                    line = {"PRESS SPACE TO RESPAWN", 144'd0};
                    ch = line[319 - int'(tc[14:9])*8 -: 8];
                    gy = tc[5:3]; gxs = tc[8:6];
                    text_color = frame_count[5] ? 24'hFFFFFF : 24'hFFC0C0;
                end
            end else if (panel) begin
                text_color = 24'h3F3F3F;
                tc = text_cell(sx - 64, sy - 86, 1, 9);
                if (tc[15]) begin
                    text_hit = 1;
                    line = {"INVENTORY", 248'd0};
                    ch = line[319 - int'(tc[14:9])*8 -: 8];
                    gy = tc[5:3]; gxs = tc[8:6];
                end
                tc = text_cell(sx - 384, sy - 86, 1, 8);
                if (tc[15]) begin
                    text_hit = 1;
                    line = scene.mode == M_FURN ? {"FURNACE ", 256'd0} : {"CRAFTING", 256'd0};
                    ch = line[319 - int'(tc[14:9])*8 -: 8];
                    gy = tc[5:3]; gxs = tc[8:6];
                end
                tc = text_cell(sx - 488, sy - 153, 1, 2);
                if (tc[15] && scene.mode != M_FURN) begin
                    text_hit = 1;
                    line = {"->", 304'd0};
                    ch = line[319 - int'(tc[14:9])*8 -: 8];
                    gy = tc[5:3]; gxs = tc[8:6];
                end
                tc = text_cell(sx - 64, sy - 268, 0, 36);
                if (tc[15]) begin
                    text_hit = 1;
                    line = {"WASD MOVE   SPACE TAKE/PUT   E CLOSE", 32'd0};
                    ch = line[319 - int'(tc[14:9])*8 -: 8];
                    gy = tc[5:3]; gxs = tc[8:6];
                end
            end
        end else if (scene.mode == M_HELP) begin
            // ================= help screen
            color = 24'h121A26;
            if (sx < 24 || sx >= 616 || sy < 24 || sy >= 456)
                color = 24'h0A0F17;
            if (sy >= 44 && sy < 44 + HELP_LINES*20) begin
                // 20-pixel line pitch: (dy * 205) >> 12 == dy / 20 for dy < 800
                n = ((sy - 44) * 205) >> 12;
                line = help_line(5'(n));
                tc = text_cell(sx - 80, sy - 44 - n*20, 1, 40);
                if (tc[15]) begin
                    text_hit = 1;
                    ch = line[319 - int'(tc[14:9])*8 -: 8];
                    gy = tc[5:3]; gxs = tc[8:6];
                    text_color = n == 0 ? 24'hFFD24A :
                        (n == 10 ? 24'h9FE070 : 24'hE6E6E6);
                end
            end
        end else begin
            // ================= title screen
            ty = sy >> 4;
            color = {8'(8'h4A + (sy >> 3)), 8'(8'h8C + (sy >> 3)), 8'hE0};
            if (ty >= 22) begin
                color = wrgb;
                if (px1[3:0] == 4'hF || py1[3:0] == 4'hF) color = shade(wrgb, 2'd1);
            end
            // the miner, standing on the grass
            if (player_hit && !pclear) color = prgb;
            // title with a drop shadow
            tc = text_cell(sx - 179, sy - 99, 2, 12);
            if (tc[15]) begin
                text_hit = 1;
                line = {"QUARRY CRAFT", 224'd0};
                ch = line[319 - int'(tc[14:9])*8 -: 8];
                gy = tc[5:3]; gxs = tc[8:6];
                text_color = 24'h3A2A1A;
            end
            tc = text_cell(sx - 176, sy - 96, 2, 12);
            if (tc[15]) begin
                text_hit = 1;
                line = {"QUARRY CRAFT", 224'd0};
                ch = line[319 - int'(tc[14:9])*8 -: 8];
                gy = tc[5:3]; gxs = tc[8:6];
                text_color = 24'hFFD24A;
            end
            tc = text_cell(sx - 206, sy - 200, 1, 19);
            if (tc[15] && (frame_count[5] || !scene.gen_done)) begin
                text_hit = 1;
                line = scene.gen_done ? {"PRESS SPACE TO PLAY", 168'd0} :
                                        {"GENERATING WORLD...", 168'd0};
                ch = line[319 - int'(tc[14:9])*8 -: 8];
                gy = tc[5:3]; gxs = tc[8:6];
                text_color = 24'hFFFFFF;
            end
            tc = text_cell(sx - 224, sy - 232, 1, 16);
            if (tc[15]) begin
                text_hit = 1;
                line = {"PRESS H FOR HELP", 192'd0};
                ch = line[319 - int'(tc[14:9])*8 -: 8];
                gy = tc[5:3]; gxs = tc[8:6];
                text_color = 24'hE8F0FF;
            end
        end
    end

    // glyph pixel of the text region that set ch
    logic [23:0] final_color;
    always_comb begin
        final_color = color;
        if (text_hit && gxs < 5 && glyph[3'd4 - gxs]) final_color = text_color;
    end

    // mobs (surface level only)
    logic mob_hit;
    logic [23:0] mob_rgb;
    mob_render mobs (.wx(wx1), .sy(py1), .level(scene.level), .mob_bus, .hit(mob_hit), .rgb(mob_rgb));

    // ------------------------------------------------ stage 2
    always_ff @(posedge clk) begin
        if (reset) begin
            {out_active, out_hs, out_vs} <= 3'b011;
            rgb <= 0;
        end else begin
            {out_active, out_hs, out_vs} <= {act1, hs1, vs1};
            rgb <= act1 ? final_color : 24'd0;
        end
    end
endmodule
