// Minimal USB low-speed host for one boot-protocol keyboard.
//
// Wait for attach (D- pulled up) -> 20 ms bus reset -> keep-alive EOP every
// 1 ms, then one transaction step per 1 ms frame:
//   GET_DESCRIPTOR(device, 8 bytes)   SETUP, IN data, OUT status   (address 0)
//   SET_ADDRESS(1)                    SETUP, IN status            (address 0)
//   SET_CONFIGURATION(1)              SETUP, IN status            (address 1)
//   SET_PROTOCOL(boot)                SETUP, IN status            (a stall is fine)
//   poll interrupt IN endpoint 1 every 4 ms for 8-byte boot reports
// A step that gets NAK or no answer is retried in the next frame; too many
// failures, or the keyboard being unplugged, restarts from the bus reset.
//
// Output: the same 17 key bits as ps2_keyboard (see input_adapter).
module usb_kbd_host #(
    parameter int CLK_HZ = 50_000_000,
    parameter int ATTACH_MS = 100,
    parameter int RESET_MS = 20,
    parameter int RECOVER_MS = 20
) (
    input logic clk, reset,
    input logic dp_in, dm_in,
    output logic dp_out, dm_out, oe,
    output logic [16:0] keys,
    output logic connected,       // enumeration finished, polling
    output logic report_strobe    // one pulse per keyboard report
);
    localparam int MS = CLK_HZ / 1000;
    localparam logic [3:0] PID_OUT = 4'b0001, PID_IN = 4'b1001, PID_SETUP = 4'b1101,
        PID_DATA0 = 4'b0011, PID_DATA1 = 4'b1011, PID_ACK = 4'b0010,
        PID_NAK = 4'b1010, PID_STALL = 4'b1110;

    // ---------------- 12 MHz enable from the fractional divider
    logic tick, beep_unused;
    usb_clock_divider #(.NUMERATOR(12_000_000 / 2_000_000), .DENOMINATOR(CLK_HZ / 2_000_000)) bit_clock (
        .clock(clk), .reset_switch(reset), .tick, .beep(beep_unused));

    // ---------------- PHY
    logic tx_start, tx_busy, bus_reset, rx_done, rx_busy;
    logic [3:0] tx_len, rx_len;
    logic [11:0][7:0] tx_data, rx_data;
    logic [1:0] line;
    usb_ls_phy phy (.clk, .reset, .tick, .dp_in, .dm_in, .dp_out, .dm_out, .oe,
        .tx_start, .tx_len, .tx_data, .bus_reset, .tx_busy,
        .rx_done, .rx_busy, .rx_len, .rx_data, .line);

    // ---------------- CRCs (inputs are constants per step, so these fold away)
    function automatic logic [15:0] token(input logic [3:0] pid, input logic [6:0] addr,
                                          input logic [3:0] ep);
        logic [10:0] d;
        logic [4:0] c;
        d = {ep, addr};
        c = 5'h1F;
        for (int i = 0; i < 11; i++)
            c = (c[4] ^ d[i]) ? ({c[3:0], 1'b0} ^ 5'h05) : {c[3:0], 1'b0};
        c = ~c;
        // the CRC goes out most significant bit first
        return {c[0], c[1], c[2], c[3], c[4], d};
    endfunction

    function automatic logic [15:0] crc16(input logic [63:0] b, input int n);
        logic [15:0] c;
        c = 16'hFFFF;
        for (int k = 0; k < 8; k++)
            if (k < n)
                for (int i = 0; i < 8; i++)
                    c = (c[0] ^ b[k*8 + i]) ? ((c >> 1) ^ 16'hA001) : (c >> 1);
        return ~c;
    endfunction

    function automatic logic [7:0] pid_byte(input logic [3:0] p);
        return {~p, p};
    endfunction

    // ---------------- step table
    typedef enum logic [1:0] {K_SETUP, K_IN, K_OUT, K_WAIT} kind_t;
    logic [3:0] step;
    kind_t kind;
    logic [6:0] addr;
    logic [3:0] ep;
    logic [7:0][7:0] setup;        // byte 0 = bmRequestType
    always_comb begin
        kind = K_SETUP;
        addr = 1;
        ep = 0;
        setup = '0;
        case (step)
            4'd0: begin addr = 0; setup = {8'h00, 8'h08, 8'h00, 8'h00, 8'h01, 8'h00, 8'h06, 8'h80}; end
            4'd1: begin addr = 0; kind = K_IN; end
            4'd2: begin addr = 0; kind = K_OUT; end
            4'd3: begin addr = 0; setup = {8'h00, 8'h00, 8'h00, 8'h00, 8'h00, 8'h01, 8'h05, 8'h00}; end
            4'd4: begin addr = 0; kind = K_IN; end
            4'd5: kind = K_WAIT;                       // address recovery time
            4'd6: setup = {8'h00, 8'h00, 8'h00, 8'h00, 8'h00, 8'h01, 8'h09, 8'h00};
            4'd7: kind = K_IN;
            4'd8: setup = {8'h00, 8'h00, 8'h00, 8'h00, 8'h00, 8'h00, 8'h0B, 8'h21};
            4'd9: kind = K_IN;
            default: begin kind = K_IN; ep = 1; end    // 10: keyboard reports
        endcase
    end

    logic [15:0] tok_setup, tok_in, tok_out, dcrc;
    assign tok_setup = token(PID_SETUP, addr, ep);
    assign tok_in = token(PID_IN, addr, ep);
    assign tok_out = token(PID_OUT, addr, ep);
    assign dcrc = crc16(setup, 8);

    // ---------------- sequencer
    typedef enum logic [3:0] {
        H_DETACHED, H_RESET, H_RECOVER, H_FRAME, H_KEEPALIVE, H_TOKEN,
        H_GAP, H_DATA, H_WAIT, H_ACK_GAP, H_SEND_ACK, H_DONE
    } hstate_t;
    hstate_t hs;
    logic [$clog2(MS+1)-1:0] ms_count;
    logic [7:0] ms_left;            // milliseconds remaining in timed states
    logic ms_tick;
    logic [9:0] wait_ticks;
    logic [7:0] fails;
    logic [3:0] wait_frames;
    logic [1:0] poll_div;
    logic [2:0] se0_frames;
    logic got_data;

    assign ms_tick = ms_count == MS-1;
    always_ff @(posedge clk) begin
        if (reset || ms_tick) ms_count <= 0;
        else ms_count <= ms_count + 1'b1;
    end

    // HID usage -> key bit
    function automatic logic [16:0] usage_bits(input logic [7:0] u);
        logic [16:0] k;
        k = 0;
        case (u)
            8'h04, 8'h50: k[0] = 1;   // A, left arrow
            8'h07, 8'h4F: k[1] = 1;   // D, right arrow
            8'h1A, 8'h52: k[2] = 1;   // W, up arrow
            8'h16, 8'h51: k[3] = 1;   // S, down arrow
            8'h2C: k[4] = 1;          // space
            8'h08: k[5] = 1;          // E
            8'h0B: k[6] = 1;          // H
            8'h29: k[7] = 1;          // escape
            8'h1E: k[8] = 1;   8'h1F: k[9] = 1;   8'h20: k[10] = 1;   // 1 2 3
            8'h21: k[11] = 1;  8'h22: k[12] = 1;  8'h23: k[13] = 1;   // 4 5 6
            8'h24: k[14] = 1;  8'h25: k[15] = 1;  8'h26: k[16] = 1;   // 7 8 9
            default: begin end
        endcase
        return k;
    endfunction

    logic [16:0] report_keys;
    always_comb begin
        report_keys = 0;
        for (int i = 3; i <= 8; i++)              // rx_data[0] is the PID, [3..8] are key slots
            if (i < rx_len) report_keys = report_keys | usage_bits(rx_data[i]);
    end

    logic rx_pid_ok;
    assign rx_pid_ok = rx_data[0][7:4] == ~rx_data[0][3:0];

    task automatic step_failed();
        if (fails == 8'd200) begin
            hs <= H_DETACHED;     // give up and start over
        end else begin
            fails <= fails + 1'b1;
            hs <= H_DONE;
        end
    endtask

    always_ff @(posedge clk) begin
        tx_start <= 0;
        report_strobe <= 0;
        if (reset) begin
            hs <= H_DETACHED;
            bus_reset <= 0;
            keys <= 0;
            connected <= 0;
            ms_left <= 8'(ATTACH_MS);
            step <= 0;
        end else begin
            case (hs)
                // keyboard plugged in: D- held high for ATTACH_MS
                H_DETACHED: begin
                    keys <= 0;
                    connected <= 0;
                    bus_reset <= 0;
                    step <= 0;
                    fails <= 0;
                    wait_frames <= 0;
                    poll_div <= 0;
                    se0_frames <= 0;
                    if (line != 2'b01) ms_left <= 8'(ATTACH_MS);
                    else if (ms_tick) begin
                        if (ms_left == 0) begin
                            hs <= H_RESET;
                            ms_left <= 8'(RESET_MS);
                        end else
                            ms_left <= ms_left - 1'b1;
                    end
                end
                H_RESET: begin
                    bus_reset <= 1;
                    if (ms_tick) begin
                        if (ms_left == 0) begin
                            bus_reset <= 0;
                            hs <= H_RECOVER;
                            ms_left <= 8'(RECOVER_MS);
                        end else
                            ms_left <= ms_left - 1'b1;
                    end
                end
                // keep-alives only, while the keyboard settles after reset
                H_RECOVER: if (ms_tick) begin
                    tx_len <= 0;
                    tx_start <= 1;
                    if (ms_left == 0) hs <= H_DONE;
                    else ms_left <= ms_left - 1'b1;
                end
                H_DONE: if (ms_tick) hs <= H_FRAME;
                // start of a 1 ms frame: keep-alive, then this frame's step
                H_FRAME: begin
                    // SE0 at an idle moment means the keyboard was unplugged
                    if (line == 2'b00) begin
                        if (se0_frames == 3) hs <= H_DETACHED;
                        else begin
                            se0_frames <= se0_frames + 1'b1;
                            hs <= H_DONE;
                        end
                    end else begin
                        se0_frames <= 0;
                        tx_len <= 0;
                        tx_start <= 1;
                        hs <= H_KEEPALIVE;
                    end
                end
                H_KEEPALIVE: if (!tx_busy && !tx_start) begin
                    if (kind == K_WAIT) begin
                        if (wait_frames == 10) begin
                            wait_frames <= 0;
                            step <= step + 1'b1;
                        end else
                            wait_frames <= wait_frames + 1'b1;
                        hs <= H_DONE;
                    end else if (step == 10 && poll_div != 0) begin
                        poll_div <= poll_div + 1'b1;
                        hs <= H_DONE;
                    end else begin
                        poll_div <= poll_div + 1'b1;
                        tx_len <= 3;
                        tx_data <= '0;
                        tx_data[0] <= pid_byte(kind == K_SETUP ? PID_SETUP :
                                               (kind == K_IN ? PID_IN : PID_OUT));
                        {tx_data[2], tx_data[1]} <= kind == K_SETUP ? tok_setup :
                                                    (kind == K_IN ? tok_in : tok_out);
                        tx_start <= 1;
                        hs <= H_TOKEN;
                    end
                end
                H_TOKEN: if (!tx_busy && !tx_start) begin
                    wait_ticks <= 0;
                    if (kind == K_IN) begin
                        hs <= H_WAIT;
                    end else
                        hs <= H_GAP;
                end
                // a few bit times between our token and our data packet
                H_GAP: begin
                    if (tick) wait_ticks <= wait_ticks + 1'b1;
                    if (wait_ticks == 32) begin
                        tx_data <= '0;
                        if (kind == K_SETUP) begin
                            tx_len <= 11;
                            tx_data[0] <= pid_byte(PID_DATA0);
                            for (int i = 0; i < 8; i++) tx_data[1 + i] <= setup[i];
                            tx_data[9] <= dcrc[7:0];
                            tx_data[10] <= dcrc[15:8];
                        end else begin
                            tx_len <= 3;                 // zero-length DATA1 status
                            tx_data[0] <= pid_byte(PID_DATA1);
                        end
                        tx_start <= 1;
                        hs <= H_DATA;
                    end
                end
                H_DATA: if (!tx_busy && !tx_start) begin
                    wait_ticks <= 0;
                    hs <= H_WAIT;
                end
                // the device starts answering within ~18 bit times; allow 40 (320 ticks)
                H_WAIT: begin
                    if (tick && wait_ticks != 10'h3FF) wait_ticks <= wait_ticks + 1'b1;
                    if (rx_done) begin
                        if (!rx_pid_ok) step_failed();
                        else case (rx_data[0][3:0])
                            PID_ACK: begin                       // after our SETUP / OUT
                                fails <= 0;
                                step <= step + 1'b1;
                                hs <= H_DONE;
                            end
                            PID_NAK: hs <= H_DONE;               // not ready: retry next frame
                            PID_STALL: begin
                                if (step == 9) begin             // SET_PROTOCOL refused: fine
                                    step <= step + 1'b1;
                                    hs <= H_DONE;
                                end else step_failed();
                            end
                            PID_DATA0, PID_DATA1: begin          // after our IN
                                wait_ticks <= 0;
                                got_data <= 1;
                                hs <= H_ACK_GAP;
                            end
                            default: step_failed();
                        endcase
                    end else if (wait_ticks >= 320 && !rx_busy)
                        step_failed();   // no packet started in time
                end
                H_ACK_GAP: begin
                    if (tick) wait_ticks <= wait_ticks + 1'b1;
                    if (wait_ticks == 24) begin
                        tx_len <= 1;
                        tx_data <= '0;
                        tx_data[0] <= pid_byte(PID_ACK);
                        tx_start <= 1;
                        hs <= H_SEND_ACK;
                    end
                end
                H_SEND_ACK: if (!tx_busy && !tx_start) begin
                    fails <= 0;
                    if (step == 10) begin
                        // boot report: modifiers, reserved, six key slots
                        if (rx_len >= 4) begin
                            keys <= report_keys;
                            report_strobe <= 1;
                        end
                        connected <= 1;
                    end else
                        step <= step + 1'b1;
                    hs <= H_DONE;
                end
                default: hs <= H_DETACHED;
            endcase
        end
    end
endmodule
