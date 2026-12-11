// Mob and arrow overlay for one pixel (combinational).
// The renderer composites it above the tiles and below the player.
//
// State bus from mob_ctrl (MOB_BUS_W = 240 bits):
//   mob i (0-5) at bus[32*i +: 32]:
//     [31] active  [30:29] kind (0 zombie, 1 skeleton, 2 spider, 3 creeper)
//     [28:16] x (hitbox left, world pixels)  [15:7] y (hitbox top, level pixels)
//     [6] face_right  [5] hurt flash (red)  [4] fuse flash (white)
//     [3] walk frame  [2:0] 0
//   arrow j (0-1) at bus[192 + 24*j +: 24]:
//     [23] active  [22:10] x (left)  [9:1] y (top)  [0] flying right
// Arrows are 8 x 2 pixels.
module mob_render (
    input logic [13:0] wx,          // world pixel x
    input logic [9:0] sy,           // screen y (= level pixel y)
    input logic level,              // 1 = caves: no mobs drawn
    input logic [239:0] mob_bus,
    output logic hit,
    output logic [23:0] rgb
);
    localparam int MOBS = 6;

    // sprite size in texels and hitbox width in pixels, per kind
    function automatic int sprite_w(input logic [1:0] k);
        case (k)
            2'd2: return 14;
            2'd3: return 6;
            default: return 8;
        endcase
    endfunction
    function automatic int sprite_h(input logic [1:0] k);
        case (k)
            2'd2: return 6;
            2'd3: return 13;
            default: return 14;
        endcase
    endfunction
    function automatic int box_w(input logic [1:0] k);
        case (k)
            2'd2: return 28;
            default: return 12;
        endcase
    endfunction

    logic [1:0] kind;
    logic [3:0] u, v;
    logic [3:0] idx;
    logic found, red, white;
    int rx, ry, left, sw;
    logic [31:0] m;

    always_comb begin
        found = 0;
        kind = 0;
        u = 0;
        v = 0;
        red = 0;
        white = 0;
        rx = 0;
        ry = 0;
        left = 0;
        sw = 0;
        m = 0;
        if (!level) begin
            for (int i = MOBS-1; i >= 0; i--) begin
                m = mob_bus[32*i +: 32];
                sw = sprite_w(m[30:29]) * 2;
                // facing left mirrors the sprite around the hitbox
                left = m[6] ? int'(m[28:16]) : int'(m[28:16]) + box_w(m[30:29]) - sw;
                rx = int'(wx) - left;
                ry = int'(sy) - int'(m[15:7]);
                if (m[31] && rx >= 0 && rx < sw && ry >= 0 && ry < sprite_h(m[30:29]) * 2) begin
                    found = 1;
                    kind = m[30:29];
                    u = 4'(m[6] ? rx >> 1 : sprite_w(m[30:29]) - 1 - (rx >> 1));
                    v = 4'(ry >> 1);
                    red = m[5];
                    white = m[4];
                end
            end
        end
    end

    mob_art art (.kind, .u, .v, .idx);

    logic [23:0] base;
    always_comb begin
        case (idx)
            4'h1: base = 24'h101010;
            4'h2: base = 24'h4F8A3C;
            4'h3: base = 24'h37632A;
            4'h4: base = 24'h2E9BA0;
            4'h5: base = 24'h3A3F9A;
            4'h6: base = 24'hDCDCD4;
            4'h7: base = 24'h9A9A92;
            4'h8: base = 24'h3C3C3C;
            4'h9: base = 24'h5DBB4A;
            4'hA: base = 24'h8EDC6E;
            4'hB: base = 24'h2E6B26;
            4'hC: base = 24'h3A302A;
            4'hD: base = 24'h241C18;
            4'hE: base = 24'hE01818;
            4'hF: base = 24'h7A5230;
            default: base = 24'h000000;
        endcase
    end

    // arrows
    logic arrow_hit, arrow_tip;
    logic [23:0] a;
    int ax, ay;
    always_comb begin
        arrow_hit = 0;
        arrow_tip = 0;
        a = 0;
        ax = 0;
        ay = 0;
        if (!level) begin
            for (int j = 0; j < 2; j++) begin
                a = mob_bus[192 + 24*j +: 24];
                ax = int'(wx) - int'(a[22:10]);
                ay = int'(sy) - int'(a[9:1]);
                if (a[23] && ax >= 0 && ax < 8 && ay >= 0 && ay < 2) begin
                    arrow_hit = 1;
                    arrow_tip = a[0] ? ax >= 6 : ax <= 1;
                end
            end
        end
    end

    always_comb begin
        hit = arrow_hit || (found && idx != 0);
        rgb = base;
        if (red)
            rgb = {1'b1, base[23:17], 1'b0, base[15:9], 1'b0, base[7:1]};   // tinted red
        if (white)
            rgb = {1'b1, base[23:17], 1'b1, base[15:9], 1'b1, base[7:1]};   // blended white
        if (arrow_hit)
            rgb = arrow_tip ? 24'hB0B0B0 : 24'h8A6A3A;
    end
endmodule
