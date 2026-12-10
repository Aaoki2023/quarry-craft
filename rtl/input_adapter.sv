// Two-flop synchronizer plus stable-level filter for one board input.
module stable_input #(
    parameter int STABLE_CYCLES = 126000
) (
    input logic clk, reset, raw_value,
    output logic value, valid, rising
);
    localparam int COUNT_WIDTH = STABLE_CYCLES <= 1 ? 1 : $clog2(STABLE_CYCLES);
    (* altera_attribute = "-name SYNCHRONIZER_IDENTIFICATION FORCED_IF_ASYNCHRONOUS" *)
    logic meta, synced;
    logic [1:0] sync_ready;
    logic candidate, accept;
    logic [COUNT_WIDTH-1:0] count;

    assign accept = sync_ready[1] && (!valid || synced != value) &&
        (STABLE_CYCLES == 1 || (synced == candidate && count == COUNT_WIDTH'(STABLE_CYCLES-1)));
    assign rising = accept && synced && !value;

    always_ff @(posedge clk) begin
        if (reset) begin
            meta <= 0;
            synced <= 0;
            sync_ready <= 0;
            candidate <= 0;
            value <= 0;
            valid <= 0;
            count <= 0;
        end else begin
            meta <= raw_value;
            synced <= meta;
            sync_ready <= {sync_ready[0], 1'b1};
            if (sync_ready[1]) begin
                candidate <= synced;
                if (accept) begin
                    count <= 0;
                    value <= synced;
                    valid <= 1;
                end else if (valid && synced == value) begin
                    count <= 0;
                end else if (synced != candidate) begin
                    count <= 1;
                end else begin
                    count <= count + 1'b1;
                end
            end
        end
    end
endmodule

// Merges the PS/2 keyboard with the board buttons and turns key levels into
// per-frame controls. Virtual key bits:
//   0 left (A, <-, KEY0)   1 right (D, ->, KEY1)   2 up (W, ^, KEY2)
//   3 down (S, v)          4 use (SPACE, KEY3)     5 E   6 H   7 ESC
//   8..16 digits 1..9
// A rising level latches a pending press until the next frame consume.
module input_adapter #(
    parameter int STABLE_CYCLES = 126000
) (
    input logic clk, reset, consume,
    input logic [3:0] key_n,
    input logic [16:0] kb_keys,
    output game_pkg::controls_t controls
);
    import game_pkg::*;
    logic [3:0] button;
    genvar i;
    generate
        for (i = 0; i < 4; i++) begin : filters
            stable_input #(.STABLE_CYCLES(STABLE_CYCLES)) filter (
                .clk, .reset, .raw_value(!key_n[i]), .value(button[i]),
                .valid(), .rising()
            );
        end
    endgenerate

    logic [16:0] level, prev, pending;
    logic face_right;
    always_comb begin
        level = kb_keys;
        level[0] = kb_keys[0] | button[0];
        level[1] = kb_keys[1] | button[1];
        level[2] = kb_keys[2] | button[2];
        level[4] = kb_keys[4] | button[3];
    end

    always_ff @(posedge clk) begin
        if (reset) begin
            prev <= 0;
            pending <= 0;
            face_right <= 1;
        end else begin
            prev <= level;
            // a fresh edge in the consume cycle survives to the next frame
            pending <= (consume ? 17'd0 : pending) | (level & ~prev);
            if (level[1] && !prev[1]) face_right <= 1;
            else if (level[0] && !prev[0]) face_right <= 0;
        end
    end

    logic [3:0] digit;
    always_comb begin
        digit = 0;
        for (int d = 8; d >= 0; d--)
            if (pending[8 + d]) digit = 4'(d + 1);
    end

    always_comb begin
        controls = '0;
        controls.left = level[0];
        controls.right = level[1];
        controls.jump_held = level[2];
        controls.down = level[3];
        controls.use_held = level[4];
        controls.face_right = face_right;
        controls.jump = pending[2];
        controls.down_press = pending[3];
        controls.use_press = pending[4];
        controls.inv = pending[5];
        controls.help = pending[6];
        controls.esc = pending[7];
        controls.nav_left = pending[0];
        controls.nav_right = pending[1];
        controls.nav_up = pending[2];
        controls.nav_down = pending[3];
        controls.digit = digit;
    end
endmodule
