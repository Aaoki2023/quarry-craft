// Deterministic world generator. A fixed xorshift seed makes every
// generation identical, so the same world opens after every reset.
//
// Phase A  per column: surface height (gentle random walk), sand biomes,
//          cave entrance per 50-column sector, tree placement.
// Phase B  fill the surface level column by column.
// Phase C  fill the cave level with stone, ores, gravel and dirt.
// Phase D  carve worm tunnels through the cave level.
// Phase E  carve a landing room with passage tiles under each entrance.
//
// Writes go through the game port of the tile RAM while the title screen
// is shown, so the renderer never reads a half-built world.
module world_gen (
    input logic clk, reset, start,
    output logic busy, done,
    output logic wr_en,
    output game_pkg::addr_t wr_addr,
    output game_pkg::tile_t wr_tile,
    // surface height table, read by the renderer
    input logic [8:0] render_col,
    output logic [4:0] render_height,
    input logic [8:0] mob_col,          // second read port for mob_ctrl
    output logic [4:0] mob_height,
    output logic [4:0] spawn_row,
    output logic [game_pkg::NUM_CAVES-1:0][8:0] ent_x,
    output logic [game_pkg::NUM_CAVES-1:0][4:0] ent_row
);
    import game_pkg::*;
    localparam logic [31:0] SEED = 32'h2F6B_A9C1;
    localparam int WORMS = 24;   // 2 per entrance + 8 free tunnels

    // -------- RNG
    logic [31:0] rng;
    function automatic logic [31:0] xorshift(input logic [31:0] s);
        logic [31:0] t;
        t = s ^ (s << 13);
        t = t ^ (t >> 17);
        t = t ^ (t << 5);
        return t;
    endfunction

    function automatic logic [15:0] hash16(input logic [15:0] a);
        logic [15:0] t;
        t = a ^ 16'h5A3C;
        t = t ^ (t << 7);
        t = t ^ (t >> 9);
        t = t ^ (t << 8);
        t = t ^ (t >> 5) ^ 16'hC3A5;
        t = t ^ (t << 3);
        return t;
    endfunction

    // -------- small RAMs: height and tree info per column
    (* ramstyle = "M10K, no_rw_check" *) logic [4:0] hmem [0:511];
    (* ramstyle = "M10K, no_rw_check" *) logic [7:0] tmem [0:511];
    logic hm_we, tm_we;
    logic [8:0] hm_addr, tm_addr;
    logic [4:0] hm_wdata, hm_q;
    logic [7:0] tm_wdata, tm_q;
    always_ff @(posedge clk) begin
        if (hm_we) hmem[hm_addr] <= hm_wdata;
        hm_q <= hmem[hm_addr];
    end
    always_ff @(posedge clk) render_height <= hmem[render_col];
    always_ff @(posedge clk) mob_height <= hmem[mob_col];
    always_ff @(posedge clk) begin
        if (tm_we) tmem[tm_addr] <= tm_wdata;
        tm_q <= tmem[tm_addr];
    end

    typedef enum logic [3:0] {
        S_IDLE, S_A_SECTOR, S_A_COL, S_B_SETUP, S_B_CELL, S_C_CELL,
        S_D_INIT, S_D_CARVE, S_D_STEP, S_E_CELL, S_DONE
    } state_t;
    state_t state;

    logic [8:0] col;
    logic [4:0] row;
    logic [4:0] hcur;
    logic [2:0] calm;
    logic [3:0] tree_cd;
    logic sand_sector;
    logic [2:0] sector;
    logic [2:0] j;
    logic [4:0][7:0] win;     // trees at col-2 .. col+2
    logic [5:0] sec_col;      // column within the 50-column sector
    logic [4:0] col_h;
    logic col_sand;
    logic [4:0] worm;
    logic [8:0] wx;
    logic [4:0] wy;
    logic [6:0] wlen;
    logic wdir;
    logic [2:0] carve_i;
    logic [2:0] land_x;
    logic [1:0] land_y;

    // -------- helpers
    logic near_entrance, near_spawn;
    always_comb begin
        near_entrance = 0;
        for (int k = 0; k < NUM_CAVES; k++)
            if (int'(col) >= int'(ent_x[k]) - 3 && int'(col) <= int'(ent_x[k]) + 3)
                near_entrance = 1;
        near_spawn = col >= SPAWN_COL-4 && col <= SPAWN_COL+4;
    end

    logic is_passage_col;
    always_comb begin
        is_passage_col = 0;
        for (int k = 0; k < NUM_CAVES; k++)
            if (int'(col) >= int'(ent_x[k]) - 1 && int'(col) <= int'(ent_x[k]) + 1)
                is_passage_col = 1;
    end

    // Leaves from the tree (if any) within two columns.
    function automatic tile_t canopy(input logic [39:0] w, input int y);
        tile_t t;
        int o, a, dy;
        logic [1:0] kind;
        logic [7:0] wi;
        t = T_AIR;
        for (int i = 0; i < 5; i++) begin
            wi = w[i*8 +: 8];
            kind = wi[6:5];
            o = 2 - i;
            a = o < 0 ? -o : o;
            dy = y - int'(wi[4:0]);
            if (kind == 1 || kind == 2) begin
                if ((dy == -2 && a <= 1) || (dy == -1 && a <= 2) ||
                    (dy == 0 && a <= 2) || (dy == 1 && a == 1))
                    t = kind == 1 ? T_OAK_LEAVES : T_BIRCH_LEAVES;
            end else if (kind == 3) begin
                if ((dy == -2 && a == 0) || (dy == -1 && a <= 1) ||
                    (dy == 0 && a <= 1) || (dy == 1 && a <= 2) || (dy == 2 && a == 2))
                    t = T_SPRUCE_LEAVES;
            end
        end
        return t;
    endfunction

    // Stone with ores and blobs, shared by both levels.
    function automatic tile_t underground(input logic [8:0] x, input logic [4:0] y,
                                          input logic [31:0] r, input logic cave);
        logic [15:0] blob;
        tile_t t;
        blob = hash16({cave, x[8:2], y[4:1], 3'b101});
        t = T_STONE;
        if (blob[3:0] == 4'd0 && r[20:19] != 0) t = T_GRAVEL;
        else if (blob[3:0] == 4'd1 && r[20:19] != 0 && !cave) t = T_DIRT;
        else if (r[7:0] < (cave ? 8'd9 : 8'd5)) t = T_IRON;
        else if (r[7:0] < (cave ? 8'd13 : 8'd6) && (cave || y >= 20)) t = T_GOLD;
        else if (r[15:8] < (cave ? 8'd12 : 8'd10)) t = T_COAL;
        return t;
    endfunction

    // -------- surface level cell
    tile_t surface_tile;
    int d;
    logic [1:0] kind;
    always_comb begin
        d = int'(row) - int'(col_h);
        kind = win[2][6:5];
        surface_tile = T_AIR;
        if (col == 0 || col == WORLD_W-1 || row == LEVEL_H-1)
            surface_tile = T_BEDROCK;
        else if (row == LEVEL_H-2)
            surface_tile = rng[9] ? T_BEDROCK : T_STONE;
        else if (d == 0)
            surface_tile = is_passage_col ? T_PASSAGE : (col_sand ? T_SAND : T_GRASS);
        else if (d > 0) begin
            if (d <= 3) surface_tile = col_sand ? T_SAND : T_DIRT;
            else if (d == 4) surface_tile = rng[10] ? T_DIRT : T_STONE;
            else surface_tile = underground(col, row, rng, 1'b0);
        end else begin
            if (kind != 0 && row >= win[2][4:0])
                surface_tile = kind == 1 ? T_OAK_TREE : (kind == 2 ? T_BIRCH_TREE : T_SPRUCE_TREE);
            else
                surface_tile = canopy(win, int'(row));
        end
    end

    // -------- cave level cell
    tile_t cave_tile;
    always_comb begin
        if (col == 0 || col == WORLD_W-1 || row == 0 || row == LEVEL_H-1)
            cave_tile = T_BEDROCK;
        else if (row == 1 || row == LEVEL_H-2)
            cave_tile = rng[9] ? T_BEDROCK : T_STONE;
        else
            cave_tile = underground(col, row, rng, 1'b1);
    end

    // -------- landing room cell (phase E)
    logic [8:0] land_col;
    logic [4:0] land_row;
    logic [2:0] ent_i;
    tile_t land_tile;
    always_comb begin
        land_col = ent_x[ent_i] - 9'd2 + 9'(land_x);
        land_row = CAVE_PASS_ROW + 5'(land_y);
        if (land_y == 0)
            land_tile = (land_x >= 1 && land_x <= 3) ? T_PASSAGE : T_STONE;
        else if (land_y == 3)
            land_tile = T_STONE;
        else
            land_tile = T_AIR;
    end

    // -------- sequencer
    always_comb begin
        wr_en = 0;
        wr_addr = '0;
        wr_tile = T_AIR;
        case (state)
            S_B_CELL: begin
                wr_en = 1;
                wr_addr = {1'b0, col, row};
                wr_tile = surface_tile;
            end
            S_C_CELL: begin
                wr_en = 1;
                wr_addr = {1'b1, col, row};
                wr_tile = cave_tile;
            end
            S_D_CARVE: begin
                wr_en = int'(wy) - 1 + int'(carve_i) >= 2 && int'(wy) - 1 + int'(carve_i) <= 24;
                wr_addr = {1'b1, wx, 5'(int'(wy) - 1 + int'(carve_i))};
                wr_tile = T_AIR;
            end
            S_E_CELL: begin
                wr_en = 1;
                wr_addr = {1'b1, land_col, land_row};
                wr_tile = land_tile;
            end
            default: begin end
        endcase
    end

    assign busy = state != S_IDLE && state != S_DONE;
    assign done = state == S_DONE;

    always_comb begin
        hm_we = 0;
        tm_we = 0;
        hm_addr = col;
        tm_addr = col;
        hm_wdata = hcur;
        tm_wdata = {sand_sector, plant ? tree_kind : 2'd0,
                    plant ? 5'(hcur - 5'(trunk)) : 5'd0};
        if (state == S_A_COL) begin
            hm_we = 1;
            tm_we = 1;
        end else if (state == S_B_SETUP) begin
            tm_addr = col - 9'd2 + 9'(j);
        end
    end

    // Height step and tree decision for the column being built in phase A.
    logic [4:0] h_next;
    logic changed;
    logic plant;
    logic [1:0] tree_kind;
    logic [2:0] trunk;
    always_comb begin
        h_next = hcur;
        changed = 0;
        if (!near_spawn && !(int'(col) >= int'(ent_x[sector]) - 2 &&
                             int'(col) <= int'(ent_x[sector]) + 2) &&
            calm >= 3 && rng[3:0] < 4'd3) begin
            if ((rng[4] || hcur <= 11) && hcur < 15) begin
                h_next = hcur + 1'b1;
                changed = 1;
            end else if (hcur > 11) begin
                h_next = hcur - 1'b1;
                changed = 1;
            end
        end
        plant = tree_cd == 0 && !sand_sector && col >= 4 && col <= WORLD_W-5 &&
            !near_spawn && !near_entrance && rng[7:5] < 3'd3;
        tree_kind = rng[9:8] == 2'd2 ? 2'd2 : (rng[9:8] == 2'd3 ? 2'd3 : 2'd1);
        trunk = rng[11:10] == 2'd0 ? 3'd4 : (rng[11:10] == 2'd1 ? 3'd5 : 3'd6);
    end

    always_ff @(posedge clk) begin
        if (reset) begin
            state <= S_IDLE;
            col <= 0;
            row <= 0;
            rng <= SEED;
            spawn_row <= 13;
            for (int k = 0; k < NUM_CAVES; k++) begin
                ent_x[k] <= 9'd511;
                ent_row[k] <= 0;
            end
        end else begin
            case (state)
                S_IDLE: if (start) begin
                    rng <= SEED;
                    col <= 0;
                    row <= 0;
                    hcur <= 13;
                    calm <= 0;
                    tree_cd <= 2;
                    sector <= 0;
                    for (int k = 0; k < NUM_CAVES; k++) ent_x[k] <= 9'd511;
                    state <= S_A_SECTOR;
                end
                // ---- phase A
                S_A_SECTOR: begin
                    rng <= xorshift(rng);
                    ent_x[sector] <= col + 9'd8 + 9'(rng[4:0]);
                    sand_sector <= rng[9:8] == 2'd0 && sector != 4;
                    sec_col <= 0;
                    state <= S_A_COL;
                end
                S_A_COL: begin
                    // hm/tm written this cycle with hcur and tree word below
                    rng <= xorshift(rng);
                    if (col == SPAWN_COL) spawn_row <= hcur;
                    if (col == ent_x[sector]) ent_row[sector] <= hcur;
                    hcur <= h_next;
                    calm <= changed ? 3'd0 : (calm == 7 ? calm : calm + 1'b1);
                    if (plant) tree_cd <= 4'd5 + 4'(rng[13:12]);
                    else if (tree_cd != 0) tree_cd <= tree_cd - 1'b1;
                    if (col == WORLD_W-1) begin
                        col <= 0;
                        j <= 0;
                        state <= S_B_SETUP;
                    end else begin
                        col <= col + 1'b1;
                        if (sec_col == 49) begin
                            sector <= sector + 1'b1;
                            state <= S_A_SECTOR;
                        end else begin
                            sec_col <= sec_col + 1'b1;
                        end
                    end
                end
                // ---- phase B
                S_B_SETUP: begin
                    // tm_addr = col-2+j issued this cycle, data arrives next cycle
                    if (j != 0) begin
                        win[j-1] <= (int'(col) - 3 + int'(j) >= 0 &&
                                     int'(col) - 3 + int'(j) < WORLD_W) ? tm_q : 8'd0;
                    end
                    if (j == 1) col_h <= hm_q;
                    if (j == 3) col_sand <= tm_q[7];
                    if (j == 5) begin
                        row <= 0;
                        state <= S_B_CELL;
                    end else
                        j <= j + 1'b1;
                end
                S_B_CELL: begin
                    rng <= xorshift(rng);
                    if (row == LEVEL_H-1) begin
                        row <= 0;
                        j <= 0;
                        if (col == WORLD_W-1) begin
                            col <= 0;
                            state <= S_C_CELL;
                        end else begin
                            col <= col + 1'b1;
                            state <= S_B_SETUP;
                        end
                    end else
                        row <= row + 1'b1;
                end
                // ---- phase C
                S_C_CELL: begin
                    rng <= xorshift(rng);
                    if (row == LEVEL_H-1) begin
                        row <= 0;
                        if (col == WORLD_W-1) begin
                            worm <= 0;
                            state <= S_D_INIT;
                        end else
                            col <= col + 1'b1;
                    end else
                        row <= row + 1'b1;
                end
                // ---- phase D
                S_D_INIT: begin
                    rng <= xorshift(rng);
                    if (worm < 16) begin
                        wdir <= worm[0];
                        wx <= worm[0] ? ent_x[worm[3:1]] + 9'd2 : ent_x[worm[3:1]] - 9'd2;
                        wy <= 5'd10;
                        wlen <= 7'd25 + 7'(rng[5:0]);
                    end else begin
                        wdir <= rng[12];
                        wx <= 9'd20 + (rng[8:0] >= 9'd360 ? rng[8:0] - 9'd256 : rng[8:0]);
                        wy <= 5'd5 + 5'(rng[19:16]);
                        wlen <= 7'd20 + 7'(rng[5:0]);
                    end
                    carve_i <= 0;
                    state <= S_D_CARVE;
                end
                S_D_CARVE: begin
                    if (carve_i == 2 + (rng[14] ? 1 : 0)) begin
                        carve_i <= 0;
                        state <= S_D_STEP;
                    end else
                        carve_i <= carve_i + 1'b1;
                end
                S_D_STEP: begin
                    rng <= xorshift(rng);
                    if (wlen == 0 || (wdir && wx >= 397) || (!wdir && wx <= 2)) begin
                        if (worm == WORMS-1) begin
                            ent_i <= 0;
                            land_x <= 0;
                            land_y <= 0;
                            state <= S_E_CELL;
                        end else begin
                            worm <= worm + 1'b1;
                            state <= S_D_INIT;
                        end
                    end else begin
                        wlen <= wlen - 1'b1;
                        wx <= wdir ? wx + 1'b1 : wx - 1'b1;
                        if (rng[2:0] <= 1 && wy > 4) wy <= wy - 1'b1;
                        else if ((rng[2:0] == 2 || rng[2:0] == 3) && wy < 21) wy <= wy + 1'b1;
                        state <= S_D_CARVE;
                    end
                end
                // ---- phase E
                S_E_CELL: begin
                    if (land_x == 4) begin
                        land_x <= 0;
                        if (land_y == 3) begin
                            land_y <= 0;
                            if (ent_i == NUM_CAVES-1) state <= S_DONE;
                            else ent_i <= ent_i + 1'b1;
                        end else
                            land_y <= land_y + 1'b1;
                    end else
                        land_x <= land_x + 1'b1;
                end
                S_DONE: if (start) state <= S_IDLE;
                default: state <= S_IDLE;
            endcase
        end
    end

endmodule
