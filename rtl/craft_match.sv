// Crafting recipes, Minecraft shapes. The grid is always 3x3; the 2x2
// inventory grid uses cells 0, 1, 3 and 4 with the rest empty, so every
// recipe that fits in 2x2 also works there.
//   any log alone                     -> 4 planks of that wood
//   2 planks stacked                  -> 4 sticks          (any position)
//   2x2 planks                        -> crafting table    (any position)
//   8 cobblestone around an empty middle -> furnace        (3x3 only)
//   pickaxe  MMM / .S. / .S.          axe  MM / MS / .S  (either hand)
//   shovel   M / S / S                sword M / M / S
// M = planks (wood), cobblestone (stone), iron ingot, gold ingot; all M cells
// must be the same material. Every other cell must be empty.
module craft_match (
    input logic [8:0][5:0] grid,      // cell r*3+c
    output game_pkg::item_t out_item,
    output logic [7:0] out_count
);
    import game_pkg::*;
    localparam logic [2:0] C_EMPTY = 0, C_PLANK = 1, C_COBBLE = 2, C_IRON = 3,
        C_GOLD = 4, C_STICK = 5, C_LOG = 6, C_OTHER = 7;
    logic [8:0][2:0] cat;

    always_comb begin
        for (int i = 0; i < 9; i++) begin
            case (grid[i])
                6'd0: cat[i] = C_EMPTY;
                6'(T_OAK_PLANK), 6'(T_BIRCH_PLANK), 6'(T_SPRUCE_PLANK): cat[i] = C_PLANK;
                6'(T_COBBLE): cat[i] = C_COBBLE;
                I_IRON_INGOT: cat[i] = C_IRON;
                I_GOLD_INGOT: cat[i] = C_GOLD;
                I_STICK: cat[i] = C_STICK;
                6'(T_OAK_LOG), 6'(T_BIRCH_LOG), 6'(T_SPRUCE_LOG): cat[i] = C_LOG;
                default: cat[i] = C_OTHER;
            endcase
        end
    end

    // Returns tier+1 (1 wood, 2 stone, 3 iron, 4 gold) when the grid holds
    // exactly material on mmask and sticks on smask; 0 otherwise.
    // mat_only forces one category (planks for sticks/table, cobble for furnace).
    function automatic logic [2:0] shape(input logic [8:0] mmask, input logic [8:0] smask,
                                         input logic [8:0][2:0] c, input logic [2:0] mat_only);
        logic [2:0] mat;
        logic ok;
        mat = C_EMPTY;
        ok = 1;
        for (int i = 0; i < 9; i++) begin
            if (mmask[i]) begin
                if (c[i] == C_EMPTY || c[i] == C_STICK || c[i] == C_LOG || c[i] == C_OTHER) ok = 0;
                if (mat_only != C_EMPTY && c[i] != mat_only) ok = 0;
                if (mat == C_EMPTY) mat = c[i];
                else if (mat != c[i]) ok = 0;
            end else if (smask[i]) begin
                if (c[i] != C_STICK) ok = 0;
            end else if (c[i] != C_EMPTY) ok = 0;
        end
        if (!ok) return 3'd0;
        return mat;    // C_PLANK..C_GOLD = 1..4
    endfunction

    logic [2:0] pick, axe, shovel, sword, r, r1, r2;
    logic sticks, table_ok, furnace;
    logic [3:0] count_nonempty;
    int log_at;
    logic [8:0] m, s;

    always_comb begin
        // bit i = cell i, cell 0 is the top-left
        pick = shape(9'b000_000_111, 9'b010_010_000, cat, C_EMPTY);
        furnace = shape(9'b111_101_111, 9'd0, cat, C_COBBLE) != 0;
        axe = 0;
        for (int a = 0; a < 4; a++) begin
            case (a)
                0: begin m = 9'b000_001_011; s = 9'b010_010_000; end  // MM. / MS. / .S.
                1: begin m = 9'b000_010_110; s = 9'b100_100_000; end  // .MM / .MS / ..S
                2: begin m = 9'b000_010_011; s = 9'b001_001_000; end  // MM. / SM. / S..
                default: begin m = 9'b000_100_110; s = 9'b010_010_000; end // .MM / .SM / .S.
            endcase
            r = shape(m, s, cat, C_EMPTY);
            if (r != 0) axe = r;
        end
        shovel = 0;
        sword = 0;
        sticks = 0;
        for (int c = 0; c < 3; c++) begin
            r1 = shape(9'(1 << c), 9'((1 << (c+3)) | (1 << (c+6))), cat, C_EMPTY);
            r2 = shape(9'((1 << c) | (1 << (c+3))), 9'(1 << (c+6)), cat, C_EMPTY);
            if (r1 != 0) shovel = r1;
            if (r2 != 0) sword = r2;
            if (shape(9'((1 << c) | (1 << (c+3))), 9'd0, cat, C_PLANK) != 0 ||
                shape(9'((1 << (c+3)) | (1 << (c+6))), 9'd0, cat, C_PLANK) != 0)
                sticks = 1;
        end
        table_ok = shape(9'b000_011_011, 9'd0, cat, C_PLANK) != 0 ||
                shape(9'b000_110_110, 9'd0, cat, C_PLANK) != 0 ||
                shape(9'b011_011_000, 9'd0, cat, C_PLANK) != 0 ||
                shape(9'b110_110_000, 9'd0, cat, C_PLANK) != 0;
        count_nonempty = 0;
        log_at = -1;
        for (int i = 0; i < 9; i++) begin
            count_nonempty = count_nonempty + 4'(cat[i] != C_EMPTY);
            if (cat[i] == C_LOG) log_at = i;
        end

        out_item = I_NONE;
        out_count = 0;
        if (count_nonempty == 1 && log_at >= 0) begin
            out_item = 6'(grid[log_at] + 6'd3);    // log -> plank of the same wood
            out_count = 4;
        end else if (sticks) begin
            out_item = I_STICK;
            out_count = 4;
        end else if (table_ok) begin
            out_item = 6'(T_TABLE);
            out_count = 1;
        end else if (furnace) begin
            out_item = 6'(T_FURNACE);
            out_count = 1;
        end else if (pick != 0) begin
            out_item = 6'(I_WOOD_PICK + pick - 1);
            out_count = max_durability(2'(pick - 1));
        end else if (axe != 0) begin
            out_item = 6'(I_WOOD_AXE + axe - 1);
            out_count = max_durability(2'(axe - 1));
        end else if (shovel != 0) begin
            out_item = 6'(I_WOOD_SHOVEL + shovel - 1);
            out_count = max_durability(2'(shovel - 1));
        end else if (sword != 0) begin
            out_item = 6'(I_WOOD_SWORD + sword - 1);
            out_count = max_durability(2'(sword - 1));
        end
    end
endmodule
