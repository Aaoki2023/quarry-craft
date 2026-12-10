// Generated screen text. Each line is 40 characters, first character
// in the top byte.
package text_rom;
    localparam int HELP_LINES = 20;
    function automatic logic [319:0] help_line(input logic [4:0] i);
        case (i)
            5'd0: return "              HOW TO PLAY               ";
            5'd1: return "                                        ";
            5'd2: return "A / D        WALK LEFT / RIGHT          ";
            5'd3: return "W            JUMP                       ";
            5'd4: return "S            SNEAK, AIM DOWN-FRONT      ";
            5'd5: return "SPACE        HOLD: MINE    TAP: PLACE   ";
            5'd6: return "1 - 9        PICK A HOTBAR SLOT         ";
            5'd7: return "E            INVENTORY AND CRAFTING     ";
            5'd8: return "H            SHOW / HIDE THIS HELP      ";
            5'd9: return "S ON GRAY    GO DOWN INTO THE CAVES     ";
            5'd10: return "W UNDER GRAY CLIMB BACK OUT             ";
            5'd11: return "                                        ";
            5'd12: return "INVENTORY  WASD MOVE, SPACE TAKE/PUT    ";
            5'd13: return "                                        ";
            5'd14: return "RECIPES  (M = PLANKS, STONE, IRON ORE)  ";
            5'd15: return " LOG = 4 PLANKS  2 PLANKS UP = 4 STICKS ";
            5'd16: return " PICKAXE  MMM/.S./.S.  AXE  MM./MS./.S. ";
            5'd17: return " SHOVEL   M/S/S        SWORD  M/M/S     ";
            5'd18: return "                                        ";
            5'd19: return "      PRESS H OR SPACE TO GO BACK       ";
            default: return "                                        ";
        endcase
    endfunction
endpackage
