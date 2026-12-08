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
        (STABLE_CYCLES == 1 || (synced == candidate && count == STABLE_CYCLES-1));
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

module input_adapter #(
    parameter int STABLE_CYCLES = 126000
) (
    input logic clk, reset, flush, consume,
    input logic [3:0] key_n,
    input logic build_switch,
    output game_pkg::controls_t controls
);
    logic [4:0] raw_value, stable, rising;
    logic [1:0] armed, pending;
    assign raw_value = {build_switch, ~key_n};
    for (genvar i = 0; i < 5; i++) begin : filters
        stable_input #(.STABLE_CYCLES(STABLE_CYCLES)) filter (
            .clk, .reset, .raw_value(raw_value[i]), .value(stable[i]),
            .valid(), .rising(rising[i])
        );
    end

    // On reset the filtered keys start low. Require a full raw release
    // interval before arming, even if a key is held through reset.
    localparam int RELEASE_WIDTH = STABLE_CYCLES <= 1 ? 1 : $clog2(STABLE_CYCLES);
    logic [1:0] release_meta, release_sync;
    logic [RELEASE_WIDTH-1:0] release_count [2];
    always_ff @(posedge clk) begin
        if (reset) begin
            release_meta <= 0;
            release_sync <= 0;
        end else begin
            release_meta <= key_n[3:2];
            release_sync <= release_meta;
        end
    end

    for (genvar i = 0; i < 2; i++) begin : events
        always_ff @(posedge clk) begin
            if (reset) begin
                armed[i] <= 0;
                pending[i] <= 0;
                release_count[i] <= 0;
            end else begin
                if (!release_sync[i])
                    release_count[i] <= 0;
                else if (!armed[i]) begin
                    if (release_count[i] == STABLE_CYCLES-1)
                        armed[i] <= 1;
                    else
                        release_count[i] <= release_count[i] + 1'b1;
                end

                if (flush)
                    pending[i] <= 0;
                else if (rising[i+2] && armed[i])
                    pending[i] <= 1;
                else if (consume)
                    pending[i] <= 0;
            end
        end
    end

    assign controls = {stable[0], stable[1], pending[0], pending[1], stable[4]};
endmodule
