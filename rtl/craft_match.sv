// 3x3 crafting recipes (Minecraft-style shapes).
//   any log alone                  -> 4 planks of that wood
//   2 planks stacked vertically    -> 4 sticks
//   pickaxe  MMM / .S. / .S.
//   axe      MM. / MS. / .S.  (either hand, either column)
//   shovel   M / S / S        (any column)
//   sword    M / M / S        (any column)
// M is planks (wood tier), stone (stone tier) or iron ore (iron tier); all M
// cells must be the same material. Every other cell must be empty.
module craft_match (
    input logic [8:0][5:0] grid,      // cell r*3+c
    output game_pkg::item_t out_item,
    output logic [6:0] out_count
);
    import game_pkg::*;
    localparam logic [2:0] C_EMPTY = 0, C_PLANK = 1, C_STONE = 2, C_IRON = 3,
        C_STICK = 4, C_LOG = 5, C_OTHER = 6;
    logic [8:0][2:0] cat;
    logic [8:0] nonempty;

    always_comb begin
        for (int i = 0; i < 9; i++) begin
            case (grid[i])
                6'd0: cat[i] = C_EMPTY;
                6'(T_OAK_PLANK), 6'(T_BIRCH_PLANK), 6'(T_SPRUCE_PLANK): cat[i] = C_PLANK;
                6'(T_STONE): cat[i] = C_STONE;
                6'(T_IRON): cat[i] = C_IRON;
                I_STICK: cat[i] = C_STICK;
                6'(T_OAK_LOG), 6'(T_BIRCH_LOG), 6'(T_SPRUCE_LOG): cat[i] = C_LOG;
                default: cat[i] = C_OTHER;
            endcase
            nonempty[i] = grid[i] != 0;
        end
    end

    // Returns the tier+1 (1 wood, 2 stone, 3 iron) when the grid holds exactly
    // material on mmask and sticks on smask; 0 otherwise.
    function automatic logic [1:0] shape(input logic [8:0] mmask, input logic [8:0] smask,
                                         input logic [8:0][2:0] c, input logic plank_only);
        logic [2:0] mat;
        logic ok;
        mat = C_EMPTY;
        ok = 1;
        for (int i = 0; i < 9; i++) begin
            if (mmask[i]) begin
                if (c[i] != C_PLANK && c[i] != C_STONE && c[i] != C_IRON) ok = 0;
                if (plank_only && c[i] != C_PLANK) ok = 0;
                if (mat == C_EMPTY) mat = c[i];
                else if (mat != c[i]) ok = 0;
            end else if (smask[i]) begin
                if (c[i] != C_STICK) ok = 0;
            end else if (c[i] != C_EMPTY) ok = 0;
        end
        if (!ok) return 2'd0;
        case (mat)
            C_PLANK: return 2'd1;
            C_STONE: return 2'd2;
            C_IRON: return 2'd3;
            default: return 2'd0;
        endcase
    endfunction

    logic [1:0] pick, axe, shovel, sword, sticks;
    logic [3:0] count_nonempty;
    int log_at;
    logic [8:0] m, s;
    logic [1:0] r, r1, r2, r3, r4;

    always_comb begin
        pick = shape(9'b000_000_111, 9'b010_010_000, cat, 0);
        // bit i = cell i, cell 0 is the top-left
        axe = 0;
        for (int a = 0; a < 4; a++) begin
            case (a)
                0: begin m = 9'b000_001_011; s = 9'b010_010_000; end  // MM. / MS. / .S.
                1: begin m = 9'b000_010_110; s = 9'b100_100_000; end  // .MM / .MS / ..S
                2: begin m = 9'b000_010_011; s = 9'b001_001_000; end  // MM. / SM. / S..
                default: begin m = 9'b000_100_110; s = 9'b010_010_000; end // .MM / .SM / .S.
            endcase
            r = shape(m, s, cat, 0);
            if (r != 0) axe = r;
        end
        shovel = 0;
        sword = 0;
        sticks = 0;
        for (int c = 0; c < 3; c++) begin
            r1 = shape(9'(1 << c), 9'((1 << (c+3)) | (1 << (c+6))), cat, 0);
            r2 = shape(9'((1 << c) | (1 << (c+3))), 9'(1 << (c+6)), cat, 0);
            r3 = shape(9'((1 << c) | (1 << (c+3))), 9'd0, cat, 1);
            r4 = shape(9'((1 << (c+3)) | (1 << (c+6))), 9'd0, cat, 1);
            if (r1 != 0) shovel = r1;
            if (r2 != 0) sword = r2;
            if (r3 != 0 || r4 != 0) sticks = 1;
        end
        count_nonempty = 0;
        log_at = -1;
        for (int i = 0; i < 9; i++) begin
            count_nonempty = count_nonempty + 4'(nonempty[i]);
            if (cat[i] == C_LOG) log_at = i;
        end

        out_item = I_NONE;
        out_count = 0;
        if (count_nonempty == 1 && log_at >= 0) begin
            out_item = 6'(grid[log_at] + 6'd3);    // log -> plank of the same wood
            out_count = 4;
        end else if (sticks != 0) begin
            out_item = I_STICK;
            out_count = 4;
        end else if (pick != 0) begin
            out_item = 6'(I_WOOD_PICK + pick - 1);
            out_count = 1;
        end else if (axe != 0) begin
            out_item = 6'(I_WOOD_AXE + axe - 1);
            out_count = 1;
        end else if (shovel != 0) begin
            out_item = 6'(I_WOOD_SHOVEL + shovel - 1);
            out_count = 1;
        end else if (sword != 0) begin
            out_item = 6'(I_WOOD_SWORD + sword - 1);
            out_count = 1;
        end
    end
endmodule
