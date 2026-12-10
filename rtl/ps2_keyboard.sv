// PS/2 keyboard receiver and scan-code set 2 decoder.
// Receive only: the FPGA never drives PS2_CLK or PS2_DAT.
// Outputs one held level per game key. Arrow keys alias W A S D.
module ps2_keyboard #(
    parameter int FILTER_CYCLES = 16,      // clock-line glitch filter
    parameter int TIMEOUT_CYCLES = 50000   // 2 ms at 25 MHz: resync a broken frame
) (
    input logic clk, reset,
    input logic ps2_clk, ps2_dat,
    output logic [16:0] keys,   // see input_adapter for the bit order
    output logic [7:0] last_byte,
    output logic byte_strobe,
    output logic frame_error
);
    // -------- synchronize and filter
    (* altera_attribute = "-name SYNCHRONIZER_IDENTIFICATION FORCED_IF_ASYNCHRONOUS" *)
    logic [1:0] clk_sync, dat_sync;
    logic clk_level, clk_prev;
    logic [$clog2(FILTER_CYCLES+1)-1:0] clk_count;
    logic [$clog2(TIMEOUT_CYCLES+1)-1:0] idle_count;
    logic [3:0] bit_index;
    logic [9:0] shift;   // data[7:0], parity, stop (start checked on entry)
    logic fall;

    always_ff @(posedge clk) begin
        if (reset) begin
            clk_sync <= 2'b11;
            dat_sync <= 2'b11;
            clk_level <= 1;
            clk_prev <= 1;
            clk_count <= 0;
        end else begin
            clk_sync <= {clk_sync[0], ps2_clk};
            dat_sync <= {dat_sync[0], ps2_dat};
            if (clk_sync[1] == clk_level)
                clk_count <= 0;
            else if (clk_count == FILTER_CYCLES[$bits(clk_count)-1:0]) begin
                clk_level <= clk_sync[1];
                clk_count <= 0;
            end else
                clk_count <= clk_count + 1'b1;
            clk_prev <= clk_level;
        end
    end
    assign fall = clk_prev && !clk_level;

    // -------- frame receiver
    logic [7:0] rx_byte;
    logic rx_valid;
    always_ff @(posedge clk) begin
        rx_valid <= 0;
        if (reset) begin
            bit_index <= 0;
            shift <= 0;
            idle_count <= 0;
            frame_error <= 0;
            rx_byte <= 0;
        end else begin
            if (fall) idle_count <= 0;
            else if (idle_count != TIMEOUT_CYCLES[$bits(idle_count)-1:0])
                idle_count <= idle_count + 1'b1;
            if (idle_count == TIMEOUT_CYCLES[$bits(idle_count)-1:0] && bit_index != 0)
                bit_index <= 0;
            if (fall) begin
                if (bit_index == 0) begin
                    if (!dat_sync[1]) bit_index <= 1;    // start bit
                end else begin
                    shift <= {dat_sync[1], shift[9:1]};
                    if (bit_index == 10) begin
                        bit_index <= 0;
                        // shift now holds data, parity, stop after this edge
                        if (dat_sync[1] && (^{shift[9:1]}) == 1'b1) begin
                            rx_byte <= shift[8:1];
                            rx_valid <= 1;
                        end else
                            frame_error <= 1;
                    end else
                        bit_index <= bit_index + 1'b1;
                end
            end
        end
    end

    // -------- scan-code decoder
    logic got_break, got_ext;
    logic [4:0] key_id;
    logic key_known;

    always_comb begin
        key_known = 1;
        key_id = 0;
        if (got_ext) begin
            case (rx_byte)
                8'h6B: key_id = 0;   // left arrow
                8'h74: key_id = 1;   // right arrow
                8'h75: key_id = 2;   // up arrow
                8'h72: key_id = 3;   // down arrow
                default: key_known = 0;
            endcase
        end else begin
            case (rx_byte)
                8'h1C: key_id = 0;   // A
                8'h23: key_id = 1;   // D
                8'h1D: key_id = 2;   // W
                8'h1B: key_id = 3;   // S
                8'h29: key_id = 4;   // SPACE
                8'h24: key_id = 5;   // E
                8'h33: key_id = 6;   // H
                8'h76: key_id = 7;   // ESC
                8'h16: key_id = 8;   // 1
                8'h1E: key_id = 9;   // 2
                8'h26: key_id = 10;  // 3
                8'h25: key_id = 11;  // 4
                8'h2E: key_id = 12;  // 5
                8'h36: key_id = 13;  // 6
                8'h3D: key_id = 14;  // 7
                8'h3E: key_id = 15;  // 8
                8'h46: key_id = 16;  // 9
                default: key_known = 0;
            endcase
        end
    end

    always_ff @(posedge clk) begin
        byte_strobe <= rx_valid;
        if (reset) begin
            got_break <= 0;
            got_ext <= 0;
            keys <= 0;
            last_byte <= 0;
        end else if (rx_valid) begin
            last_byte <= rx_byte;
            if (rx_byte == 8'hF0)
                got_break <= 1;
            else if (rx_byte == 8'hE0)
                got_ext <= 1;
            else begin
                got_break <= 0;
                got_ext <= 0;
                if (rx_byte == 8'hAA && !got_break && !got_ext)
                    keys <= 0;               // self-test passed (hot plug)
                else if (key_known)
                    keys[key_id] <= !got_break;
            end
        end
    end
endmodule
