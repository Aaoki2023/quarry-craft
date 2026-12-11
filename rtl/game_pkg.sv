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
        T_BIRCH_LEAVES = 21, T_COBBLE = 22, T_COAL = 23, T_TABLE = 24,
        T_FURNACE = 25, T_GLASS = 26;

    // Item IDs. Block items share the tile number (2-7, 9-14, 22, 24-26).
    // Tools are 37 + kind*4 + tier (kind 0 pickaxe, 1 axe, 2 shovel, 3 sword;
    // tier 0 wood, 1 stone, 2 iron, 3 gold). 59-63 are mob drops.
    localparam item_t I_NONE = 0, I_STICK = 32, I_COAL = 33, I_CHARCOAL = 34,
        I_IRON_INGOT = 35, I_GOLD_INGOT = 36,
        I_WOOD_PICK = 37, I_STONE_PICK = 38, I_IRON_PICK = 39, I_GOLD_PICK = 40,
        I_WOOD_AXE = 41, I_STONE_AXE = 42, I_IRON_AXE = 43, I_GOLD_AXE = 44,
        I_WOOD_SHOVEL = 45, I_STONE_SHOVEL = 46, I_IRON_SHOVEL = 47, I_GOLD_SHOVEL = 48,
        I_WOOD_SWORD = 49, I_STONE_SWORD = 50, I_IRON_SWORD = 51, I_GOLD_SWORD = 52,
        I_GUNPOWDER = 59, I_ROTTEN_FLESH = 60, I_BONE = 61, I_ARROW = 62, I_STRING = 63;

    typedef enum logic [2:0] {M_BOOT, M_GEN, M_TITLE, M_PLAY, M_INV, M_HELP, M_FURN, M_DEAD} mode_t;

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
        logic [4:0] health;      // half-hearts, 0-20
        logic hurt_flash;        // player drawn red for a moment after damage
        logic at_table;          // inventory open next to a crafting table (3x3 grid)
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

    function automatic logic is_block_item(input item_t i);
        return (i >= 2 && i <= 14 && i != 8) || i == 22 || (i >= 24 && i <= 26);
    endfunction

    function automatic logic is_tool(input item_t i);
        return i >= I_WOOD_PICK && i <= I_GOLD_SWORD;
    endfunction

    // Tool kind: 0 pickaxe, 1 axe, 2 shovel, 3 sword. Tier: 0 wood, 1 stone, 2 iron, 3 gold.
    function automatic logic [1:0] tool_kind(input item_t i);
        logic [5:0] k;
        k = i - I_WOOD_PICK;
        return k[3:2];
    endfunction

    function automatic logic [1:0] tool_tier(input item_t i);
        logic [5:0] k;
        k = i - I_WOOD_PICK;
        return k[1:0];
    endfunction

    // Durability of a new tool. A tool slot's count holds its remaining uses.
    function automatic logic [7:0] max_durability(input logic [1:0] tier);
        case (tier)
            2'd0: return 8'd59;
            2'd1: return 8'd131;
            2'd2: return 8'd250;
            default: return 8'd32;
        endcase
    endfunction

    function automatic logic [7:0] max_stack(input item_t i);
        return is_tool(i) ? 8'd1 : 8'd64;
    endfunction

    // Minecraft (pre-1.9) melee damage in half-hearts.
    function automatic logic [3:0] attack_damage_of(input item_t i);
        logic [1:0] t;
        logic [3:0] base;
        if (!is_tool(i)) return 4'd1;
        t = tool_tier(i);
        case (tool_kind(i))
            2'd3: base = 4'd4;    // sword: wood 4, stone 5, iron 6, gold 4
            2'd1: base = 4'd3;    // axe:   3 4 5 3
            2'd0: base = 4'd2;    // pick:  2 3 4 2
            default: base = 4'd1; // shovel 1 2 3 1
        endcase
        return t == 3 ? base : base + 4'(t);
    endfunction

    // What a broken block drops when it can be harvested.
    function automatic item_t drop_item(input tile_t t);
        case (t)
            T_GRASS, T_DIRT: return 6'(T_DIRT);
            T_STONE: return 6'(T_COBBLE);
            T_COAL: return I_COAL;
            T_SAND, T_GRAVEL, T_IRON, T_GOLD, T_COBBLE, T_TABLE, T_FURNACE,
            T_OAK_LOG, T_BIRCH_LOG, T_SPRUCE_LOG,
            T_OAK_PLANK, T_BIRCH_PLANK, T_SPRUCE_PLANK: return 6'(t);
            T_OAK_TREE: return 6'(T_OAK_LOG);
            T_BIRCH_TREE: return 6'(T_BIRCH_LOG);
            T_SPRUCE_TREE: return 6'(T_SPRUCE_LOG);
            default: return I_NONE;     // glass and leaves drop nothing
        endcase
    endfunction

    // ---------------- mining (Minecraft rules, at 1.5 frames per game tick)
    // ticks = hardness*30/speed when the block can be harvested, else
    // hardness*100/speed. speed = 2/4/6/12 for the right wood/stone/iron/gold
    // tool, else 1. hardness_x10 below; base frames = hardness*45 or *150.
    function automatic logic [5:0] hardness10(input tile_t t);
        case (t)
            T_GLASS: return 6'd3;
            T_OAK_LEAVES, T_SPRUCE_LEAVES, T_BIRCH_LEAVES: return 6'd2;
            T_DIRT, T_SAND: return 6'd5;
            T_GRASS, T_GRAVEL: return 6'd6;
            T_STONE: return 6'd15;
            T_COBBLE, T_OAK_LOG, T_BIRCH_LOG, T_SPRUCE_LOG, T_OAK_TREE, T_BIRCH_TREE,
            T_SPRUCE_TREE, T_OAK_PLANK, T_BIRCH_PLANK, T_SPRUCE_PLANK: return 6'd20;
            T_TABLE: return 6'd25;
            T_COAL, T_IRON, T_GOLD: return 6'd30;
            T_FURNACE: return 6'd35;
            default: return 6'd0;      // air, bedrock, passage: unbreakable
        endcase
    endfunction

    // Tool kind that speeds up a block: 0 pick, 1 axe, 2 shovel, 3 none.
    function automatic logic [1:0] best_tool(input tile_t t);
        case (t)
            T_STONE, T_COBBLE, T_COAL, T_IRON, T_GOLD, T_FURNACE: return 2'd0;
            T_OAK_LOG, T_BIRCH_LOG, T_SPRUCE_LOG, T_OAK_TREE, T_BIRCH_TREE, T_SPRUCE_TREE,
            T_OAK_PLANK, T_BIRCH_PLANK, T_SPRUCE_PLANK, T_TABLE: return 2'd1;
            T_GRASS, T_DIRT, T_SAND, T_GRAVEL: return 2'd2;
            default: return 2'd3;
        endcase
    endfunction

    // Harvest level of a held item (gold counts as wood). -1 = not a pickaxe.
    function automatic logic can_harvest(input tile_t t, input item_t held);
        logic pick;
        logic [1:0] lvl;
        pick = is_tool(held) && tool_kind(held) == 0;
        lvl = tool_tier(held) == 3 ? 2'd0 : tool_tier(held);
        case (t)
            T_STONE, T_COBBLE, T_COAL, T_FURNACE: return pick;
            T_IRON: return pick && lvl >= 1;
            T_GOLD: return pick && lvl >= 2;
            default: return 1'b1;
        endcase
    endfunction

    // Frames of held SPACE needed to break tile t; 0 = cannot be broken.
    function automatic logic [9:0] mine_frames(input tile_t t, input item_t held);
        logic [5:0] h;
        logic [10:0] base, q;
        logic fast;
        h = hardness10(t);
        if (h == 0) return 10'd0;
        base = can_harvest(t, held) ? 11'((int'(h) * 9 + 1) / 2) : 11'(int'(h) * 15);
        fast = is_tool(held) && tool_kind(held) == best_tool(t) && best_tool(t) != 3;
        if (!fast) q = base;
        else case (tool_tier(held))
            2'd0: q = base >> 1;                          // /2
            2'd1: q = base >> 2;                          // /4
            2'd2: q = 11'(((base >> 1) * 683) >> 11);     // /6
            default: q = 11'(((base >> 2) * 683) >> 11);  // /12
        endcase
        if (q == 0) q = 1;
        return q[9:0];
    endfunction

    // ---------------- furnace
    function automatic item_t smelt_result(input item_t i);
        case (i)
            6'(T_IRON): return I_IRON_INGOT;
            6'(T_GOLD): return I_GOLD_INGOT;
            6'(T_SAND): return 6'(T_GLASS);
            6'(T_COBBLE): return 6'(T_STONE);
            6'(T_OAK_LOG), 6'(T_BIRCH_LOG), 6'(T_SPRUCE_LOG): return I_CHARCOAL;
            default: return I_NONE;
        endcase
    endfunction

    localparam int COOK_FRAMES = 256;   // 4.3 s per item

    // Burn time in frames (Minecraft ratios: coal 8 items, wood 1.5, stick 0.5).
    function automatic logic [11:0] fuel_frames(input item_t i);
        case (i)
            I_COAL, I_CHARCOAL: return 12'd2048;
            6'(T_OAK_LOG), 6'(T_BIRCH_LOG), 6'(T_SPRUCE_LOG),
            6'(T_OAK_PLANK), 6'(T_BIRCH_PLANK), 6'(T_SPRUCE_PLANK), 6'(T_TABLE): return 12'd384;
            I_STICK: return 12'd128;
            default: return 12'd0;
        endcase
    endfunction

    function automatic logic overlaps(input int ax, ay, aw, ah, bx, by, bw, bh);
        return ax < bx+bw && ax+aw > bx && ay < by+bh && ay+ah > by;
    endfunction
endpackage
