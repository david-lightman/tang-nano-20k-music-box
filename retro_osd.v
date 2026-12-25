// ==============================================================================
// Retro Commodore 64 HDMI OSD & Genuine Master Audio Peak Meter
// Features:
// - 100% Dynamic Folder, Track Title, and Artist read from SD Card SID25 headers
// - Graceful NO TRACKS FOUND & DEMO MODE (NO SD CARD) states
// - 4-Mode Button Legend (Volume, Folder, Track, Playback) + Mute (S1+S2)
// - TIME: MM:SS + Horizontal Position Bar
// - Real Master Audio Output Level Meter (Driven by actual audio samples)
// ==============================================================================
`default_nettype none

module retro_osd (
    input  wire        clk_pixel,
    input  wire [9:0]  cx,
    input  wire [9:0]  cy,
    input  wire [7:0]  vu_level,         // Real audio peak level (0..255)
    input  wire [3:0]  volume,           // 0..15
    input  wire [2:0]  folder_idx,       // 0..7
    input  wire [3:0]  num_folders,      // 1..8
    input  wire [3:0]  track_idx,        // 0..15
    input  wire [4:0]  num_tracks,       // 0..16
    input  wire [1:0]  mode_idx,         // 0: Vol, 1: Folder, 2: Track, 3: Play
    input  wire        is_paused,
    input  wire        is_muted,
    input  wire        sd_stream_active,
    input  wire        no_tracks,
    input  wire        sd_error,
    input  wire [7:0]  song_progress,    // 0..255
    input  wire [8:0]  elapsed_sec,      // 0..511 seconds
    output wire [5:0]  meta_addr,        // 0..31: Title, 32..63: Artist
    input  wire [6:0]  meta_char,
    output wire [2:0]  fld_char_idx,     // 0..7
    input  wire [6:0]  fld_char,
    output reg  [7:0]  red,
    output reg  [7:0]  green,
    output reg  [7:0]  blue
);

    // --------------------------------------------------------------------------
    // 1. Text Rendering Grid (45 cols x 30 rows of 16x16 pixels)
    // --------------------------------------------------------------------------
    wire [5:0] col_idx  = cx[9:4]; // 0..44
    wire [4:0] row_idx  = cy[8:4]; // 0..29
    wire [2:0] char_x   = cx[3:1]; // 0..7
    wire [2:0] char_y   = cy[3:1]; // 0..7

    // Pre-fetch metadata 1 pixel early so synchronous RAM output is ready at char_x=0
    wire [5:0] next_col = (cx[3:0] == 4'd15) ? (col_idx + 6'd1) : col_idx;
    wire [5:0] fld_sub  = next_col - 6'd13;
    wire [5:0] tit_sub  = next_col - 6'd12; // Title at Row 4, cols 12..43
    wire [5:0] art_sub  = next_col - 6'd5;  // Artist at Row 5, cols 5..36
    assign fld_char_idx = fld_sub[2:0];
    assign meta_addr    = (row_idx == 5'd4) ? {1'b0, tit_sub[4:0]} : {1'b1, art_sub[4:0]};

    // Number formatting helpers (no dividers)
    wire [6:0] vol_tens = (volume >= 4'd10) ? "1" : " ";
    wire [6:0] vol_ones = (volume >= 4'd10) ? (7'h30 + {3'd0, volume - 4'd10}) : (7'h30 + {3'd0, volume});

    wire [4:0] trk_num  = {1'b0, track_idx} + 5'd1;
    wire [6:0] trk_tens = (trk_num >= 5'd10) ? "1" : "0";
    wire [6:0] trk_ones = (trk_num >= 5'd10) ? (7'h30 + {2'd0, trk_num - 5'd10}) : (7'h30 + {2'd0, trk_num});

    // Elapsed MM:SS lookup without hardware divider
    reg [3:0] el_min;
    reg [5:0] el_sec_rem;
    always @(*) begin
        if      (elapsed_sec >= 9'd480) begin el_min = 4'd8; el_sec_rem = elapsed_sec - 9'd480; end
        else if (elapsed_sec >= 9'd420) begin el_min = 4'd7; el_sec_rem = elapsed_sec - 9'd420; end
        else if (elapsed_sec >= 9'd360) begin el_min = 4'd6; el_sec_rem = elapsed_sec - 9'd360; end
        else if (elapsed_sec >= 9'd300) begin el_min = 4'd5; el_sec_rem = elapsed_sec - 9'd300; end
        else if (elapsed_sec >= 9'd240) begin el_min = 4'd4; el_sec_rem = elapsed_sec - 9'd240; end
        else if (elapsed_sec >= 9'd180) begin el_min = 4'd3; el_sec_rem = elapsed_sec - 9'd180; end
        else if (elapsed_sec >= 9'd120) begin el_min = 4'd2; el_sec_rem = elapsed_sec - 9'd120; end
        else if (elapsed_sec >= 9'd60)  begin el_min = 4'd1; el_sec_rem = elapsed_sec - 9'd60;  end
        else                            begin el_min = 4'd0; el_sec_rem = elapsed_sec[5:0];   end
    end

    reg [3:0] el_sec_tens;
    reg [3:0] el_sec_ones;
    always @(*) begin
        if      (el_sec_rem >= 6'd50) begin el_sec_tens = 4'd5; el_sec_ones = el_sec_rem - 6'd50; end
        else if (el_sec_rem >= 6'd40) begin el_sec_tens = 4'd4; el_sec_ones = el_sec_rem - 6'd40; end
        else if (el_sec_rem >= 6'd30) begin el_sec_tens = 4'd3; el_sec_ones = el_sec_rem - 6'd30; end
        else if (el_sec_rem >= 6'd20) begin el_sec_tens = 4'd2; el_sec_ones = el_sec_rem - 6'd20; end
        else if (el_sec_rem >= 6'd10) begin el_sec_tens = 4'd1; el_sec_ones = el_sec_rem - 6'd10; end
        else                          begin el_sec_tens = 4'd0; el_sec_ones = el_sec_rem[3:0];  end
    end

    reg [6:0] text_char;

    always @(*) begin
        text_char = " ";

        case (row_idx)
            // ------------------------------------------------------------------
            // Row 2: Title Header
            // ------------------------------------------------------------------
            5'd2: begin
                case (col_idx)
                    6'd6:  text_char = "C"; 6'd7:  text_char = "O"; 6'd8:  text_char = "M";
                    6'd9:  text_char = "M"; 6'd10: text_char = "O"; 6'd11: text_char = "D";
                    6'd12: text_char = "O"; 6'd13: text_char = "R"; 6'd14: text_char = "E";
                    6'd15: text_char = " "; 6'd16: text_char = "6"; 6'd17: text_char = "4";
                    6'd18: text_char = " "; 6'd19: text_char = "M"; 6'd20: text_char = "U";
                    6'd21: text_char = "S"; 6'd22: text_char = "I"; 6'd23: text_char = "C";
                    6'd24: text_char = " "; 6'd25: text_char = "B"; 6'd26: text_char = "O";
                    6'd27: text_char = "X";
                    default: text_char = " ";
                endcase
            end

            // ------------------------------------------------------------------
            // Row 3: Folder Name (Cols 5..25)
            // ------------------------------------------------------------------
            5'd3: begin
                if (sd_stream_active || no_tracks) begin
                    case (col_idx)
                        6'd5:  text_char = "F"; 6'd6:  text_char = "O"; 6'd7:  text_char = "L";
                        6'd8:  text_char = "D"; 6'd9:  text_char = "E"; 6'd10: text_char = "R";
                        6'd11: text_char = ":"; 6'd12: text_char = " ";
                        6'd13, 6'd14, 6'd15, 6'd16, 6'd17, 6'd18, 6'd19, 6'd20:
                            text_char = fld_char;
                        6'd22: text_char = "(";
                        6'd23: text_char = 7'h31 + {4'd0, folder_idx};
                        6'd24: text_char = "/";
                        6'd25: text_char = 7'h30 + {3'd0, num_folders};
                        6'd26: text_char = ")";
                        default: text_char = " ";
                    endcase
                end
            end

            // ------------------------------------------------------------------
            // Row 4: Dynamic Track Title (from SID25 Header) or Status
            // ------------------------------------------------------------------
            5'd4: begin
                if (no_tracks) begin
                    case (col_idx)
                        6'd5:  text_char = "N"; 6'd6:  text_char = "O"; 6'd7:  text_char = " ";
                        6'd8:  text_char = "T"; 6'd9:  text_char = "R"; 6'd10: text_char = "A";
                        6'd11: text_char = "C"; 6'd12: text_char = "K"; 6'd13: text_char = "S";
                        6'd14: text_char = " "; 6'd15: text_char = "F"; 6'd16: text_char = "O";
                        6'd17: text_char = "U"; 6'd18: text_char = "N"; 6'd19: text_char = "D";
                        default: text_char = " ";
                    endcase
                end else if (sd_stream_active) begin
                    if (col_idx == 6'd5)       text_char = "T";
                    else if (col_idx == 6'd6)  text_char = "R";
                    else if (col_idx == 6'd7)  text_char = "K";
                    else if (col_idx == 6'd8)  text_char = " ";
                    else if (col_idx == 6'd9)  text_char = trk_tens;
                    else if (col_idx == 6'd10) text_char = trk_ones;
                    else if (col_idx == 6'd11) text_char = ":";
                    else if (col_idx >= 6'd12 && col_idx <= 6'd41) text_char = meta_char;
                end else begin
                    case (col_idx)
                        6'd5:  text_char = "D"; 6'd6:  text_char = "E"; 6'd7:  text_char = "M";
                        6'd8:  text_char = "O"; 6'd9:  text_char = " "; 6'd10: text_char = "M";
                        6'd11: text_char = "O"; 6'd12: text_char = "D"; 6'd13: text_char = "E";
                        6'd14: text_char = " "; 6'd15: text_char = "("; 6'd16: text_char = "N";
                        6'd17: text_char = "O"; 6'd18: text_char = " "; 6'd19: text_char = "S";
                        6'd20: text_char = "D"; 6'd21: text_char = ")";
                        default: text_char = " ";
                    endcase
                end
            end

            // ------------------------------------------------------------------
            // Row 5: Dynamic Artist (from SID25 Header)
            // ------------------------------------------------------------------
            5'd5: begin
                if (sd_stream_active && col_idx >= 6'd5 && col_idx <= 6'd36)
                    text_char = meta_char;
            end

            // ------------------------------------------------------------------
            // Row 7: Active Mode & Volume / Mute Indicator
            // ------------------------------------------------------------------
            5'd7: begin
                case (col_idx)
                    6'd5:  text_char = "M"; 6'd6:  text_char = "O"; 6'd7:  text_char = "D";
                    6'd8:  text_char = "E"; 6'd9:  text_char = ":"; 6'd10: text_char = " ";
                    default: begin
                        if (is_muted) begin
                            case (col_idx)
                                6'd11: text_char = "M"; 6'd12: text_char = "U"; 6'd13: text_char = "T";
                                6'd14: text_char = "E"; 6'd15: text_char = "D"; 6'd16: text_char = " ";
                                6'd17: text_char = "("; 6'd18: text_char = "S"; 6'd19: text_char = "1";
                                6'd20: text_char = "+"; 6'd21: text_char = "S"; 6'd22: text_char = "2";
                                6'd23: text_char = ")";
                                default: text_char = " ";
                            endcase
                        end else begin
                            case (mode_idx)
                                2'd0: begin // VOLUME (XX/15)
                                    case (col_idx)
                                        6'd11: text_char = "V"; 6'd12: text_char = "O"; 6'd13: text_char = "L";
                                        6'd14: text_char = "U"; 6'd15: text_char = "M"; 6'd16: text_char = "E";
                                        6'd17: text_char = " "; 6'd18: text_char = "(";
                                        6'd19: text_char = vol_tens;
                                        6'd20: text_char = vol_ones;
                                        6'd21: text_char = "/"; 6'd22: text_char = "1"; 6'd23: text_char = "5";
                                        6'd24: text_char = ")";
                                        default: text_char = " ";
                                    endcase
                                end
                                2'd1: begin // FOLDER SELECT
                                    case (col_idx)
                                        6'd11: text_char = "F"; 6'd12: text_char = "O"; 6'd13: text_char = "L";
                                        6'd14: text_char = "D"; 6'd15: text_char = "E"; 6'd16: text_char = "R";
                                        6'd17: text_char = " "; 6'd18: text_char = "S"; 6'd19: text_char = "E";
                                        6'd20: text_char = "L"; 6'd21: text_char = "E"; 6'd22: text_char = "C";
                                        6'd23: text_char = "T";
                                        default: text_char = " ";
                                    endcase
                                end
                                2'd2: begin // TRACK SELECT
                                    case (col_idx)
                                        6'd11: text_char = "T"; 6'd12: text_char = "R"; 6'd13: text_char = "A";
                                        6'd14: text_char = "C"; 6'd15: text_char = "K"; 6'd16: text_char = " ";
                                        6'd17: text_char = "S"; 6'd18: text_char = "E"; 6'd19: text_char = "L";
                                        6'd20: text_char = "E"; 6'd21: text_char = "C"; 6'd22: text_char = "T";
                                        default: text_char = " ";
                                    endcase
                                end
                                default: begin // PLAYBACK
                                    case (col_idx)
                                        6'd11: text_char = "P"; 6'd12: text_char = "L"; 6'd13: text_char = "A";
                                        6'd14: text_char = "Y"; 6'd15: text_char = " ";
                                        6'd16: text_char = is_paused ? "P" : "O";
                                        6'd17: text_char = is_paused ? "A" : "N";
                                        6'd18: text_char = is_paused ? "U" : " ";
                                        6'd19: text_char = is_paused ? "S" : " ";
                                        6'd20: text_char = is_paused ? "E" : " ";
                                        6'd21: text_char = is_paused ? "D" : " ";
                                        default: text_char = " ";
                                    endcase
                                end
                            endcase
                        end
                    end
                endcase
            end

            // ------------------------------------------------------------------
            // Row 9: Live Button Legend
            // ------------------------------------------------------------------
            5'd9: begin
                case (mode_idx)
                    2'd0: begin // [S1] VOL - | [S2] VOL +
                        case (col_idx)
                            6'd5:  text_char = "["; 6'd6:  text_char = "S"; 6'd7:  text_char = "1"; 6'd8:  text_char = "]";
                            6'd9:  text_char = " "; 6'd10: text_char = "V"; 6'd11: text_char = "O"; 6'd12: text_char = "L";
                            6'd13: text_char = " "; 6'd14: text_char = "-";
                            6'd20: text_char = "|";
                            6'd25: text_char = "["; 6'd26: text_char = "S"; 6'd27: text_char = "2"; 6'd28: text_char = "]";
                            6'd29: text_char = " "; 6'd30: text_char = "V"; 6'd31: text_char = "O"; 6'd32: text_char = "L";
                            6'd33: text_char = " "; 6'd34: text_char = "+";
                            default: text_char = " ";
                        endcase
                    end
                    2'd1: begin // [S1] PREV FLD | [S2] NEXT FLD
                        case (col_idx)
                            6'd5:  text_char = "["; 6'd6:  text_char = "S"; 6'd7:  text_char = "1"; 6'd8:  text_char = "]";
                            6'd9:  text_char = " "; 6'd10: text_char = "P"; 6'd11: text_char = "R"; 6'd12: text_char = "E";
                            6'd13: text_char = "V"; 6'd14: text_char = " "; 6'd15: text_char = "F"; 6'd16: text_char = "L";
                            6'd17: text_char = "D";
                            6'd20: text_char = "|";
                            6'd25: text_char = "["; 6'd26: text_char = "S"; 6'd27: text_char = "2"; 6'd28: text_char = "]";
                            6'd29: text_char = " "; 6'd30: text_char = "N"; 6'd31: text_char = "E"; 6'd32: text_char = "X";
                            6'd33: text_char = "T"; 6'd34: text_char = " "; 6'd35: text_char = "F"; 6'd36: text_char = "L";
                            6'd37: text_char = "D";
                            default: text_char = " ";
                        endcase
                    end
                    2'd2: begin // [S1] PREV TRK | [S2] NEXT TRK
                        case (col_idx)
                            6'd5:  text_char = "["; 6'd6:  text_char = "S"; 6'd7:  text_char = "1"; 6'd8:  text_char = "]";
                            6'd9:  text_char = " "; 6'd10: text_char = "P"; 6'd11: text_char = "R"; 6'd12: text_char = "E";
                            6'd13: text_char = "V"; 6'd14: text_char = " "; 6'd15: text_char = "T"; 6'd16: text_char = "R";
                            6'd17: text_char = "K";
                            6'd20: text_char = "|";
                            6'd25: text_char = "["; 6'd26: text_char = "S"; 6'd27: text_char = "2"; 6'd28: text_char = "]";
                            6'd29: text_char = " "; 6'd30: text_char = "N"; 6'd31: text_char = "E"; 6'd32: text_char = "X";
                            6'd33: text_char = "T"; 6'd34: text_char = " "; 6'd35: text_char = "T"; 6'd36: text_char = "R";
                            6'd37: text_char = "K";
                            default: text_char = " ";
                        endcase
                    end
                    default: begin // [S1] RESET | [S2] PAUSE / PLAY
                        case (col_idx)
                            6'd5:  text_char = "["; 6'd6:  text_char = "S"; 6'd7:  text_char = "1"; 6'd8:  text_char = "]";
                            6'd9:  text_char = " "; 6'd10: text_char = "R"; 6'd11: text_char = "E"; 6'd12: text_char = "S";
                            6'd13: text_char = "E"; 6'd14: text_char = "T";
                            6'd20: text_char = "|";
                            6'd25: text_char = "["; 6'd26: text_char = "S"; 6'd27: text_char = "2"; 6'd28: text_char = "]";
                            6'd29: text_char = " "; 6'd30: text_char = "P";
                            6'd31: text_char = is_paused ? "L" : "A";
                            6'd32: text_char = is_paused ? "A" : "U";
                            6'd33: text_char = is_paused ? "Y" : "S";
                            6'd34: text_char = is_paused ? " " : "E";
                            default: text_char = " ";
                        endcase
                    end
                endcase
            end

            // ------------------------------------------------------------------
            // Row 11: Guidance
            // ------------------------------------------------------------------
            5'd11: begin
                case (col_idx)
                    6'd5:  text_char = "H"; 6'd6:  text_char = "O"; 6'd7:  text_char = "L"; 6'd8:  text_char = "D";
                    6'd9:  text_char = " "; 6'd10: text_char = "S"; 6'd11: text_char = "1"; 6'd12: text_char = "/";
                    6'd13: text_char = "S"; 6'd14: text_char = "2"; 6'd15: text_char = ":"; 6'd16: text_char = "M";
                    6'd17: text_char = "O"; 6'd18: text_char = "D"; 6'd19: text_char = "E"; 6'd20: text_char = " ";
                    6'd21: text_char = "|"; 6'd22: text_char = " "; 6'd23: text_char = "S"; 6'd24: text_char = "1";
                    6'd25: text_char = "+"; 6'd26: text_char = "S"; 6'd27: text_char = "2"; 6'd28: text_char = ":";
                    6'd29: text_char = "M"; 6'd30: text_char = "U"; 6'd31: text_char = "T"; 6'd32: text_char = "E";
                    default: text_char = " ";
                endcase
            end

            // ------------------------------------------------------------------
            // Row 13: Real Master VU Meter Labels
            // ------------------------------------------------------------------
            5'd13: begin
                case (col_idx)
                    6'd10: text_char = "L"; 6'd11: text_char = "E"; 6'd12: text_char = "F"; 6'd13: text_char = "T";
                    6'd14: text_char = " "; 6'd15: text_char = "C"; 6'd16: text_char = "H"; 6'd17: text_char = "A";
                    6'd18: text_char = "N"; 6'd19: text_char = "N"; 6'd20: text_char = "E"; 6'd21: text_char = "L";
                    6'd26: text_char = "R"; 6'd27: text_char = "I"; 6'd28: text_char = "G"; 6'd29: text_char = "H";
                    6'd30: text_char = "T"; 6'd31: text_char = " "; 6'd32: text_char = "C"; 6'd33: text_char = "H";
                    6'd34: text_char = "A"; 6'd35: text_char = "N"; 6'd36: text_char = "N"; 6'd37: text_char = "E";
                    6'd38: text_char = "L";
                    default: text_char = " ";
                endcase
            end

            // ------------------------------------------------------------------
            // Row 24: TIME: MM:SS (Cols 6..15)
            // ------------------------------------------------------------------
            5'd24: begin
                case (col_idx)
                    6'd6:  text_char = "T"; 6'd7:  text_char = "I"; 6'd8:  text_char = "M";
                    6'd9:  text_char = "E"; 6'd10: text_char = ":"; 6'd11: text_char = " ";
                    6'd12: text_char = 7'h30 + {3'd0, el_min};
                    6'd13: text_char = ":";
                    6'd14: text_char = 7'h30 + {3'd0, el_sec_tens};
                    6'd15: text_char = 7'h30 + {3'd0, el_sec_ones};
                    default: text_char = " ";
                endcase
            end

            // ------------------------------------------------------------------
            // Row 26: Audio Source / SD Card Status
            // ------------------------------------------------------------------
            5'd26: begin
                case (col_idx)
                    6'd14: text_char = "S"; 6'd15: text_char = "O"; 6'd16: text_char = "U";
                    6'd17: text_char = "R"; 6'd18: text_char = "C"; 6'd19: text_char = "E";
                    6'd20: text_char = ":"; 6'd21: text_char = " ";
                    6'd22: text_char = sd_stream_active ? "S" : (no_tracks ? "E" : "D");
                    6'd23: text_char = sd_stream_active ? "D" : (no_tracks ? "M" : "E");
                    6'd24: text_char = sd_stream_active ? " " : (no_tracks ? "P" : "M");
                    6'd25: text_char = sd_stream_active ? "C" : (no_tracks ? "T" : "O");
                    6'd26: text_char = sd_stream_active ? "A" : (no_tracks ? "Y" : " ");
                    6'd27: text_char = sd_stream_active ? "R" : (no_tracks ? " " : " ");
                    6'd28: text_char = sd_stream_active ? "D" : " ";
                    default: text_char = " ";
                endcase
            end

            default: text_char = " ";
        endcase
    end

    // Font ROM Lookup
    wire [7:0] font_bits;
    font_rom u_font (
        .char_code(text_char),
        .row      (char_y),
        .data     (font_bits)
    );
    wire is_text_pixel = font_bits[3'd7 - char_x];

    // --------------------------------------------------------------------------
    // 2. Geometry Layout (720x480)
    // --------------------------------------------------------------------------
    wire is_border     = (cx < 10'd24) || (cx >= 10'd696) || (cy < 10'd20) || (cy >= 10'd460);
    wire is_chamber    = (cx >= 10'd48 && cx <= 10'd672) && (cy >= 10'd24 && cy <= 10'd456);
    wire is_cham_border= (cx == 10'd48 || cx == 10'd672 || cy == 10'd24 || cy == 10'd456);

    // Volume Fill Bar: Row 7, right of text (X: 460..614, Y: 114..124)
    wire [9:0] vol_fill_end = 10'd462 + {3'd0, volume, 3'd0} + {5'd0, volume, 1'b0};
    wire is_vol_frame = (cx >= 10'd460 && cx <= 10'd614) && (cy >= 10'd114 && cy <= 10'd124);
    wire is_vol_fill  = !is_muted && (volume > 4'd0) &&
                        (cx >= 10'd462 && cx < vol_fill_end) &&
                        (cy >= 10'd116 && cy <= 10'd122);

    // Song TIME Bar: Row 24, right of TIME: MM:SS (X: 280..539, Y: 386..396)
    wire [9:0] prog_fill_end = 10'd282 + {2'd0, song_progress};
    wire is_prog_frame = (cx >= 10'd280 && cx <= 10'd539) && (cy >= 10'd386 && cy <= 10'd396);
    wire is_prog_fill  = sd_stream_active && (song_progress > 8'd0) &&
                         (cx >= 10'd282 && cx < prog_fill_end) &&
                         (cy >= 10'd388 && cy <= 10'd394);

    // --------------------------------------------------------------------------
    // 3. True Master Audio Stereo Level Meters (Y: 232..375, 16 x 9px segments)
    // --------------------------------------------------------------------------
    wire is_left_col  = (cx >= 10'd180 && cx <= 10'd300) && (cy >= 10'd232 && cy <= 10'd375);
    wire is_right_col = (cx >= 10'd420 && cx <= 10'd540) && (cy >= 10'd232 && cy <= 10'd375);

    reg [3:0] seg_idx;
    reg       is_seg_gap;
    wire [9:0] meter_y = cy - 10'd232;
    always @(*) begin
        if      (meter_y < 10'd9)   begin seg_idx = 4'd15; is_seg_gap = (meter_y >= 10'd7);   end
        else if (meter_y < 10'd18)  begin seg_idx = 4'd14; is_seg_gap = (meter_y >= 10'd16);  end
        else if (meter_y < 10'd27)  begin seg_idx = 4'd13; is_seg_gap = (meter_y >= 10'd25);  end
        else if (meter_y < 10'd36)  begin seg_idx = 4'd12; is_seg_gap = (meter_y >= 10'd34);  end
        else if (meter_y < 10'd45)  begin seg_idx = 4'd11; is_seg_gap = (meter_y >= 10'd43);  end
        else if (meter_y < 10'd54)  begin seg_idx = 4'd10; is_seg_gap = (meter_y >= 10'd52);  end
        else if (meter_y < 10'd63)  begin seg_idx = 4'd9;  is_seg_gap = (meter_y >= 10'd61);  end
        else if (meter_y < 10'd72)  begin seg_idx = 4'd8;  is_seg_gap = (meter_y >= 10'd70);  end
        else if (meter_y < 10'd81)  begin seg_idx = 4'd7;  is_seg_gap = (meter_y >= 10'd79);  end
        else if (meter_y < 10'd90)  begin seg_idx = 4'd6;  is_seg_gap = (meter_y >= 10'd88);  end
        else if (meter_y < 10'd99)  begin seg_idx = 4'd5;  is_seg_gap = (meter_y >= 10'd97);  end
        else if (meter_y < 10'd108) begin seg_idx = 4'd4;  is_seg_gap = (meter_y >= 10'd106); end
        else if (meter_y < 10'd117) begin seg_idx = 4'd3;  is_seg_gap = (meter_y >= 10'd115); end
        else if (meter_y < 10'd126) begin seg_idx = 4'd2;  is_seg_gap = (meter_y >= 10'd124); end
        else if (meter_y < 10'd135) begin seg_idx = 4'd1;  is_seg_gap = (meter_y >= 10'd133); end
        else                        begin seg_idx = 4'd0;  is_seg_gap = (meter_y >= 10'd142); end
    end

    wire [4:0] active_segs = (vu_level == 8'd0) ? 5'd0 : ({1'b0, vu_level[7:4]} + 5'd1);
    wire is_meter_lit   = (is_left_col || is_right_col) && !is_seg_gap && ({1'b0, seg_idx} < active_segs);
    wire is_meter_unlit = (is_left_col || is_right_col) && !is_seg_gap;

    reg [7:0] seg_red, seg_green, seg_blue;
    always @(*) begin
        if (seg_idx >= 4'd13) begin
            seg_red = 8'hFF; seg_green = 8'h20; seg_blue = 8'h20;
        end else if (seg_idx >= 4'd9) begin
            seg_red = 8'hFF; seg_green = 8'hC0; seg_blue = 8'h00;
        end else begin
            seg_red = 8'h20; seg_green = 8'hE8; seg_blue = 8'h40;
        end
    end

    // --------------------------------------------------------------------------
    // 4. Pixel Color Composition
    // --------------------------------------------------------------------------
    always @(posedge clk_pixel) begin
        if (is_text_pixel) begin
            red <= 8'hFF; green <= 8'hFF; blue <= 8'hA0;
        end else if (is_meter_lit) begin
            red <= seg_red; green <= seg_green; blue <= seg_blue;
        end else if (is_meter_unlit) begin
            red <= 8'h10; green <= 8'h1C; blue <= 8'h28;
        end else if (is_vol_fill) begin
            red <= 8'h40; green <= 8'hE0; blue <= 8'hD0;
        end else if (is_vol_frame) begin
            red <= 8'h20; green <= 8'h40; blue <= 8'h70;
        end else if (is_prog_fill) begin
            red <= 8'h50; green <= 8'hD8; blue <= 8'h80;
        end else if (is_prog_frame) begin
            red <= 8'h20; green <= 8'h40; blue <= 8'h70;
        end else if (is_cham_border) begin
            red <= 8'hE0; green <= 8'hE0; blue <= 8'hE0;
        end else if (is_chamber) begin
            red <= 8'h10; green <= 8'h10; blue <= 8'h38;
        end else if (is_border) begin
            red <= 8'h20; green <= 8'h20; blue <= 8'h80;
        end else begin
            red <= 8'h38; green <= 8'h38; blue <= 8'hB0;
        end
    end

endmodule
`default_nettype wire
