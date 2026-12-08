module tile_ram (
    input logic clk,
    input logic render_read,
    input logic [10:0] render_addr,
    output game_pkg::tile_t render_tile,
    input logic game_read, game_write,
    input logic [10:0] game_addr,
    input game_pkg::tile_t write_tile,
    output game_pkg::tile_t game_tile
);
    import game_pkg::*;
    (* ramstyle = "M10K, no_rw_check" *) tile_t cells [0:MAP_SIZE-1];

    always @(posedge clk) begin
        if (render_read)
            render_tile <= cells[render_addr];
    end

    always @(posedge clk) begin
        if (game_write)
            cells[game_addr] <= write_tile;
        else if (game_read)
            game_tile <= cells[game_addr];
    end
endmodule
