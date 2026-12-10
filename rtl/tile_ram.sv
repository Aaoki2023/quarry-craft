// 32K x 5-bit tile store: {level, column[8:0], row[4:0]}.
// Port A: renderer read. Port B: one game/generator read or write per clock.
module tile_ram (
    input logic clk,
    input logic render_read,
    input game_pkg::addr_t render_addr,
    output game_pkg::tile_t render_tile,
    input logic game_read, game_write,
    input game_pkg::addr_t game_addr,
    input game_pkg::tile_t write_tile,
    output game_pkg::tile_t game_tile
);
    import game_pkg::*;
    (* ramstyle = "M10K, no_rw_check" *) tile_t cells [0:32767];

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
