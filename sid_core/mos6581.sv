module MOS6581 (
    output [15:0]   audio_out,
    input  [4:0]    addr,
    input  [7:0]    data,
    input           n_cs,
    input           rw,
    input           clk,
    input           clk_en,
    input           n_reset,
    
    input  [11:0]   debug_in,
    output [7:0]    debug_out
);

    reg [15:0] freq [0:2];
    reg [11:0] pw   [0:2];
    reg        noise[0:2], pulse[0:2], saw[0:2], triangle[0:2];
    reg        test [0:2], ring [0:2], sync[0:2], gate   [0:2];
    reg [3:0]  atk  [0:2], dcy  [0:2], stn [0:2], rls    [0:2];

    reg [10:0] filter_fc;
    reg [3:0]  filter_res;
    reg [3:0]  filter_filt;
    reg        filter_off3, filter_hp, filter_bp, filter_lp;
    reg [3:0]  filter_vol;

    wire [23:0] v_acc     [0:2];
    wire [22:0] v_lfsr    [0:2];
    wire        v_sync_out[0:2];
    wire [7:0]  v_env_vol [0:2];
    wire [11:0] v_out     [0:2];

    // Memory write interface ($D400 - $D418)
    integer k;
    always @(posedge clk or negedge n_reset) begin
        if (!n_reset) begin
            for (k = 0; k < 3; k = k + 1) begin
                freq[k]     <= 16'd0;
                pw[k]       <= 12'd0;
                noise[k]    <= 1'b0;
                pulse[k]    <= 1'b0;
                saw[k]      <= 1'b0;
                triangle[k] <= 1'b0;
                test[k]     <= 1'b0;
                ring[k]     <= 1'b0;
                sync[k]     <= 1'b0;
                gate[k]     <= 1'b0;
                atk[k]      <= 4'd0;
                dcy[k]      <= 4'd0;
                stn[k]      <= 4'd0;
                rls[k]      <= 4'd0;
            end
            filter_fc   <= 11'd0;
            filter_res  <= 4'd0;
            filter_filt <= 4'd0;
            filter_off3 <= 1'b0;
            filter_hp   <= 1'b0;
            filter_bp   <= 1'b0;
            filter_lp   <= 1'b0;
            filter_vol  <= 4'd0;
        end else if (!n_cs && !rw) begin
            case (addr)
                // Voice 0
                5'h00: freq[0][7:0]  <= data;
                5'h01: freq[0][15:8] <= data;
                5'h02: pw[0][7:0]    <= data;
                5'h03: pw[0][11:8]   <= data[3:0];
                5'h04: { noise[0], pulse[0], saw[0], triangle[0], test[0], ring[0], sync[0], gate[0] } <= data;
                5'h05: { atk[0], dcy[0] } <= data;
                5'h06: { stn[0], rls[0] } <= data;

                // Voice 1
                5'h07: freq[1][7:0]  <= data;
                5'h08: freq[1][15:8] <= data;
                5'h09: pw[1][7:0]    <= data;
                5'h0A: pw[1][11:8]   <= data[3:0];
                5'h0B: { noise[1], pulse[1], saw[1], triangle[1], test[1], ring[1], sync[1], gate[1] } <= data;
                5'h0C: { atk[1], dcy[1] } <= data;
                5'h0D: { stn[1], rls[1] } <= data;

                // Voice 2
                5'h0E: freq[2][7:0]  <= data;
                5'h0F: freq[2][15:8] <= data;
                5'h10: pw[2][7:0]    <= data;
                5'h11: pw[2][11:8]   <= data[3:0];
                5'h12: { noise[2], pulse[2], saw[2], triangle[2], test[2], ring[2], sync[2], gate[2] } <= data;
                5'h13: { atk[2], dcy[2] } <= data;
                5'h14: { stn[2], rls[2] } <= data;

                // Filter
                5'h15: filter_fc[2:0]  <= data[2:0];
                5'h16: filter_fc[10:3] <= data;
                5'h17: { filter_res, filter_filt } <= data;
                5'h18: { filter_off3, filter_hp, filter_bp, filter_lp, filter_vol } <= data;
                default: ;
            endcase
        end
    end

    // Voice 0
    sid_acc acc0 (
        .freq    (freq[0]),
        .acc     (v_acc[0]),
        .lfsr    (v_lfsr[0]),
        .test    (test[0]),
        .sync    (sync[0]),
        .sync_in (v_sync_out[2]),
        .sync_out(v_sync_out[0]),
        .clk     (clk),
        .clk_en  (clk_en),
        .n_reset (n_reset)
    );
    sid_env env0 (
        .vol     (v_env_vol[0]),
        .gate    (gate[0]),
        .atk     (atk[0]),
        .dcy     (dcy[0]),
        .stn     (stn[0]),
        .rls     (rls[0]),
        .clk     (clk),
        .clk_en  (clk_en),
        .n_reset (n_reset)
    );
    sid_wave wave0 (
        .out     (v_out[0]),
        .acc     (v_acc[0]),
        .lfsr    (v_lfsr[0]),
        .vol     (v_env_vol[0]),
        .noise   (noise[0]),
        .pulse   (pulse[0]),
        .saw     (saw[0]),
        .triangle(triangle[0]),
        .pw      (pw[0]),
        .ring    (ring[0]),
        .ring_in (v_acc[2][23])
    );

    // Voice 1
    sid_acc acc1 (
        .freq    (freq[1]),
        .acc     (v_acc[1]),
        .lfsr    (v_lfsr[1]),
        .test    (test[1]),
        .sync    (sync[1]),
        .sync_in (v_sync_out[0]),
        .sync_out(v_sync_out[1]),
        .clk     (clk),
        .clk_en  (clk_en),
        .n_reset (n_reset)
    );
    sid_env env1 (
        .vol     (v_env_vol[1]),
        .gate    (gate[1]),
        .atk     (atk[1]),
        .dcy     (dcy[1]),
        .stn     (stn[1]),
        .rls     (rls[1]),
        .clk     (clk),
        .clk_en  (clk_en),
        .n_reset (n_reset)
    );
    sid_wave wave1 (
        .out     (v_out[1]),
        .acc     (v_acc[1]),
        .lfsr    (v_lfsr[1]),
        .vol     (v_env_vol[1]),
        .noise   (noise[1]),
        .pulse   (pulse[1]),
        .saw     (saw[1]),
        .triangle(triangle[1]),
        .pw      (pw[1]),
        .ring    (ring[1]),
        .ring_in (v_acc[0][23])
    );

    // Voice 2
    sid_acc acc2 (
        .freq    (freq[2]),
        .acc     (v_acc[2]),
        .lfsr    (v_lfsr[2]),
        .test    (test[2]),
        .sync    (sync[2]),
        .sync_in (v_sync_out[1]),
        .sync_out(v_sync_out[2]),
        .clk     (clk),
        .clk_en  (clk_en),
        .n_reset (n_reset)
    );
    sid_env env2 (
        .vol     (v_env_vol[2]),
        .gate    (gate[2]),
        .atk     (atk[2]),
        .dcy     (dcy[2]),
        .stn     (stn[2]),
        .rls     (rls[2]),
        .clk     (clk),
        .clk_en  (clk_en),
        .n_reset (n_reset)
    );
    sid_wave wave2 (
        .out     (v_out[2]),
        .acc     (v_acc[2]),
        .lfsr    (v_lfsr[2]),
        .vol     (v_env_vol[2]),
        .noise   (noise[2]),
        .pulse   (pulse[2]),
        .saw     (saw[2]),
        .triangle(triangle[2]),
        .pw      (pw[2]),
        .ring    (ring[2]),
        .ring_in (v_acc[1][23])
    );

    // Filter
    sid_filter filt (
        .audio_out(audio_out),
        .voice0   (v_out[0]),
        .voice1   (v_out[1]),
        .voice2   (v_out[2]),
        .reg_fc   (filter_fc),
        .reg_res  (filter_res),
        .reg_en   (filter_filt),
        .reg_off3 (filter_off3),
        .reg_hp   (filter_hp),
        .reg_bp   (filter_bp),
        .reg_lp   (filter_lp),
        .reg_vol  (filter_vol),
        .clk      (clk),
        .clk_en   (clk_en),
        .n_reset  (n_reset)
    );

    assign debug_out[0] = !filter_filt[0];
    assign debug_out[1] = !filter_filt[1];
    assign debug_out[2] = !filter_filt[2];
    assign debug_out[3] = 1'b0;
    assign debug_out[4] = 1'b0;
    assign debug_out[5] = !gate[0];
    assign debug_out[6] = !gate[1];
    assign debug_out[7] = !gate[2];

endmodule
