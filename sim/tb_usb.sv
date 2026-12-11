`timescale 1ns/1ps
// USB keyboard host bench. A scripted low-speed keyboard (built on a second
// usb_ls_phy) answers enumeration and then reports the D key held down.
module tb_usb;
    logic clk = 0;
    always #10 clk = !clk;          // 50 MHz
    logic reset = 1;

    // bus: host pull-down on D+, keyboard pull-up on D- (low speed)
    tri0 dp;
    tri1 dm;
    logic h_dp, h_dm, h_oe, d_dp, d_dm, d_oe;
    assign dp = h_oe ? h_dp : 1'bz;
    assign dm = h_oe ? h_dm : 1'bz;
    assign dp = d_oe ? d_dp : 1'bz;
    assign dm = d_oe ? d_dm : 1'bz;

    logic [16:0] keys;
    logic connected, report_strobe;
    usb_kbd_host #(.ATTACH_MS(2), .RESET_MS(2), .RECOVER_MS(2)) host (
        .clk, .reset, .dp_in(dp), .dm_in(dm), .dp_out(h_dp), .dm_out(h_dm), .oe(h_oe),
        .keys, .connected, .report_strobe);

    // ---------------- keyboard model
    logic tick, beep;
    usb_clock_divider #(.NUMERATOR(6), .DENOMINATOR(25)) dev_clock (
        .clock(clk), .reset_switch(reset), .tick, .beep);
    logic tx_start = 0, tx_busy, rx_done;
    logic [3:0] tx_len = 0, rx_len;
    logic [11:0][7:0] tx_data = '0, rx_data;
    logic [1:0] line;
    usb_ls_phy dev (.clk, .reset, .tick, .dp_in(dp), .dm_in(dm), .dp_out(d_dp), .dm_out(d_dm),
        .oe(d_oe), .tx_start, .tx_len, .tx_data, .bus_reset(1'b0), .tx_busy,
        .rx_done, .rx_busy(), .rx_len, .rx_data, .line);

    function automatic logic [15:0] crc16(input logic [95:0] b, input int first, input int n);
        logic [15:0] c;
        c = 16'hFFFF;
        for (int k = 0; k < n; k++)
            for (int i = 0; i < 8; i++)
                c = (c[0] ^ b[(first + k)*8 + i]) ? ((c >> 1) ^ 16'hA001) : (c >> 1);
        return ~c;
    endfunction

    int errors = 0;
    task automatic check(input logic cond, input string what);
        if (!cond) begin errors++; $display("FAIL: %s", what); end
        else $display("ok:   %s", what);
    endtask

    task automatic send(input int n);
        repeat (150) @(posedge clk);        // ~4 bit times of turnaround
        tx_len <= 4'(n);
        tx_start <= 1;
        @(posedge clk);
        tx_start <= 0;
        @(posedge clk);
        do @(posedge clk); while (tx_busy);
    endtask

    logic [7:0] pid;
    logic [6:0] dev_addr = 0;
    logic [7:0] last_request;
    logic [3:0] tok_ep;
    logic [6:0] tok_addr;
    logic [7:0] tok_pid;
    int setups = 0, reports_sent = 0;
    logic saw_desc_crc = 0, saw_tok_crc = 0;

    always @(posedge clk) if (rx_done) begin
        pid = rx_data[0];
        case (pid)
            8'h2D, 8'h69, 8'hE1: begin            // SETUP, IN, OUT token
                tok_pid = pid;
                tok_addr = rx_data[1][6:0];
                tok_ep = {rx_data[2][2:0], rx_data[1][7]};
                if (tok_addr == 0 && tok_ep == 0 && rx_data[2] == 8'h10) saw_tok_crc = 1;
                if (tok_addr != dev_addr) $display("FAIL: token to address %0d, device is %0d", tok_addr, dev_addr);
                if (pid == 8'h69) begin
                    fork begin
                        tx_data = '0;
                        if (tok_ep == 1) begin
                            // boot report: D held
                            tx_data[0] = 8'hC3;
                            tx_data[3] = 8'h07;
                            {tx_data[10], tx_data[9]} = crc16(tx_data, 1, 8);
                            send(11);
                            reports_sent++;
                        end else if (last_request == 8'h06) begin
                            // 8 bytes of device descriptor
                            tx_data[0] = 8'h4B;
                            tx_data[1] = 8'h12; tx_data[2] = 8'h01; tx_data[3] = 8'h10; tx_data[4] = 8'h01;
                            tx_data[8] = 8'h08;
                            {tx_data[10], tx_data[9]} = crc16(tx_data, 1, 8);
                            send(11);
                        end else begin
                            tx_data[0] = 8'h4B;          // zero-length status
                            send(3);
                            if (last_request == 8'h05) dev_addr = 1;
                            last_request = 0;
                        end
                    end join_none
                end
            end
            8'hC3, 8'h4B: begin                    // DATA0 / DATA1 from the host
                if (tok_pid == 8'h2D) begin
                    setups++;
                    last_request = rx_data[2];
                    $display("  setup request %02h %02h value %02h", rx_data[1], rx_data[2], rx_data[3]);
                    if (rx_data[2] == 8'h06 && rx_data[9] == 8'hEB && rx_data[10] == 8'h94)
                        saw_desc_crc = 1;
                    check(crc16(rx_data, 1, 8) == {rx_data[10], rx_data[9]}, "setup data CRC16");
                end
                fork begin
                    tx_data = '0;
                    tx_data[0] = 8'hD2;                  // ACK
                    send(1);
                end join_none
            end
            8'hD2: begin end                       // host ACK of our data
            default: $display("  device got pid %02h", pid);
        endcase
    end

    initial begin
        repeat (10) @(posedge clk);
        reset = 0;
        wait (connected);
        check(1, "keyboard enumerated and polled");
        do @(posedge clk); while (!report_strobe);
        check(keys == 17'b10, "D in the report sets key bit 1");
        check(saw_tok_crc, "token CRC5 matches USB reference (addr 0 ep 0 = 00 10)");
        check(saw_desc_crc, "GET_DESCRIPTOR CRC16 matches USB reference (EB 94)");
        check(setups == 4, "4 control requests");
        check(dev_addr == 1, "address 1 assigned");
        if (errors == 0) $display("PASS tb_usb");
        else $display("FAILED tb_usb: %0d", errors);
        $finish;
    end
    initial begin
        #200_000_000;
        $display("FAIL: timeout, host state %0d step %0d", host.hs, host.step);
        $finish;
    end
endmodule
