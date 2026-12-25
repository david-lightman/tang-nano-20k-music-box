// ==============================================================================
// Dual-Button Multi-Function Controller for Tang Nano 20K (S1 / S2)
// - Hold S1 or S2 (>0.8s): Cycle Mode:
//     0: Volume   (S1 = Vol -, S2 = Vol +)
//     1: Folder   (S1 = Prev Folder, S2 = Next Folder)
//     2: Track    (S1 = Prev Track,  S2 = Next Track)
//     3: Playback (S1 = Restart,     S2 = Pause / Play)
// - Press Both S1 + S2: Toggle Pause
// ==============================================================================
`default_nettype none

module button_ctrl #(
    parameter CLK_HZ = 27_000_000
) (
    input  wire       clk,
    input  wire       reset,
    input  wire       btn_s1_raw,     // Active High (Tang Nano 20K S1, pulldown)
    input  wire       btn_s2_raw,     // Active High (Tang Nano 20K S2, pulldown)
    input  wire [3:0] num_folders,    // Dynamic folder count (1..8)
    input  wire [4:0] num_tracks,     // Dynamic track count in active folder (0..16)
    input  wire       track_finished, // 1-cycle pulse from SD streamer at end of song
    output reg  [3:0] volume,         // 0..15 (Default: 12 / 80%)
    output reg  [2:0] folder_idx,     // 0..7
    output reg  [3:0] track_idx,      // 0..15
    output reg  [1:0] mode_idx,       // 0: Vol, 1: Folder, 2: Track, 3: Play
    output reg        is_paused,      // 1 = Paused, 0 = Playing
    output reg        is_muted,       // 1 = Muted
    output reg        folder_changed, // 1-cycle strobe on folder change
    output reg        track_changed   // 1-cycle strobe on track change / restart
);

    // Synchronize active-high inputs
    reg [2:0] s1_sync = 3'd0;
    reg [2:0] s2_sync = 3'd0;
    always @(posedge clk) begin
        s1_sync <= {s1_sync[1:0], btn_s1_raw};
        s2_sync <= {s2_sync[1:0], btn_s2_raw};
    end
    wire s1_pressed = s1_sync[2];
    wire s2_pressed = s2_sync[2];

    // 100 Hz Debounce / Tick Timer (10 ms)
    reg [18:0] tick_cnt = 19'd0;
    reg        tick_100hz = 1'b0;
    always @(posedge clk or posedge reset) begin
        if (reset) begin
            tick_cnt   <= 19'd0;
            tick_100hz <= 1'b0;
        end else if (tick_cnt >= (CLK_HZ / 100 - 1)) begin
            tick_cnt   <= 19'd0;
            tick_100hz <= 1'b1;
        end else begin
            tick_cnt   <= tick_cnt + 1'b1;
            tick_100hz <= 1'b0;
        end
    end

    localparam HOLD_THRESHOLD = 8'd80; // 0.8 seconds

    reg [7:0] s1_hold_cnt  = 8'd0;
    reg [7:0] s2_hold_cnt  = 8'd0;
    reg       s1_was_held  = 1'b0;
    reg       s2_was_held  = 1'b0;
    reg       prev_s1      = 1'b0;
    reg       prev_s2      = 1'b0;
    reg       chord_active = 1'b0;

    wire [2:0] max_folder = (num_folders > 4'd1) ? (num_folders[2:0] - 3'd1) : 3'd0;
    wire [3:0] max_track  = (num_tracks  > 5'd1) ? (num_tracks[3:0]  - 4'd1) : 4'd0;

    always @(posedge clk or posedge reset) begin
        if (reset) begin
            volume         <= 4'd12;
            folder_idx     <= 3'd0;
            track_idx      <= 4'd0;
            mode_idx       <= 2'd0;
            is_paused      <= 1'b0;
            is_muted       <= 1'b0;
            folder_changed <= 1'b0;
            track_changed  <= 1'b0;
            s1_hold_cnt    <= 8'd0;
            s2_hold_cnt    <= 8'd0;
            s1_was_held    <= 1'b0;
            s2_was_held    <= 1'b0;
            prev_s1        <= 1'b0;
            prev_s2        <= 1'b0;
            chord_active   <= 1'b0;
        end else begin
            folder_changed <= 1'b0;
            track_changed  <= 1'b0;

            // Auto-advance to next track when current song finishes
            if (track_finished && num_tracks > 5'd0) begin
                track_idx     <= (track_idx >= max_track) ? 4'd0 : (track_idx + 4'd1);
                track_changed <= 1'b1;
            end

            if (tick_100hz) begin
                // Clamp indices if SD folder/track count shrinks
                if ({1'b0, folder_idx} > {1'b0, max_folder})
                    folder_idx <= 3'd0;
                if ({1'b0, track_idx} > {1'b0, max_track})
                    track_idx <= 4'd0;

                // --- Simultaneous S1 + S2 Chord: Toggle Pause ---
                if (s1_pressed && s2_pressed) begin
                    if (!chord_active) begin
                        chord_active <= 1'b1;
                        is_paused    <= ~is_paused;
                    end
                    s1_was_held <= 1'b1;
                    s2_was_held <= 1'b1;
                end else begin
                    if (!s1_pressed && !s2_pressed)
                        chord_active <= 1'b0;

                    // --- Button S1 Handling ---
                    if (s1_pressed) begin
                        if (!chord_active) begin
                            if (s1_hold_cnt < HOLD_THRESHOLD) begin
                                s1_hold_cnt <= s1_hold_cnt + 1'b1;
                            end else if (!s1_was_held) begin
                                s1_was_held <= 1'b1;
                                mode_idx    <= mode_idx + 2'd1; // Cycles 0->1->2->3->0
                            end
                        end
                    end else begin
                        if (prev_s1 && !s1_was_held && !chord_active) begin
                            case (mode_idx)
                                2'd0: if (volume > 4'd0) volume <= volume - 1'b1;
                                2'd1: if (num_folders > 4'd1) begin
                                    folder_idx     <= (folder_idx == 3'd0) ? max_folder : (folder_idx - 3'd1);
                                    track_idx      <= 4'd0;
                                    folder_changed <= 1'b1;
                                end
                                2'd2: if (num_tracks > 5'd1) begin
                                    track_idx     <= (track_idx == 4'd0) ? max_track : (track_idx - 4'd1);
                                    track_changed <= 1'b1;
                                end
                                2'd3: begin
                                    track_changed <= 1'b1;
                                    is_paused     <= 1'b0;
                                end
                            endcase
                        end
                        s1_hold_cnt <= 8'd0;
                        s1_was_held <= 1'b0;
                    end

                    // --- Button S2 Handling ---
                    if (s2_pressed) begin
                        if (!chord_active) begin
                            if (s2_hold_cnt < HOLD_THRESHOLD) begin
                                s2_hold_cnt <= s2_hold_cnt + 1'b1;
                            end else if (!s2_was_held) begin
                                s2_was_held <= 1'b1;
                                mode_idx    <= mode_idx + 2'd1; // Cycles 0->1->2->3->0
                            end
                        end
                    end else begin
                        if (prev_s2 && !s2_was_held && !chord_active) begin
                            case (mode_idx)
                                2'd0: if (volume < 4'd15) volume <= volume + 1'b1;
                                2'd1: if (num_folders > 4'd1) begin
                                    folder_idx     <= (folder_idx >= max_folder) ? 3'd0 : (folder_idx + 3'd1);
                                    track_idx      <= 4'd0;
                                    folder_changed <= 1'b1;
                                end
                                2'd2: if (num_tracks > 5'd1) begin
                                    track_idx     <= (track_idx >= max_track) ? 4'd0 : (track_idx + 4'd1);
                                    track_changed <= 1'b1;
                                end
                                2'd3: is_paused <= ~is_paused;
                            endcase
                        end
                        s2_hold_cnt <= 8'd0;
                        s2_was_held <= 1'b0;
                    end
                end

                prev_s1 <= s1_pressed;
                prev_s2 <= s2_pressed;
            end
        end
    end

endmodule
`default_nettype wire
