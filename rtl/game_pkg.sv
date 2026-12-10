// Shared constants, IDs and pure functions for Quarry Craft.
package game_pkg;
    // ---------------------------------------------------------------
    // World geometry. Two levels (0 surface, 1 caves), each 400 x 27
    // tiles of 16 x 16 pixels. The visible window is 40 x 27 tiles
    // (640 x 432 pixels); the bottom 48 lines hold the hotbar.
    // Tile RAM address = {level, tx[8:0], ty[4:0]}.
    // ---------------------------------------------------------------
    localparam int WORLD_W = 400;
    localparam int LEVEL_H = 27;
    localparam int VIEW_W = 640;
    localparam int VIEW_H = 432;
    localparam int CAM_MAX = WORLD_W*16 - VIEW_W;   // 5760
    localparam int PLAYER_W = 12, PLAYER_H = 28;
    localparam int SPAWN_COL = 200;
    localparam int NUM_CAVES = 8;
    localparam int CAVE_LAND_ROW = 12;   // solid floor row under the cave landing
    localparam int CAVE_PASS_ROW = 9;    // passage tiles in the cave ceiling

    typedef logic [14:0] addr_t;
    typedef logic [4:0] tile_t;
    typedef logic [5:0] item_t;

    // Tile IDs
    localparam tile_t T_AIR = 0, T_GRASS = 1, T_DIRT = 2, T_SAND = 3,
        T_GRAVEL = 4, T_STONE = 5, T_IRON = 6, T_GOLD = 7, T_BEDROCK = 8,
        T_OAK_LOG = 9, T_BIRCH_LOG = 10, T_SPRUCE_LOG = 11,
        T_OAK_PLANK = 12, T_BIRCH_PLANK = 13, T_SPRUCE_PLANK = 14,
        T_OAK_LEAVES = 15, T_SPRUCE_LEAVES = 16, T_PASSAGE = 17,
        T_OAK_TREE = 18, T_BIRCH_TREE = 19, T_SPRUCE_TREE = 20,
        T_BIRCH_LEAVES = 21;

    // Item IDs. Block items share the tile number.
    localparam item_t I_NONE = 0, I_STICK = 32,
        I_WOOD_PICK = 33, I_STONE_PICK = 34, I_IRON_PICK = 35,
        I_WOOD_AXE = 36, I_STONE_AXE = 37, I_IRON_AXE = 38,
        I_WOOD_SHOVEL = 39, I_STONE_SHOVEL = 40, I_IRON_SHOVEL = 41,
        I_WOOD_SWORD = 42, I_STONE_SWORD = 43, I_IRON_SWORD = 44;

    typedef enum logic [2:0] {M_BOOT, M_GEN, M_TITLE, M_PLAY, M_INV, M_HELP} mode_t;

    // Frame inputs, after keyboard and board-button merge.
    typedef struct packed {
        logic left, right, down, jump_held;   // held levels
        logic face_right;                     // last pressed of A / D
        logic jump, down_press, use_press;    // fresh presses
        logic use_held;
        logic inv, help;                      // fresh presses of E / H
        logic nav_up, nav_down, nav_left, nav_right; // fresh W S A D
        logic esc;
        logic [3:0] digit;                    // 1-9 fresh press, 0 none
    } controls_t;

    // Snapshot published to the renderer once per frame.
    typedef struct packed {
        mode_t mode;
        logic help_from_title;
        logic gen_done;
        logic level;
        logic [12:0] x;          // player left, world pixels
        logic [8:0] y;           // player top, level pixels
        logic [12:0] cam_x;
        logic face_right, walking, sneak;
        logic [2:0] anim;
        logic signed [9:0] target_x;
        logic signed [5:0] target_y;
        logic target_valid, target_legal;
        logic [1:0] crack;       // mining progress stage 0-3
        logic [3:0] selected;    // hotbar slot 0-8
    } scene_t;

    function automatic addr_t tile_addr(input logic level, input int tx, input int ty);
        return {level, 9'(tx), 5'(ty)};
    endfunction

    function automatic logic in_world(input int tx, input int ty);
        return tx >= 0 && tx < WORLD_W && ty >= 0 && ty < LEVEL_H;
    endfunction

    function automatic logic is_tree(input tile_t t);
        return t == T_OAK_TREE || t == T_BIRCH_TREE || t == T_SPRUCE_TREE;
    endfunction

    function automatic logic is_leaves(input tile_t t);
        return t == T_OAK_LEAVES || t == T_SPRUCE_LEAVES || t == T_BIRCH_LEAVES;
    endfunction

    // Natural trees are background: the player walks through them.
    function automatic logic is_solid(input tile_t t);
        return !(t == T_AIR || is_tree(t) || is_leaves(t));
    endfunction

    function automatic item_t drop_item(input tile_t t);
        case (t)
            T_GRASS, T_DIRT: return 6'(T_DIRT);
            T_SAND, T_GRAVEL, T_STONE, T_IRON, T_GOLD,
            T_OAK_LOG, T_BIRCH_LOG, T_SPRUCE_LOG,
            T_OAK_PLANK, T_BIRCH_PLANK, T_SPRUCE_PLANK: return 6'(t);
            T_OAK_TREE: return 6'(T_OAK_LOG);
            T_BIRCH_TREE: return 6'(T_BIRCH_LOG);
            T_SPRUCE_TREE: return 6'(T_SPRUCE_LOG);
            default: return I_NONE;
        endcase
    endfunction

    function automatic logic is_block_item(input item_t i);
        return i >= 2 && i <= 14 && i != 8;
    endfunction

    function automatic logic is_tool(input item_t i);
        return i >= I_WOOD_PICK && i <= I_IRON_SWORD;
    endfunction

    function automatic logic [6:0] max_stack(input item_t i);
        return is_tool(i) ? 7'd1 : 7'd64;
    endfunction

    // Tool kind: 0 pickaxe, 1 axe, 2 shovel, 3 sword. Tier: 0 wood, 1 stone, 2 iron.
    function automatic logic [1:0] tool_kind(input item_t i);
        case (i)
            I_WOOD_AXE, I_STONE_AXE, I_IRON_AXE: return 2'd1;
            I_WOOD_SHOVEL, I_STONE_SHOVEL, I_IRON_SHOVEL: return 2'd2;
            I_WOOD_SWORD, I_STONE_SWORD, I_IRON_SWORD: return 2'd3;
            default: return 2'd0;
        endcase
    endfunction

    function automatic logic [1:0] tool_tier(input item_t i);
        case (i)
            I_STONE_PICK, I_STONE_AXE, I_STONE_SHOVEL, I_STONE_SWORD: return 2'd1;
            I_IRON_PICK, I_IRON_AXE, I_IRON_SHOVEL, I_IRON_SWORD: return 2'd2;
            default: return 2'd0;
        endcase
    endfunction

    // Frames of held SPACE needed to break tile t with item held; 0 = cannot.
    function automatic logic [5:0] mine_frames(input tile_t t, input item_t held);
        logic tool;
        logic [1:0] kind, tier;
        tool = is_tool(held);
        kind = tool_kind(held);
        tier = tool_tier(held);
        case (t)
            T_OAK_LEAVES, T_SPRUCE_LEAVES, T_BIRCH_LEAVES: return 6'd3;
            T_GRASS, T_DIRT, T_SAND, T_GRAVEL:
                if (tool && kind == 2) return tier == 0 ? 6'd8 : (tier == 1 ? 6'd6 : 6'd4);
                else return 6'd14;
            T_OAK_LOG, T_BIRCH_LOG, T_SPRUCE_LOG, T_OAK_TREE, T_BIRCH_TREE,
            T_SPRUCE_TREE, T_OAK_PLANK, T_BIRCH_PLANK, T_SPRUCE_PLANK:
                if (tool && kind == 1) return tier == 0 ? 6'd10 : (tier == 1 ? 6'd7 : 6'd5);
                else return 6'd20;
            T_STONE:
                if (tool && kind == 0) return tier == 0 ? 6'd16 : (tier == 1 ? 6'd11 : 6'd7);
                else return 6'd0;
            T_IRON:
                if (tool && kind == 0 && tier != 0) return tier == 1 ? 6'd14 : 6'd9;
                else return 6'd0;
            T_GOLD:
                if (tool && kind == 0 && tier == 2) return 6'd10;
                else return 6'd0;
            default: return 6'd0;
        endcase
    endfunction

    function automatic logic overlaps(input int ax, ay, aw, ah, bx, by, bw, bh);
        return ax < bx+bw && ax+aw > bx && ay < by+bh && ay+ah > by;
    endfunction
endpackage
