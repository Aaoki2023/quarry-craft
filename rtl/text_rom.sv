// Generated screen text. Each line is 40 characters, first character
// in the top byte.
package text_rom;
    localparam int HELP_LINES = 20;
    function automatic logic [319:0] help_line(input logic [4:0] i);
        case (i)
            5'd0: return "              HOW TO PLAY               ";
            5'd1: return "A / D   WALK         W   JUMP           ";
            5'd2: return "S       SNEAK, AIM DOWN-FRONT           ";
            5'd3: return "SPACE   HOLD: MINE   TAP: PLACE / HIT   ";
            5'd4: return "1 - 9   HOTBAR       H   THIS HELP      ";
            5'd5: return "E       INVENTORY, 2X2 CRAFTING         ";
            5'd6: return "E BY A CRAFTING TABLE: 3X3 GRID         ";
            5'd7: return "E BY A FURNACE: SMELTING                ";
            5'd8: return "S ON GRAY: CAVES   W UNDER GRAY: UP     ";
            5'd9: return "INVENTORY: WASD MOVE, SPACE TAKE/PUT    ";
            5'd10: return "RECIPES (M = PLANKS COBBLE IRON GOLD)   ";
            5'd11: return " LOG = 4 PLANKS   2 PLANKS UP = 4 STICKS";
            5'd12: return " 2X2 PLANKS = CRAFTING TABLE            ";
            5'd13: return " 8 COBBLESTONE IN A RING = FURNACE      ";
            5'd14: return " PICK MMM/.S./.S.   AXE MM./MS./.S.     ";
            5'd15: return " SHOVEL M/S/S       SWORD M/M/S         ";
            5'd16: return "SMELT ORE: INGOTS   SAND: GLASS         ";
            5'd17: return "FUEL: COAL, CHARCOAL, WOOD, STICKS      ";
            5'd18: return "HEARTS: FALLS/MOBS HURT, REST TO HEAL   ";
            5'd19: return "      PRESS H OR SPACE TO GO BACK       ";
            default: return "                                        ";
        endcase
    endfunction
endpackage
