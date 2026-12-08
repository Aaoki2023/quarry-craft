module level_seed (
    input logic [10:0] addr,
    output game_pkg::tile_t tile
);
    import game_pkg::*;
    wire [10:0] column = addr % MAP_WIDTH;
    always_comb begin
        tile = AIR;
        if (column == 0 || column == 39 ||
            (addr >= 960 && (column < 17 || column > 22)))
            tile = STONE;
        else if (addr >= 927 && addr <= 934)
            tile = DIRT;
    end
endmodule
