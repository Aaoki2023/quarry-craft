// Inventory, crafting grid, furnace and the cursor-held stack.
// Slot numbers: 0-8 hotbar, 9-35 main (9 + row*9 + col), 36-44 crafting grid
// (36 + row*3 + col; the 2x2 grid is 36, 37, 39, 40), 45 crafting output
// (virtual), 46 furnace input, 47 furnace fuel, 48 furnace output.
// A tool's count is its remaining durability (always one tool per slot).
// UI cursor grid: rows 0-2 have columns 0-8 (main), 9-11 (crafting or
// furnace) and 12 (output, row 1); row 3 is the hotbar.
module inventory (
    input logic clk, reset, frame_tick,
    // gameplay
    input logic [3:0] selected,
    output game_pkg::item_t sel_item,
    input logic add_en,
    input game_pkg::item_t add_item,
    input logic [6:0] add_count,
    input logic add2_en,                 // mob drops
    input game_pkg::item_t add2_item,
    input logic [6:0] add2_count,
    input logic use_one,                 // remove one block from the selected slot
    input logic wear_en,                 // wear the selected tool
    input logic [1:0] wear_amount,
    // inventory UI
    input logic ui_open, ui_table, ui_furnace, ui_close, ui_click,
    input logic [1:0] ui_dir,            // 0 up 1 down 2 left 3 right
    input logic ui_move,
    output logic [5:0] cursor_slot,
    output game_pkg::item_t held_item,
    output logic [7:0] held_count,
    // furnace display
    output logic [7:0] furnace_cook,     // 0-255 smelting progress
    output logic furnace_burning,
    // renderer read port (combinational)
    input logic [5:0] rd_slot,
    output game_pkg::item_t rd_item,
    output logic [7:0] rd_count
);
    import game_pkg::*;
    item_t items [0:48];
    logic [7:0] counts [0:48];
    logic [1:0] cur_row;
    logic [3:0] cur_col;
    logic table_mode, furnace_mode;

    // ---------------- crafting output
    logic [8:0][5:0] grid;
    item_t craft_item;
    logic [7:0] craft_count;
    always_comb
        for (int i = 0; i < 9; i++)
            grid[i] = (table_mode || i == 0 || i == 1 || i == 3 || i == 4) ? items[36 + i] : I_NONE;
    craft_match matcher (.grid, .out_item(craft_item), .out_count(craft_count));

    // ---------------- cursor
    function automatic logic allowed(input int r, input int c, input logic tbl, input logic furn);
        if (r < 0 || r > 3 || c < 0 || c > 12) return 0;
        if (r == 3) return c <= 8;
        if (c <= 8) return 1;
        if (c == 12) return r == 1;
        if (furn) return c == 10 && r != 1;
        if (tbl) return 1;
        return c <= 10 && r <= 1;
    endfunction

    always_comb begin
        if (cur_row == 3) cursor_slot = 6'(cur_col);
        else if (cur_col <= 8) cursor_slot = 6'(9 + int'(cur_row)*9 + int'(cur_col));
        else if (cur_col <= 11) cursor_slot = furnace_mode ? (cur_row == 0 ? 6'd46 : 6'd47) :
                                         6'(36 + int'(cur_row)*3 + int'(cur_col) - 9);
        else cursor_slot = furnace_mode ? 6'd48 : 6'd45;
    end

    int nr, nc;
    always_comb begin
        nr = int'(cur_row);
        nc = int'(cur_col);
        for (int k = 12; k >= 1; k--) begin
            case (ui_dir)
                2'd0: if (allowed(int'(cur_row) - k, int'(cur_col), table_mode, furnace_mode)) begin
                          nr = int'(cur_row) - k; nc = int'(cur_col); end
                2'd1: if (allowed(int'(cur_row) + k, int'(cur_col), table_mode, furnace_mode)) begin
                          nr = int'(cur_row) + k; nc = int'(cur_col); end
                2'd2: if (allowed(int'(cur_row), int'(cur_col) - k, table_mode, furnace_mode)) begin
                          nr = int'(cur_row); nc = int'(cur_col) - k; end
                default: if (allowed(int'(cur_row), int'(cur_col) + k, table_mode, furnace_mode)) begin
                          nr = int'(cur_row); nc = int'(cur_col) + k; end
            endcase
        end
    end

    assign sel_item = items[selected];

    always_comb begin
        rd_item = I_NONE;
        rd_count = 0;
        if (rd_slot == 45) begin
            rd_item = craft_item;
            rd_count = craft_count;
        end else if (rd_slot <= 48) begin
            rd_item = items[rd_slot];
            rd_count = counts[rd_slot];
        end
    end

    // ---------------- putting a stack into the inventory
    // Sources, in priority order: game add, close-time return, queued mob drop.
    logic [3:0] ret_idx;          // 0-8 crafting cells, 9 held stack, 10 idle
    logic [1:0] q_head, q_tail;
    logic [2:0] q_used;
    item_t q_item [4];
    logic [6:0] q_count [4];
    item_t put_item;
    logic [7:0] put_count;
    logic put_from_add, put_from_ret, put_from_q;
    always_comb begin
        put_from_add = add_en && add_item != I_NONE && add_count != 0;
        put_from_ret = !put_from_add && ret_idx <= 9;
        put_from_q = !put_from_add && !put_from_ret && q_used != 0;
        put_item = I_NONE;
        put_count = 0;
        if (put_from_add) begin
            put_item = add_item;
            put_count = 8'(add_count);
        end else if (put_from_ret) begin
            put_item = ret_idx == 9 ? held_item : items[36 + ret_idx];
            put_count = ret_idx == 9 ? held_count : counts[36 + ret_idx];
        end else if (put_from_q) begin
            put_item = q_item[q_head];
            put_count = 8'(q_count[q_head]);
        end
    end

    // matching partial stack (hotbar first), otherwise the first empty slot
    int put_slot, free_slot, match_slot;
    always_comb begin
        free_slot = -1;
        match_slot = -1;
        for (int s = 35; s >= 0; s--) begin
            if (items[s] == I_NONE) free_slot = s;
            else if (items[s] == put_item && !is_tool(put_item) &&
                     int'(counts[s]) + int'(put_count) <= 64)
                match_slot = s;
        end
        put_slot = match_slot >= 0 ? match_slot : free_slot;
    end

    // ---------------- furnace step (once per frame)
    item_t smelt;
    logic can_cook, need_fuel, have_fuel, lit;
    logic [11:0] burn_left, burn_next;
    logic furnace_due;
    always_comb begin
        smelt = smelt_result(items[46]);
        can_cook = smelt != I_NONE && counts[46] != 0 &&
            (items[48] == I_NONE || (items[48] == smelt && counts[48] < 64));
        need_fuel = can_cook && burn_left == 0;
        have_fuel = fuel_frames(items[47]) != 0 && counts[47] != 0;
        lit = burn_left != 0 || (need_fuel && have_fuel);
        burn_next = burn_left != 0 ? burn_left - 1'b1 :
                    ((need_fuel && have_fuel) ? fuel_frames(items[47]) - 1'b1 : 12'd0);
    end
    assign furnace_burning = burn_left != 0;

    // ---------------- click on the cursor slot
    logic [5:0] cs;
    item_t ci;
    logic [7:0] cc, room;
    logic out_slot;
    assign cs = cursor_slot;
    assign ci = cs == 45 ? craft_item : items[cs];
    assign cc = cs == 45 ? craft_count : counts[cs];
    assign room = max_stack(ci) - cc;
    assign out_slot = cs == 45 || cs == 48;

    logic busy_cmd;
    assign busy_cmd = put_from_add || put_from_ret || put_from_q || use_one ||
                      ui_open || ui_close || ui_move || ui_click;

    always_ff @(posedge clk) begin
        if (reset) begin
            for (int s = 0; s < 49; s++) begin
                items[s] <= I_NONE;
                counts[s] <= 0;
            end
            held_item <= I_NONE;
            held_count <= 0;
            cur_row <= 3;
            cur_col <= 0;
            table_mode <= 0;
            furnace_mode <= 0;
            ret_idx <= 10;
            q_head <= 0;
            q_tail <= 0;
            q_used <= 0;
            burn_left <= 0;
            furnace_cook <= 0;
            furnace_due <= 0;
        end else begin
            // queue mob drops
            if (add2_en && add2_item != I_NONE && add2_count != 0 && q_used != 4) begin
                q_item[q_tail] <= add2_item;
                q_count[q_tail] <= add2_count;
                q_tail <= q_tail + 1'b1;
            end
            q_used <= q_used + 3'((add2_en && add2_item != I_NONE && add2_count != 0 && q_used != 4) ? 1 : 0)
                             - 3'(put_from_q ? 1 : 0);
            if (put_from_q) q_head <= q_head + 1'b1;
            if (frame_tick) furnace_due <= 1;

            if (put_from_add || put_from_ret || put_from_q) begin
                if (put_item != I_NONE && put_slot >= 0) begin
                    items[put_slot] <= put_item;
                    counts[put_slot] <= counts[put_slot] + put_count;
                    if (put_from_ret) begin
                        if (ret_idx == 9) begin
                            held_item <= I_NONE;
                            held_count <= 0;
                        end else begin
                            items[36 + ret_idx] <= I_NONE;
                            counts[36 + ret_idx] <= 0;
                        end
                    end
                end
                if (put_from_ret) ret_idx <= ret_idx + 1'b1;   // full inventory: it stays put
            end else if (use_one) begin
                if (items[selected] != I_NONE) begin
                    if (counts[selected] <= 1) begin
                        items[selected] <= I_NONE;
                        counts[selected] <= 0;
                    end else
                        counts[selected] <= counts[selected] - 1'b1;
                end
            end else if (ui_open) begin
                cur_row <= 3;
                cur_col <= selected;
                table_mode <= ui_table;
                furnace_mode <= ui_furnace;
            end else if (ui_close) begin
                // give the crafting grid and the held stack back, one per clock
                ret_idx <= 0;
                table_mode <= 0;
                furnace_mode <= 0;
            end else if (ui_move) begin
                cur_row <= 2'(nr);
                cur_col <= 4'(nc);
            end else if (ui_click) begin
                if (out_slot) begin
                    // take the crafting or smelting result
                    if (ci != I_NONE &&
                        (held_item == I_NONE ||
                         (held_item == ci && !is_tool(ci) && int'(held_count) + int'(cc) <= 64))) begin
                        held_item <= ci;
                        held_count <= held_count + cc;
                        if (cs == 48) begin
                            items[48] <= I_NONE;
                            counts[48] <= 0;
                        end else
                            for (int i = 36; i < 45; i++) begin
                                if (items[i] != I_NONE && (table_mode || i == 36 || i == 37 || i == 39 || i == 40)) begin
                                    if (counts[i] <= 1) begin
                                        items[i] <= I_NONE;
                                        counts[i] <= 0;
                                    end else
                                        counts[i] <= counts[i] - 1'b1;
                                end
                            end
                    end
                end else if (held_item == I_NONE) begin
                    if (ci != I_NONE) begin              // pick up
                        held_item <= ci;
                        held_count <= cc;
                        items[cs] <= I_NONE;
                        counts[cs] <= 0;
                    end
                end else if (ci == I_NONE) begin         // put down
                    items[cs] <= held_item;
                    counts[cs] <= held_count;
                    held_item <= I_NONE;
                    held_count <= 0;
                end else if (ci == held_item && !is_tool(ci) && room != 0) begin   // merge
                    if (held_count <= room) begin
                        counts[cs] <= cc + held_count;
                        held_item <= I_NONE;
                        held_count <= 0;
                    end else begin
                        counts[cs] <= 8'd64;
                        held_count <= held_count - room;
                    end
                end else begin                           // swap
                    items[cs] <= held_item;
                    counts[cs] <= held_count;
                    held_item <= ci;
                    held_count <= cc;
                end
            end else if (furnace_due) begin
                furnace_due <= 0;
                burn_left <= burn_next;
                if (need_fuel && have_fuel) begin
                    if (counts[47] <= 1) begin
                        items[47] <= I_NONE;
                        counts[47] <= 0;
                    end else
                        counts[47] <= counts[47] - 1'b1;
                end
                if (can_cook && lit) begin
                    if (furnace_cook == 8'(COOK_FRAMES - 1)) begin
                        furnace_cook <= 0;
                        items[48] <= smelt;
                        counts[48] <= counts[48] + 1'b1;
                        if (counts[46] <= 1) begin
                            items[46] <= I_NONE;
                            counts[46] <= 0;
                        end else
                            counts[46] <= counts[46] - 1'b1;
                    end else
                        furnace_cook <= furnace_cook + 1'b1;
                end else
                    furnace_cook <= 0;
            end

            // tool wear never touches the slot an add can land in
            if (wear_en && is_tool(items[selected])) begin
                if (counts[selected] <= 8'(wear_amount)) begin
                    items[selected] <= I_NONE;      // the tool breaks
                    counts[selected] <= 0;
                end else
                    counts[selected] <= counts[selected] - 8'(wear_amount);
            end
        end
    end
endmodule
