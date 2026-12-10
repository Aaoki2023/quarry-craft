// 36-slot inventory, 3x3 crafting grid and the cursor-held stack.
// Slot numbers: 0-8 hotbar, 9-35 main (9 + row*9 + col), 36-44 crafting
// grid (36 + row*3 + col), 45 crafting output (virtual).
// Inventory UI cursor grid: rows 0-2 have columns 0-8 (main), 9-11
// (crafting) and 12 (output, row 1 only); row 3 is the hotbar.
// At most one command is accepted per clock; game_ctrl issues them at the
// end of a frame update.
module inventory (
    input logic clk, reset,
    // gameplay
    input logic [3:0] selected,
    output game_pkg::item_t sel_item,
    input logic add_en,
    input game_pkg::item_t add_item,
    input logic [6:0] add_count,
    input logic use_one,                 // remove one from the selected slot
    // inventory UI
    input logic ui_open, ui_close, ui_click,
    input logic [1:0] ui_dir,            // 0 up 1 down 2 left 3 right
    input logic ui_move,
    output logic [5:0] cursor_slot,
    output game_pkg::item_t held_item,
    output logic [6:0] held_count,
    // renderer read port (combinational)
    input logic [5:0] rd_slot,
    output game_pkg::item_t rd_item,
    output logic [6:0] rd_count
);
    import game_pkg::*;
    item_t items [0:44];
    logic [6:0] counts [0:44];
    logic [1:0] cur_row;
    logic [3:0] cur_col;

    // ---------------- crafting output
    logic [8:0][5:0] grid;
    item_t craft_item;
    logic [6:0] craft_count;
    always_comb
        for (int i = 0; i < 9; i++) grid[i] = items[36 + i];
    craft_match matcher (.grid, .out_item(craft_item), .out_count(craft_count));

    // ---------------- cursor -> slot
    always_comb begin
        if (cur_row == 3) cursor_slot = 6'(cur_col);
        else if (cur_col <= 8) cursor_slot = 6'(9 + int'(cur_row)*9 + int'(cur_col));
        else if (cur_col <= 11) cursor_slot = 6'(36 + int'(cur_row)*3 + int'(cur_col) - 9);
        else cursor_slot = 6'd45;
    end

    assign sel_item = items[selected];

    always_comb begin
        if (rd_slot == 45) begin
            rd_item = craft_item;
            rd_count = craft_count;
        end else if (rd_slot < 45) begin
            rd_item = items[rd_slot];
            rd_count = counts[rd_slot];
        end else begin
            rd_item = I_NONE;
            rd_count = 0;
        end
    end

    // ---------------- where an added stack goes: matching partial stack
    // (hotbar first), otherwise the first empty slot.
    int add_slot, free_slot, match_slot;
    always_comb begin
        free_slot = -1;
        match_slot = -1;
        for (int s = 35; s >= 0; s--) begin
            if (items[s] == I_NONE) free_slot = s;
            else if (items[s] == add_item &&
                     int'(counts[s]) + int'(add_count) <= int'(max_stack(add_item)))
                match_slot = s;
        end
        add_slot = match_slot >= 0 ? match_slot : free_slot;
    end

    // first empty or matching slot for the held stack when the UI closes
    int stash_slot;
    always_comb begin
        stash_slot = -1;
        for (int s = 35; s >= 0; s--)
            if (items[s] == I_NONE ||
                (items[s] == held_item && int'(counts[s]) + int'(held_count) <= int'(max_stack(held_item))))
                stash_slot = s;
    end

    // ---------------- click on the cursor slot
    logic [5:0] cs;
    item_t ci;
    logic [6:0] cc, room;
    assign cs = cursor_slot;
    assign ci = cs < 45 ? items[cs] : I_NONE;
    assign cc = cs < 45 ? counts[cs] : 7'd0;
    assign room = max_stack(ci) - cc;

    always_ff @(posedge clk) begin
        if (reset) begin
            for (int s = 0; s < 45; s++) begin
                items[s] <= I_NONE;
                counts[s] <= 0;
            end
            held_item <= I_NONE;
            held_count <= 0;
            cur_row <= 3;
            cur_col <= 0;
        end else if (add_en && add_item != I_NONE && add_count != 0) begin
            if (add_slot >= 0) begin
                items[add_slot] <= add_item;
                counts[add_slot] <= counts[add_slot] + add_count;
            end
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
        end else if (ui_close) begin
            if (held_item != I_NONE) begin
                if (stash_slot >= 0) begin
                    items[stash_slot] <= held_item;
                    counts[stash_slot] <= counts[stash_slot] + held_count;
                end
                held_item <= I_NONE;
                held_count <= 0;
            end
        end else if (ui_move) begin
            case (ui_dir)
                2'd0: if (cur_row != 0 && !(cur_row == 3 && cur_col > 8) &&
                          !(cur_col == 12)) cur_row <= cur_row - 1'b1;
                2'd1: if (cur_row == 2 && cur_col <= 8) cur_row <= 3;
                      else if (cur_row < 2 && cur_col != 12) cur_row <= cur_row + 1'b1;
                2'd2: if (cur_col == 12) cur_col <= 11;
                      else if (cur_col != 0) cur_col <= cur_col - 1'b1;
                default: if (cur_row == 3) begin
                          if (cur_col < 8) cur_col <= cur_col + 1'b1;
                      end else if (cur_col < 11) cur_col <= cur_col + 1'b1;
                      else if (cur_col == 11) begin
                          cur_col <= 12;
                          cur_row <= 1;
                      end
            endcase
        end else if (ui_click) begin
            if (cs == 45) begin
                // take the crafting result
                if (craft_item != I_NONE &&
                    (held_item == I_NONE ||
                     (held_item == craft_item &&
                      int'(held_count) + int'(craft_count) <= int'(max_stack(craft_item))))) begin
                    held_item <= craft_item;
                    held_count <= held_count + craft_count;
                    for (int i = 36; i < 45; i++) begin
                        if (items[i] != I_NONE) begin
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
            end else if (ci == held_item && room != 0) begin   // merge
                if (held_count <= room) begin
                    counts[cs] <= cc + held_count;
                    held_item <= I_NONE;
                    held_count <= 0;
                end else begin
                    counts[cs] <= max_stack(ci);
                    held_count <= held_count - room;
                end
            end else begin                           // swap
                items[cs] <= held_item;
                counts[cs] <= held_count;
                held_item <= ci;
                held_count <= cc;
            end
        end
    end
endmodule
