// ==============================================================================
// Multi-Track Hardware Baremetal SID Chiptune Sequencer (No OS, 100% Pure Silicon)
// Features 5 Authentic 16-Bar Commodore 64 Chiptunes:
// [0] Commando Theme (Rob Hubbard, 1985) - Fast Pulse Arps & 16th Saw Bass
// [1] Comic Bakery (Martin Galway, 1984) - Galway 60Hz Arp & Funky Pulse Bass
// [2] Cybernoid II (Jeroen Tel, 1988) - 6-Note Space Arps & Driving Bass
// [3] The Great Giana Sisters (Chris Hülsbeck, 1987) - Melodic Pulse & Triangle Bass
// [4] The Last Ninja (Ben Daglish, 1987) - Haunting Pentatonic Lead & War Drums
// ==============================================================================
`default_nettype none

module sid_player (
    input  wire        clk,          // 27 MHz pixel clock
    input  wire        reset,        // Active high reset
    input  wire        tick_60hz,    // 60 Hz video frame tick for sequencer timing
    input  wire [2:0]  track_idx,    // Track index (0..4)
    input  wire        is_paused,    // 1 = Pause playback
    input  wire        track_changed,// 1 = User selected new track, reset sequencer
    output reg  [4:0]  sid_addr,
    output reg  [7:0]  sid_data,
    output reg         sid_n_cs,
    output reg         sid_rw
);

    // --------------------------------------------------------------------------
    // 1. Tempo & Musical Step Sequencer (256 Steps = 16 Full 16th-Note Bars)
    // --------------------------------------------------------------------------
    reg [2:0] tempo_cnt = 3'd0;
    reg [7:0] step_idx  = 8'd0;       // 0..255 (16 bars x 16 sixteenth-notes)
    reg [2:0] arp_cnt   = 3'd0;       // 0..3 (or 0..5 for Track 2)

    reg [2:0] tempo_target;
    always @(*) begin
        case (track_idx)
            3'd0: tempo_target = 3'd5; // ~132 BPM (6 frames/step)
            3'd1: tempo_target = 3'd4; // ~140 BPM (5 frames/step)
            3'd2: tempo_target = 3'd4; // ~138 BPM (5 frames/step)
            3'd3: tempo_target = 3'd5; // ~128 BPM (6 frames/step)
            default: tempo_target = 3'd6; // ~115 BPM (7 frames/step)
        endcase
    end

    wire [2:0] arp_max = (track_idx == 3'd2) ? 3'd5 : 3'd3;

    always @(posedge clk or posedge reset) begin
        if (reset) begin
            tempo_cnt <= 3'd0;
            step_idx  <= 8'd0;
            arp_cnt   <= 3'd0;
        end else if (track_changed) begin
            tempo_cnt <= 3'd0;
            step_idx  <= 8'd0;
            arp_cnt   <= 3'd0;
        end else if (!is_paused && tick_60hz) begin
            arp_cnt <= (arp_cnt >= arp_max) ? 3'd0 : arp_cnt + 1'b1;
            if (tempo_cnt >= tempo_target) begin
                tempo_cnt <= 3'd0;
                step_idx  <= step_idx + 1'b1; // 0..255 (16 full bars)
            end else begin
                tempo_cnt <= tempo_cnt + 1'b1;
            end
        end
    end

    wire [3:0] bar_idx  = step_idx[7:4]; // 0..15 (16 full bars)
    wire [3:0] step_16  = step_idx[3:0]; // 0..15 (16th notes within bar)
    wire [1:0] beat_idx = step_idx[1:0]; // 0..3
    wire       gate_retrig = (tempo_cnt < tempo_target); // Drop gate on last frame of step

    // --------------------------------------------------------------------------
    // 2. 16-Bar Chord Progressions & Voice Synthesis for 5 Tracks
    // --------------------------------------------------------------------------
    reg [15:0] v1_freq;
    reg [15:0] v2_freq;
    reg [11:0] v1_pw;
    reg [11:0] v2_pw;
    reg [7:0]  v1_ctrl;
    reg [7:0]  v2_ctrl;
    reg [7:0]  v1_ad;
    reg [7:0]  v1_sr;
    reg [7:0]  v2_ad;
    reg [7:0]  v2_sr;

    reg [11:0] pw_sweep = 12'h800;
    always @(posedge clk) begin
        if (tick_60hz)
            pw_sweep <= pw_sweep + 12'd19;
    end

    // Helper: select chord ID (0..7) for each bar of each 16-bar song
    reg [2:0] chord_id;
    always @(*) begin
        case (track_idx)
            // Track 0 (Commando): Em, Em, D, D | C, C, B7, B7 | Em, G, D, Bm | C, Am, B7, Em
            3'd0: begin
                case (bar_idx)
                    4'd0, 4'd1, 4'd8, 4'd15: chord_id = 3'd0; // Em
                    4'd2, 4'd3, 4'd10:       chord_id = 3'd1; // D
                    4'd4, 4'd5, 4'd12:       chord_id = 3'd2; // C
                    4'd6, 4'd7, 4'd14:       chord_id = 3'd3; // B7
                    4'd9:                    chord_id = 3'd4; // G
                    4'd11:                   chord_id = 3'd5; // Bm
                    default:                 chord_id = 3'd6; // Am
                endcase
            end
            // Track 1 (Comic Bakery): C, Am, F, G | C, Em, F, G | Am, F, C, G | F, G, C, C
            3'd1: begin
                case (bar_idx)
                    4'd0, 4'd4, 4'd10, 4'd14, 4'd15: chord_id = 3'd0; // C
                    4'd1, 4'd8:                      chord_id = 3'd1; // Am
                    4'd2, 4'd6, 4'd9, 4'd12:         chord_id = 3'd2; // F
                    4'd3, 4'd7, 4'd11, 4'd13:        chord_id = 3'd3; // G
                    default:                         chord_id = 3'd4; // Em
                endcase
            end
            // Track 2 (Cybernoid II): Dm, Bb, C, Am | Dm, Gm, Bb, A | F, C, Dm, Bb | Gm, A, Dm, Dm
            3'd2: begin
                case (bar_idx)
                    4'd0, 4'd4, 4'd10, 4'd14, 4'd15: chord_id = 3'd0; // Dm
                    4'd1, 4'd6, 4'd11:               chord_id = 3'd1; // Bb
                    4'd2, 4'd9:                      chord_id = 3'd2; // C
                    4'd3:                            chord_id = 3'd3; // Am
                    4'd5, 4'd12:                     chord_id = 3'd4; // Gm
                    4'd7, 4'd13:                     chord_id = 3'd5; // A
                    default:                         chord_id = 3'd6; // F
                endcase
            end
            // Track 3 (Giana Sisters): C, G, Am, F | C, G, F, G | Am, Em, F, C | Dm, G, C, C
            3'd3: begin
                case (bar_idx)
                    4'd0, 4'd4, 4'd11, 4'd14, 4'd15: chord_id = 3'd0; // C
                    4'd1, 4'd5, 4'd7, 4'd13:         chord_id = 3'd1; // G
                    4'd2, 4'd8:                      chord_id = 3'd2; // Am
                    4'd3, 4'd6, 4'd10:               chord_id = 3'd3; // F
                    4'd9:                            chord_id = 3'd4; // Em
                    default:                         chord_id = 3'd5; // Dm
                endcase
            end
            // Track 4 (Last Ninja): Dm, C, Bb, Am | Dm, F, Gm, A | Dm, C, Dm, C | Bb, C, Dm, Dm
            default: begin
                case (bar_idx)
                    4'd0, 4'd4, 4'd8, 4'd10, 4'd14, 4'd15: chord_id = 3'd0; // Dm
                    4'd1, 4'd9, 4'd11, 4'd13:              chord_id = 3'd1; // C
                    4'd2, 4'd12:                           chord_id = 3'd2; // Bb
                    4'd3:                                  chord_id = 3'd3; // Am
                    4'd5:                                  chord_id = 3'd4; // F
                    4'd6:                                  chord_id = 3'd5; // Gm
                    default:                               chord_id = 3'd6; // A
                endcase
            end
        endcase
    end

    always @(*) begin
        v1_pw   = pw_sweep;
        v2_pw   = 12'h800;
        v1_ctrl = gate_retrig ? 8'h41 : 8'h40;
        v2_ctrl = (tempo_cnt < 3'd3) ? 8'h21 : 8'h20;
        v1_ad   = 8'h19;
        v1_sr   = 8'hA8;
        v2_ad   = 8'h08;
        v2_sr   = 8'h64;
        v1_freq = 16'd4437;
        v2_freq = 16'd1109;

        case (track_idx)
            // ==================================================================
            // Track 0: Commando Theme (Rob Hubbard)
            // ==================================================================
            3'd0: begin
                v1_ctrl = (step_16[1:0] == 2'd3 && !gate_retrig) ? 8'h40 : 8'h41;
                v2_ctrl = (tempo_cnt < 3'd3) ? 8'h21 : 8'h20;

                case (chord_id)
                    3'd0: begin // Em
                        v2_freq = (beat_idx == 2'd3) ? 16'd2795 : 16'd1397; // E3 / E2
                        case (arp_cnt[1:0])
                            2'd0: v1_freq = 16'd5590;  // E4
                            2'd1: v1_freq = 16'd6647;  // G4
                            2'd2: v1_freq = 16'd8375;  // B4
                            2'd3: v1_freq = 16'd11180; // E5
                        endcase
                    end
                    3'd1: begin // D
                        v2_freq = (beat_idx == 2'd3) ? 16'd2490 : 16'd1245; // D3 / D2
                        case (arp_cnt[1:0])
                            2'd0: v1_freq = 16'd4980;  // D4
                            2'd1: v1_freq = 16'd6274;  // F#4
                            2'd2: v1_freq = 16'd7461;  // A4
                            2'd3: v1_freq = 16'd9960;  // D5
                        endcase
                    end
                    3'd2: begin // C
                        v2_freq = (beat_idx == 2'd3) ? 16'd2218 : 16'd1109; // C3 / C2
                        case (arp_cnt[1:0])
                            2'd0: v1_freq = 16'd4437;  // C4
                            2'd1: v1_freq = 16'd5590;  // E4
                            2'd2: v1_freq = 16'd6647;  // G4
                            2'd3: v1_freq = 16'd8874;  // C5
                        endcase
                    end
                    3'd3: begin // B7
                        v2_freq = (beat_idx == 2'd3) ? 16'd4188 : 16'd2094; // B3 / B2
                        case (arp_cnt[1:0])
                            2'd0: v1_freq = 16'd4188;  // B3
                            2'd1: v1_freq = 16'd5276;  // D#4
                            2'd2: v1_freq = 16'd6274;  // F#4
                            2'd3: v1_freq = 16'd8375;  // B4
                        endcase
                    end
                    3'd4: begin // G
                        v2_freq = (beat_idx == 2'd3) ? 16'd3324 : 16'd1662; // G3 / G2
                        case (arp_cnt[1:0])
                            2'd0: v1_freq = 16'd3324;  // G3
                            2'd1: v1_freq = 16'd4188;  // B3
                            2'd2: v1_freq = 16'd4980;  // D4
                            2'd3: v1_freq = 16'd6647;  // G4
                        endcase
                    end
                    3'd5: begin // Bm
                        v2_freq = (beat_idx == 2'd3) ? 16'd4188 : 16'd2094; // B3 / B2
                        case (arp_cnt[1:0])
                            2'd0: v1_freq = 16'd4188;  // B3
                            2'd1: v1_freq = 16'd4980;  // D4
                            2'd2: v1_freq = 16'd6274;  // F#4
                            2'd3: v1_freq = 16'd8375;  // B4
                        endcase
                    end
                    default: begin // Am
                        v2_freq = (beat_idx == 2'd3) ? 16'd3731 : 16'd1865; // A3 / A2
                        case (arp_cnt[1:0])
                            2'd0: v1_freq = 16'd3731;  // A3
                            2'd1: v1_freq = 16'd4437;  // C4
                            2'd2: v1_freq = 16'd5590;  // E4
                            2'd3: v1_freq = 16'd7461;  // A4
                        endcase
                    end
                endcase
            end

            // ==================================================================
            // Track 1: Comic Bakery (Martin Galway)
            // ==================================================================
            3'd1: begin
                v1_ctrl = (step_16[0] && !gate_retrig) ? 8'h20 : 8'h21; // Sawtooth Arp
                v1_ad   = 8'h19;
                v1_sr   = 8'h86;
                v2_pw   = 12'h400; // Narrow 25% pulse for funky bass
                v2_ctrl = (beat_idx != 2'd2 && tempo_cnt < 3'd3) ? 8'h41 : 8'h40;

                case (chord_id)
                    3'd0: begin // C
                        v2_freq = (beat_idx == 2'd3) ? 16'd2218 : 16'd1109;
                        case (arp_cnt[1:0])
                            2'd0: v1_freq = 16'd4437; // C4
                            2'd1: v1_freq = 16'd5590; // E4
                            2'd2: v1_freq = 16'd6647; // G4
                            2'd3: v1_freq = 16'd8874; // C5
                        endcase
                    end
                    3'd1: begin // Am
                        v2_freq = (beat_idx == 2'd3) ? 16'd3731 : 16'd1865;
                        case (arp_cnt[1:0])
                            2'd0: v1_freq = 16'd3731; // A3
                            2'd1: v1_freq = 16'd4437; // C4
                            2'd2: v1_freq = 16'd5590; // E4
                            2'd3: v1_freq = 16'd7461; // A4
                        endcase
                    end
                    3'd2: begin // F
                        v2_freq = (beat_idx == 2'd3) ? 16'd2961 : 16'd1480;
                        case (arp_cnt[1:0])
                            2'd0: v1_freq = 16'd2961; // F3
                            2'd1: v1_freq = 16'd3731; // A3
                            2'd2: v1_freq = 16'd4437; // C4
                            2'd3: v1_freq = 16'd5922; // F4
                        endcase
                    end
                    3'd3: begin // G
                        v2_freq = (beat_idx == 2'd3) ? 16'd3324 : 16'd1662;
                        case (arp_cnt[1:0])
                            2'd0: v1_freq = 16'd3324; // G3
                            2'd1: v1_freq = 16'd4188; // B3
                            2'd2: v1_freq = 16'd4980; // D4
                            2'd3: v1_freq = 16'd6647; // G4
                        endcase
                    end
                    default: begin // Em
                        v2_freq = (beat_idx == 2'd3) ? 16'd2795 : 16'd1397;
                        case (arp_cnt[1:0])
                            2'd0: v1_freq = 16'd2795; // E3
                            2'd1: v1_freq = 16'd3324; // G3
                            2'd2: v1_freq = 16'd4188; // B3
                            2'd3: v1_freq = 16'd5590; // E4
                        endcase
                    end
                endcase
            end

            // ==================================================================
            // Track 2: Cybernoid II (Jeroen Tel - 6-note arps)
            // ==================================================================
            3'd2: begin
                v1_ctrl = (step_16[1:0] == 2'd3 && !gate_retrig) ? 8'h60 : 8'h61; // Pulse + Saw
                v2_ctrl = (tempo_cnt < 3'd3) ? 8'h21 : 8'h20;

                case (chord_id)
                    3'd0: begin // Dm
                        v2_freq = 16'd1245;
                        case (arp_cnt)
                            3'd0: v1_freq = 16'd4980;
                            3'd1: v1_freq = 16'd5922;
                            3'd2: v1_freq = 16'd7461;
                            3'd3: v1_freq = 16'd9960;
                            3'd4: v1_freq = 16'd11844;
                            default: v1_freq = 16'd14923;
                        endcase
                    end
                    3'd1: begin // Bb
                        v2_freq = 16'd1976;
                        case (arp_cnt)
                            3'd0: v1_freq = 16'd3953;
                            3'd1: v1_freq = 16'd4980;
                            3'd2: v1_freq = 16'd5922;
                            3'd3: v1_freq = 16'd7905;
                            3'd4: v1_freq = 16'd9960;
                            default: v1_freq = 16'd11844;
                        endcase
                    end
                    3'd2: begin // C
                        v2_freq = 16'd2218;
                        case (arp_cnt)
                            3'd0: v1_freq = 16'd4437;
                            3'd1: v1_freq = 16'd5590;
                            3'd2: v1_freq = 16'd6647;
                            3'd3: v1_freq = 16'd8874;
                            3'd4: v1_freq = 16'd11180;
                            default: v1_freq = 16'd13295;
                        endcase
                    end
                    3'd3: begin // Am
                        v2_freq = 16'd1865;
                        case (arp_cnt)
                            3'd0: v1_freq = 16'd3731;
                            3'd1: v1_freq = 16'd4437;
                            3'd2: v1_freq = 16'd5590;
                            3'd3: v1_freq = 16'd7461;
                            3'd4: v1_freq = 16'd8874;
                            default: v1_freq = 16'd11180;
                        endcase
                    end
                    3'd4: begin // Gm
                        v2_freq = 16'd1662;
                        case (arp_cnt)
                            3'd0: v1_freq = 16'd3324;
                            3'd1: v1_freq = 16'd3953;
                            3'd2: v1_freq = 16'd4980;
                            3'd3: v1_freq = 16'd6647;
                            3'd4: v1_freq = 16'd7905;
                            default: v1_freq = 16'd9960;
                        endcase
                    end
                    3'd5: begin // A
                        v2_freq = 16'd1865;
                        case (arp_cnt)
                            3'd0: v1_freq = 16'd3731;
                            3'd1: v1_freq = 16'd4701;
                            3'd2: v1_freq = 16'd5590;
                            3'd3: v1_freq = 16'd7461;
                            3'd4: v1_freq = 16'd9401;
                            default: v1_freq = 16'd11180;
                        endcase
                    end
                    default: begin // F
                        v2_freq = 16'd1480;
                        case (arp_cnt)
                            3'd0: v1_freq = 16'd2961;
                            3'd1: v1_freq = 16'd3731;
                            3'd2: v1_freq = 16'd4437;
                            3'd3: v1_freq = 16'd5922;
                            3'd4: v1_freq = 16'd7461;
                            default: v1_freq = 16'd8874;
                        endcase
                    end
                endcase
            end

            // ==================================================================
            // Track 3: The Great Giana Sisters (Chris Hülsbeck)
            // ==================================================================
            3'd3: begin
                v1_pw   = 12'h800; // 50% Square
                v1_ctrl = (step_16[1:0] == 2'd3 && !gate_retrig) ? 8'h40 : 8'h41;
                v2_ctrl = (tempo_cnt < 3'd4) ? 8'h11 : 8'h10; // Triangle Bass
                v1_ad   = 8'h2A;
                v1_sr   = 8'hB8;
                v2_ad   = 8'h19;
                v2_sr   = 8'h96;

                case (chord_id)
                    3'd0: begin // C
                        v2_freq = 16'd1109;
                        case (arp_cnt[1:0])
                            2'd0: v1_freq = 16'd4437;
                            2'd1: v1_freq = 16'd6647;
                            2'd2: v1_freq = 16'd8874;
                            2'd3: v1_freq = 16'd11180;
                        endcase
                    end
                    3'd1: begin // G
                        v2_freq = 16'd1662;
                        case (arp_cnt[1:0])
                            2'd0: v1_freq = 16'd3324;
                            2'd1: v1_freq = 16'd4980;
                            2'd2: v1_freq = 16'd6647;
                            2'd3: v1_freq = 16'd8375;
                        endcase
                    end
                    3'd2: begin // Am
                        v2_freq = 16'd1865;
                        case (arp_cnt[1:0])
                            2'd0: v1_freq = 16'd3731;
                            2'd1: v1_freq = 16'd5590;
                            2'd2: v1_freq = 16'd7461;
                            2'd3: v1_freq = 16'd8874;
                        endcase
                    end
                    3'd3: begin // F
                        v2_freq = 16'd1480;
                        case (arp_cnt[1:0])
                            2'd0: v1_freq = 16'd2961;
                            2'd1: v1_freq = 16'd4437;
                            2'd2: v1_freq = 16'd5922;
                            2'd3: v1_freq = 16'd7461;
                        endcase
                    end
                    3'd4: begin // Em
                        v2_freq = 16'd1397;
                        case (arp_cnt[1:0])
                            2'd0: v1_freq = 16'd2795;
                            2'd1: v1_freq = 16'd4188;
                            2'd2: v1_freq = 16'd5590;
                            2'd3: v1_freq = 16'd6647;
                        endcase
                    end
                    default: begin // Dm
                        v2_freq = 16'd1245;
                        case (arp_cnt[1:0])
                            2'd0: v1_freq = 16'd2490;
                            2'd1: v1_freq = 16'd3731;
                            2'd2: v1_freq = 16'd4980;
                            2'd3: v1_freq = 16'd5922;
                        endcase
                    end
                endcase
            end

            // ==================================================================
            // Track 4: The Last Ninja (Ben Daglish)
            // ==================================================================
            default: begin
                v1_ctrl = (step_16[1:0] == 2'd3 && !gate_retrig) ? 8'h20 : 8'h21;
                v2_ctrl = (step_16[1:0] == 2'd3 && !gate_retrig) ? 8'h10 : 8'h11;

                case (chord_id)
                    3'd0: begin // Dm
                        case (arp_cnt[1:0])
                            2'd0: begin v1_freq = 16'd4980; v2_freq = 16'd2490; end
                            2'd1: begin v1_freq = 16'd5922; v2_freq = 16'd2961; end
                            2'd2: begin v1_freq = 16'd7461; v2_freq = 16'd3731; end
                            2'd3: begin v1_freq = 16'd9960; v2_freq = 16'd4980; end
                        endcase
                    end
                    3'd1: begin // C
                        case (arp_cnt[1:0])
                            2'd0: begin v1_freq = 16'd4437; v2_freq = 16'd2218; end
                            2'd1: begin v1_freq = 16'd5922; v2_freq = 16'd2961; end
                            2'd2: begin v1_freq = 16'd6647; v2_freq = 16'd3324; end
                            2'd3: begin v1_freq = 16'd8874; v2_freq = 16'd4437; end
                        endcase
                    end
                    3'd2: begin // Bb
                        case (arp_cnt[1:0])
                            2'd0: begin v1_freq = 16'd3953; v2_freq = 16'd1976; end
                            2'd1: begin v1_freq = 16'd4980; v2_freq = 16'd2490; end
                            2'd2: begin v1_freq = 16'd5922; v2_freq = 16'd2961; end
                            2'd3: begin v1_freq = 16'd7905; v2_freq = 16'd3953; end
                        endcase
                    end
                    3'd3: begin // Am
                        case (arp_cnt[1:0])
                            2'd0: begin v1_freq = 16'd3731; v2_freq = 16'd1865; end
                            2'd1: begin v1_freq = 16'd4980; v2_freq = 16'd2490; end
                            2'd2: begin v1_freq = 16'd5590; v2_freq = 16'd2795; end
                            2'd3: begin v1_freq = 16'd7461; v2_freq = 16'd3731; end
                        endcase
                    end
                    3'd4: begin // F
                        case (arp_cnt[1:0])
                            2'd0: begin v1_freq = 16'd5922; v2_freq = 16'd2961; end
                            2'd1: begin v1_freq = 16'd7461; v2_freq = 16'd3731; end
                            2'd2: begin v1_freq = 16'd8874; v2_freq = 16'd4437; end
                            2'd3: begin v1_freq = 16'd11844; v2_freq = 16'd5922; end
                        endcase
                    end
                    3'd5: begin // Gm
                        case (arp_cnt[1:0])
                            2'd0: begin v1_freq = 16'd6647; v2_freq = 16'd3324; end
                            2'd1: begin v1_freq = 16'd7905; v2_freq = 16'd3953; end
                            2'd2: begin v1_freq = 16'd9960; v2_freq = 16'd4980; end
                            2'd3: begin v1_freq = 16'd13295; v2_freq = 16'd6647; end
                        endcase
                    end
                    default: begin // A
                        case (arp_cnt[1:0])
                            2'd0: begin v1_freq = 16'd7461; v2_freq = 16'd3731; end
                            2'd1: begin v1_freq = 16'd9401; v2_freq = 16'd4701; end
                            2'd2: begin v1_freq = 16'd11180; v2_freq = 16'd5590; end
                            2'd3: begin v1_freq = 16'd14923; v2_freq = 16'd7461; end
                        endcase
                    end
                endcase
            end
        endcase
    end

    // --------------------------------------------------------------------------
    // 3. Balanced C64 Hardware Drum Machine (Voice 3)
    // - Kick: Pitch-diving Triangle (2218 -> 250) on beats 0, 8
    // - Snare: Short Noise punch (3 frames, AD=0x06) on beats 4, 12
    // - Hi-Hat: Subtle 1-frame Noise click (AD=0x01) on 8th-note offbeats (2,6,10,14)
    // --------------------------------------------------------------------------
    reg [15:0] v3_freq;
    reg [7:0]  v3_ctrl;
    reg [7:0]  v3_ad;
    reg [7:0]  v3_sr;

    wire [15:0] kick_freq_decay = (tempo_cnt == 3'd0) ? 16'd2218 :
                                  (tempo_cnt == 3'd1) ? 16'd1500 :
                                  (tempo_cnt == 3'd2) ? 16'd950  :
                                  (tempo_cnt == 3'd3) ? 16'd480  : 16'd240;

    always @(*) begin
        v3_sr   = 8'h00;
        v3_freq = 16'd0;
        v3_ctrl = 8'h00;
        v3_ad   = 8'h00;

        if (track_idx == 3'd4) begin
            // Last Ninja War Drums
            if (step_16 == 4'd0 || step_16 == 4'd3 || step_16 == 4'd6 ||
                step_16 == 4'd10 || step_16 == 4'd12) begin
                v3_freq = kick_freq_decay;
                v3_ctrl = (tempo_cnt < 3'd4) ? 8'h11 : 8'h10;
                v3_ad   = 8'h02;
            end else if (step_16 == 4'd8 || step_16 == 4'd14) begin
                v3_freq = 16'd5922;
                v3_ctrl = (tempo_cnt < 3'd3) ? 8'h81 : 8'h80;
                v3_ad   = 8'h06;
            end
        end else begin
            // Classic C64 Beat
            if (step_16 == 4'd0 || step_16 == 4'd8 || (track_idx == 3'd0 && step_16 == 4'd10)) begin
                v3_freq = kick_freq_decay;
                v3_ctrl = (tempo_cnt < 3'd4) ? 8'h11 : 8'h10; // Triangle Kick
                v3_ad   = 8'h03;
            end else if (step_16 == 4'd4 || step_16 == 4'd12) begin
                v3_freq = 16'd7043;
                v3_ctrl = (tempo_cnt < 3'd3) ? 8'h81 : 8'h80; // Noise Snare
                v3_ad   = 8'h06;
            end else if (step_16 == 4'd2 || step_16 == 4'd6 || step_16 == 4'd10 || step_16 == 4'd14) begin
                v3_freq = 16'd17747;
                v3_ctrl = (tempo_cnt == 3'd0) ? 8'h81 : 8'h80; // 1-frame crisp Hi-Hat
                v3_ad   = 8'h01;
            end
        end
    end

    // --------------------------------------------------------------------------
    // 4. Register Programming State Machine (60 Hz Burst)
    // --------------------------------------------------------------------------
    reg [4:0] reg_burst_idx = 5'd0;
    reg       burst_active  = 1'b0;

    always @(posedge clk or posedge reset) begin
        if (reset) begin
            sid_addr      <= 5'd0;
            sid_data      <= 8'd0;
            sid_n_cs      <= 1'b1;
            sid_rw        <= 1'b1;
            reg_burst_idx <= 5'd0;
            burst_active  <= 1'b0;
        end else begin
            sid_n_cs <= 1'b1;
            sid_rw   <= 1'b1;

            if (tick_60hz) begin
                if (!is_paused) begin
                    burst_active  <= 1'b1;
                    reg_burst_idx <= 5'd0;
                end
            end else if (burst_active) begin
                sid_n_cs <= 1'b0;
                sid_rw   <= 1'b0;

                case (reg_burst_idx)
                    // Voice 1 (Lead Arp)
                    5'd0:  begin sid_addr <= 5'h00; sid_data <= v1_freq[7:0]; end
                    5'd1:  begin sid_addr <= 5'h01; sid_data <= v1_freq[15:8]; end
                    5'd2:  begin sid_addr <= 5'h02; sid_data <= v1_pw[7:0]; end
                    5'd3:  begin sid_addr <= 5'h03; sid_data <= {4'h0, v1_pw[11:8]}; end
                    5'd4:  begin sid_addr <= 5'h04; sid_data <= v1_ctrl; end
                    5'd5:  begin sid_addr <= 5'h05; sid_data <= v1_ad; end
                    5'd6:  begin sid_addr <= 5'h06; sid_data <= v1_sr; end

                    // Voice 2 (Bass)
                    5'd7:  begin sid_addr <= 5'h07; sid_data <= v2_freq[7:0]; end
                    5'd8:  begin sid_addr <= 5'h08; sid_data <= v2_freq[15:8]; end
                    5'd9:  begin sid_addr <= 5'h09; sid_data <= v2_pw[7:0]; end
                    5'd10: begin sid_addr <= 5'h0A; sid_data <= {4'h0, v2_pw[11:8]}; end
                    5'd11: begin sid_addr <= 5'h0B; sid_data <= v2_ctrl; end
                    5'd12: begin sid_addr <= 5'h0C; sid_data <= v2_ad; end
                    5'd13: begin sid_addr <= 5'h0D; sid_data <= v2_sr; end

                    // Voice 3 (Drums)
                    5'd14: begin sid_addr <= 5'h0E; sid_data <= v3_freq[7:0]; end
                    5'd15: begin sid_addr <= 5'h0F; sid_data <= v3_freq[15:8]; end
                    5'd16: begin sid_addr <= 5'h10; sid_data <= 8'h00; end
                    5'd17: begin sid_addr <= 5'h11; sid_data <= 8'h00; end
                    5'd18: begin sid_addr <= 5'h12; sid_data <= v3_ctrl; end
                    5'd19: begin sid_addr <= 5'h13; sid_data <= v3_ad; end
                    5'd20: begin sid_addr <= 5'h14; sid_data <= v3_sr; end

                    // Filter & Master Volume
                    5'd21: begin sid_addr <= 5'h15; sid_data <= 8'h00; end
                    5'd22: begin sid_addr <= 5'h16; sid_data <= 8'h88; end
                    5'd23: begin sid_addr <= 5'h17; sid_data <= 8'h00; end
                    5'd24: begin sid_addr <= 5'h18; sid_data <= 8'h0F; end
                    default: ;
                endcase

                if (reg_burst_idx == 5'd24) begin
                    burst_active <= 1'b0;
                end else begin
                    reg_burst_idx <= reg_burst_idx + 1'b1;
                end
            end
        end
    end

endmodule
`default_nettype wire
