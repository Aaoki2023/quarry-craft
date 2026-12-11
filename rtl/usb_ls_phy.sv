// USB low-speed (1.5 Mbit/s) line driver and receiver, no PHY chip.
// Runs on one clock with a 12 MHz enable (8 ticks per bit).
//
// Low-speed line states (the keyboard pulls D- up):
//   J = D+ 0, D- 1 (idle)    K = D+ 1, D- 0    SE0 = both 0
// Bits are NRZI coded (0 = change state, 1 = keep state), LSB first, with a
// 0 stuffed after six 1s. Every packet starts with SYNC (KJKJKJKK) and ends
// with two bit times of SE0 then one bit of J.
module usb_ls_phy (
    input logic clk, reset, tick,
    // pins
    input logic dp_in, dm_in,
    output logic dp_out, dm_out, oe,
    // transmit: byte 0 is the PID
    input logic tx_start,
    input logic [3:0] tx_len,              // bytes after SYNC, 0 = EOP only (keep-alive)
    input logic [11:0][7:0] tx_data,
    input logic bus_reset,                 // drive SE0 while high
    output logic tx_busy,
    // receive
    output logic rx_done,                  // one-clock pulse at end of packet
    output logic rx_busy,                  // a packet is arriving
    output logic [3:0] rx_len,
    output logic [11:0][7:0] rx_data,
    output logic [1:0] line                // synchronized {D+, D-}
);
    localparam logic [1:0] J = 2'b01, K = 2'b10, SE0 = 2'b00;

    // ---------------- input synchronizer
    (* altera_attribute = "-name SYNCHRONIZER_IDENTIFICATION FORCED_IF_ASYNCHRONOUS" *)
    logic [1:0] meta, synced;
    always_ff @(posedge clk) begin
        meta <= {dp_in, dm_in};
        synced <= meta;
    end
    assign line = synced;

    // ---------------- transmitter
    typedef enum logic [1:0] {T_IDLE, T_BITS, T_SE0, T_J} tstate_t;
    tstate_t tstate;
    logic [2:0] tphase;            // tick within the bit
    logic [6:0] bit_idx;           // 0-7 SYNC, then data bits
    logic [6:0] bit_total;
    logic [11:0][7:0] tbuf;
    logic [95:0] tflat;
    assign tflat = tbuf;
    logic [2:0] ones;
    logic tlevel;                  // 1 = J, 0 = K
    logic se0_bit;
    logic data_bit;
    logic bit_end;

    assign bit_end = tick && tphase == 3'd7;
    assign tx_busy = tstate != T_IDLE || tx_start;
    always_comb begin
        if (bit_idx < 8) data_bit = bit_idx == 7;   // SYNC = 0000_0001
        else data_bit = tflat[bit_idx - 7'd8];
    end

    always_ff @(posedge clk) begin
        if (reset) begin
            tstate <= T_IDLE;
            oe <= 0;
            dp_out <= 0;
            dm_out <= 0;
        end else if (bus_reset) begin
            tstate <= T_IDLE;
            oe <= 1;
            {dp_out, dm_out} <= SE0;
        end else begin
            if (tick) tphase <= tphase + 1'b1;
            case (tstate)
                T_IDLE: begin
                    oe <= 0;
                    if (tx_start) begin
                        tbuf <= tx_data;
                        tphase <= 0;
                        ones <= 0;
                        bit_idx <= 0;
                        bit_total <= 7'd8 + {tx_len, 3'b000};
                        tlevel <= 1;
                        se0_bit <= 0;
                        tstate <= tx_len == 0 ? T_SE0 : T_BITS;
                        oe <= 1;
                        if (tx_len == 0) {dp_out, dm_out} <= SE0;
                        else {dp_out, dm_out} <= K;     // first SYNC bit is 0: J -> K
                        if (tx_len != 0) begin
                            tlevel <= 0;
                            bit_idx <= 1;
                        end
                    end
                end
                T_BITS: if (bit_end) begin
                    // the bit that just ended set ones; choose the next one
                    if (ones == 6) begin
                        // stuffed 0
                        ones <= 0;
                        tlevel <= !tlevel;
                        {dp_out, dm_out} <= !tlevel ? J : K;
                    end else if (bit_idx == bit_total) begin
                        tstate <= T_SE0;
                        se0_bit <= 0;
                        {dp_out, dm_out} <= SE0;
                    end else begin
                        bit_idx <= bit_idx + 1'b1;
                        if (data_bit) begin
                            ones <= ones + 1'b1;
                        end else begin
                            ones <= 0;
                            tlevel <= !tlevel;
                            {dp_out, dm_out} <= !tlevel ? J : K;
                        end
                    end
                end
                T_SE0: if (bit_end) begin
                    if (se0_bit) begin
                        tstate <= T_J;
                        {dp_out, dm_out} <= J;
                    end else
                        se0_bit <= 1;
                end
                T_J: if (bit_end) begin
                    tstate <= T_IDLE;
                    oe <= 0;
                end
                default: tstate <= T_IDLE;
            endcase
        end
    end

    // ---------------- receiver
    typedef enum logic [1:0] {R_IDLE, R_SYNC, R_DATA, R_EOP} rstate_t;
    rstate_t rstate;
    logic [1:0] last;              // line at the previous tick
    logic [1:0] prev;              // line at the previous bit sample
    logic [2:0] rphase;
    logic [2:0] rones;
    logic [2:0] rbits;
    logic [7:0] shift;
    logic [3:0] rcount;
    logic [7:0] rtimeout;
    logic sample, rbit;

    assign sample = tick && rphase == 3'd3;
    assign rx_busy = rstate == R_SYNC || rstate == R_DATA;
    assign rbit = synced == prev;

    always_ff @(posedge clk) begin
        rx_done <= 0;
        if (reset || oe) begin
            rstate <= R_IDLE;
            last <= J;
            rphase <= 0;
        end else if (tick) begin
            last <= synced;
            // re-lock to every edge; sample in the middle of the bit
            rphase <= synced != last ? 3'd0 : rphase + 1'b1;
            case (rstate)
                R_IDLE: if (synced == K) begin
                    rstate <= R_SYNC;
                    prev <= J;
                    rphase <= 0;
                end
                R_SYNC: if (sample) begin
                    prev <= synced;
                    if (synced == SE0 || synced == 2'b11) rstate <= R_EOP;
                    else if (rbit) begin
                        // KK ends SYNC
                        rstate <= R_DATA;
                        rones <= 1;
                        rbits <= 0;
                        rcount <= 0;
                    end
                end
                R_DATA: if (sample) begin
                    prev <= synced;
                    if (synced == SE0) begin
                        rx_len <= rcount;
                        rx_done <= 1;
                        rstate <= R_EOP;
                        rtimeout <= 0;
                    end else if (rones == 6) begin
                        rones <= 0;                   // drop the stuffed 0
                    end else begin
                        rones <= rbit ? rones + 1'b1 : 3'd0;
                        shift <= {rbit, shift[7:1]};
                        rbits <= rbits + 1'b1;
                        if (rbits == 7 && rcount != 12) begin
                            rx_data[rcount] <= {rbit, shift[7:1]};
                            rcount <= rcount + 1'b1;
                        end
                    end
                end
                R_EOP: begin
                    rtimeout <= rtimeout + 1'b1;
                    if (synced == J || rtimeout == 8'hFF) rstate <= R_IDLE;
                end
                default: rstate <= R_IDLE;
            endcase
        end
    end
endmodule
