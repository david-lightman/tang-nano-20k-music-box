// ==============================================================================
// MicroSD (TF Card) FAT32 Dynamic Folder & SID25 Streaming Engine
// Target: Gowin GW2AR-LV18QN88C8/I7 (Sipeed Tang Nano 20K)
//
// Features:
// - Full SD SPI initialization (CMD0, CMD8, ACMD41, CMD58 SDHC detection)
// - Synchronous 512-byte BSRAM sector buffer
// - Dynamic FAT32 Root & Subdirectory scanner (up to 8 folders, 16 .BIN/folder)
// - Filters out macOS hidden files (._*, .Spotlight-V100, .fseventsd, .Trashes)
// - Extracts active Track Title (32B) & Artist (32B) directly from SID25 header
// - Graceful NO TRACKS FOUND state when folder/card has no .BIN files
// - 50.000 Hz 25-byte/frame streaming directly to MOS6581 registers
// ==============================================================================
`default_nettype none

module sd_card_stream (
    input  wire        clk,             // 27 MHz pixel/system clock
    input  wire        reset,           // Active high reset
    input  wire [2:0]  folder_idx,      // Selected folder index (0..7)
    input  wire [3:0]  track_idx,       // Selected track index (0..15)
    input  wire        folder_changed,  // 1-cycle pulse when folder changes
    input  wire        track_changed,   // 1-cycle pulse when track changes
    input  wire        is_paused,       // 1 = Pause playback

    // MicroSD Hardware SPI Pins
    output reg         sd_cs_n,
    output reg         sd_mosi,
    output reg         sd_sck,
    input  wire        sd_miso,

    // SID Register Stream Output
    output reg         sd_stream_active,// 1 = Streaming real SID25 file from SD
    output reg         track_finished,  // 1-cycle pulse when track reaches end
    output reg  [4:0]  sid_addr,
    output reg  [7:0]  sid_data,
    output reg         sid_n_cs,
    output reg         sid_rw,

    // Dynamic Metadata & Status Outputs for OSD / Button Controller
    output reg  [3:0]  num_folders,     // 1..8
    output reg  [4:0]  num_tracks,      // 0..16
    output reg         no_tracks,       // 1 = SD mounted, 0 .BIN tracks in folder
    output reg         sd_ready,        // 1 = Card initialized & FAT32 mounted
    output reg         sd_reading,      // 1 = Actively reading SPI sectors
    output reg         sd_error,        // 1 = Init/read error or card absent
    output reg  [7:0]  song_progress,   // 0..255 song playback progress
    output reg  [8:0]  elapsed_sec,     // Elapsed seconds in current track

    // Metadata read ports for retro_osd
    input  wire [5:0]  meta_addr,       // 0..31: Title, 32..63: Artist
    output reg  [6:0]  meta_char,
    input  wire [2:0]  fld_char_idx,    // 0..7 char index of active folder name
    output reg  [6:0]  fld_char
);

    // --------------------------------------------------------------------------
    // 1. 50.000 Hz PAL Frame Tick (27,000,000 / 540,000 = 50.000 Hz)
    // --------------------------------------------------------------------------
    reg [19:0] cnt_50hz = 20'd0;
    reg        tick_50hz = 1'b0;
    always @(posedge clk or posedge reset) begin
        if (reset) begin
            cnt_50hz  <= 20'd0;
            tick_50hz <= 1'b0;
        end else if (cnt_50hz >= 20'd539999) begin
            cnt_50hz  <= 20'd0;
            tick_50hz <= 1'b1;
        end else begin
            cnt_50hz  <= cnt_50hz + 1'b1;
            tick_50hz <= 1'b0;
        end
    end

    // Latch 1-cycle folder_changed / track_changed pulses
    reg folder_changed_latched = 1'b0;
    reg track_changed_latched  = 1'b0;
    reg clear_folder_latch     = 1'b0;
    reg clear_track_latch      = 1'b0;
    always @(posedge clk or posedge reset) begin
        if (reset) begin
            folder_changed_latched <= 1'b0;
            track_changed_latched  <= 1'b0;
        end else begin
            if (folder_changed)
                folder_changed_latched <= 1'b1;
            else if (clear_folder_latch)
                folder_changed_latched <= 1'b0;

            if (track_changed)
                track_changed_latched <= 1'b1;
            else if (clear_track_latch)
                track_changed_latched <= 1'b0;
        end
    end

    // --------------------------------------------------------------------------
    // 2. SPI Clock Generator: ~198 kHz SCK for Init, 1.68 MHz SCK for Streaming
    // --------------------------------------------------------------------------
    reg [6:0] clk_div = 7'd0;
    reg       spi_tick = 1'b0;
    wire [6:0] div_target = sd_ready ? 7'd7 : 7'd67;

    always @(posedge clk or posedge reset) begin
        if (reset) begin
            clk_div  <= 7'd0;
            spi_tick <= 1'b0;
        end else if (clk_div >= div_target) begin
            clk_div  <= 7'd0;
            spi_tick <= 1'b1;
        end else begin
            clk_div  <= clk_div + 1'b1;
            spi_tick <= 1'b0;
        end
    end

    // --------------------------------------------------------------------------
    // 3. SPI Byte Transceiver
    // --------------------------------------------------------------------------
    reg [7:0] tx_data = 8'hFF;
    reg [7:0] rx_data = 8'hFF;
    reg [3:0] bit_cnt = 4'd0;
    reg       byte_start = 1'b0;
    reg       byte_done  = 1'b0;
    reg       sck_reg    = 1'b0;

    always @(posedge clk or posedge reset) begin
        if (reset) begin
            sd_sck    <= 1'b0;
            sd_mosi   <= 1'b1;
            bit_cnt   <= 4'd0;
            byte_done <= 1'b0;
            sck_reg   <= 1'b0;
            rx_data   <= 8'hFF;
        end else if (spi_tick) begin
            byte_done <= 1'b0;
            if (byte_start) begin
                bit_cnt <= 4'd8;
                sck_reg <= 1'b0;
                sd_sck  <= 1'b0;
                sd_mosi <= tx_data[7];
            end else if (bit_cnt > 4'd0) begin
                if (!sck_reg) begin
                    sck_reg <= 1'b1;
                    sd_sck  <= 1'b1;
                    rx_data <= {rx_data[6:0], sd_miso};
                end else begin
                    sck_reg <= 1'b0;
                    sd_sck  <= 1'b0;
                    bit_cnt <= bit_cnt - 1'b1;
                    if (bit_cnt > 4'd1) begin
                        sd_mosi <= tx_data[bit_cnt - 2];
                    end else begin
                        sd_mosi   <= 1'b1;
                        byte_done <= 1'b1;
                    end
                end
            end else begin
                sd_sck <= 1'b0;
            end
        end
    end

    // --------------------------------------------------------------------------
    // 4. Synchronous Single-Port 512x8 BSRAM Sector Buffer + Metadata Memories
    // --------------------------------------------------------------------------
    reg [7:0] sec_buf [0:511];
    reg       sec_we   = 1'b0;
    reg [8:0] sec_addr = 9'd0;
    reg [7:0] sec_wdata = 8'd0;
    reg [7:0] sec_rdata = 8'd0;

    always @(posedge clk) begin
        if (sec_we)
            sec_buf[sec_addr] <= sec_wdata;
        sec_rdata <= sec_buf[sec_addr];
    end

    reg [7:0] frame_regs [0:24];

    // Active Track Title (0..31) & Artist (32..63)
    reg [6:0] meta_mem [0:63];
    reg       meta_we   = 1'b0;
    reg [5:0] meta_waddr = 6'd0;
    reg [6:0] meta_wdata = 7'd32;
    always @(posedge clk) begin
        if (meta_we)
            meta_mem[meta_waddr] <= meta_wdata;
        meta_char <= meta_mem[meta_addr];
    end

    // Folder Names (8 folders x 8 chars)
    reg [6:0] folder_names [0:63]; // {folder_idx[2:0], char_idx[2:0]}
    reg       fld_we   = 1'b0;
    reg [5:0] fld_waddr = 6'd0;
    reg [6:0] fld_wdata = 7'd32;
    always @(posedge clk) begin
        if (fld_we)
            folder_names[fld_waddr] <= fld_wdata;
        fld_char <= folder_names[{folder_idx, fld_char_idx}];
    end

    // --------------------------------------------------------------------------
    // 5. SID Register Burst Writer (Runs at 27 MHz on 50 Hz tick)
    // --------------------------------------------------------------------------
    reg       trigger_sid_burst = 1'b0;
    reg       burst_active      = 1'b0;
    reg [4:0] burst_idx         = 5'd0;

    always @(posedge clk or posedge reset) begin
        if (reset) begin
            sid_addr     <= 5'd0;
            sid_data     <= 8'd0;
            sid_n_cs     <= 1'b1;
            sid_rw       <= 1'b1;
            burst_active <= 1'b0;
            burst_idx    <= 5'd0;
        end else begin
            sid_n_cs <= 1'b1;
            sid_rw   <= 1'b1;
            if (trigger_sid_burst && sd_stream_active) begin
                burst_active <= 1'b1;
                burst_idx    <= 5'd0;
            end else if (burst_active) begin
                sid_n_cs <= 1'b0;
                sid_rw   <= 1'b0;
                sid_addr <= burst_idx;
                sid_data <= frame_regs[burst_idx];
                if (burst_idx == 5'd24)
                    burst_active <= 1'b0;
                else
                    burst_idx <= burst_idx + 1'b1;
            end
        end
    end

    // --------------------------------------------------------------------------
    // 6. Main SD Init + FAT32 Folder/Track Discovery + Streaming FSM
    // --------------------------------------------------------------------------
    localparam [4:0]
        ST_POWER_UP    = 5'd0,
        ST_DUMMY_CLK   = 5'd1,
        ST_CS_GAP      = 5'd2,
        ST_SEND_CMD    = 5'd3,
        ST_WAIT_R1     = 5'd4,
        ST_READ_EXTRA  = 5'd5,
        ST_RD_START    = 5'd6,
        ST_RD_WAIT_FE  = 5'd7,
        ST_RD_DATA     = 5'd8,
        ST_RD_CRC      = 5'd9,
        ST_PARSE_MBR   = 5'd10,
        ST_PARSE_VBR   = 5'd11,
        ST_SCAN_ROOT   = 5'd12,
        ST_START_FLD   = 5'd13,
        ST_SCAN_FLD    = 5'd14,
        ST_LOAD_TRACK  = 5'd15,
        ST_PARSE_HDR   = 5'd16,
        ST_FILL_FRAME  = 5'd17,
        ST_NEXT_CLUS   = 5'd18,
        ST_WAIT_TICK   = 5'd19,
        ST_NO_TRACK    = 5'd20,
        ST_ERROR       = 5'd21;

    localparam [3:0]
        INIT_CMD0   = 4'd0,
        INIT_CMD8   = 4'd1,
        INIT_CMD55  = 4'd2,
        INIT_ACMD41 = 4'd3,
        INIT_CMD58  = 4'd4,
        INIT_DONE   = 4'd5;

    reg [4:0]  state     = ST_POWER_UP;
    reg [4:0]  ret_state = ST_PARSE_MBR;
    reg [3:0]  init_step = INIT_CMD0;

    reg [15:0] timer = 16'd0;
    reg [2:0]  cmd_byte_idx = 3'd0;
    reg [47:0] cmd_frame = 48'd0;
    reg [9:0]  byte_counter = 10'd0;
    reg [15:0] timeout = 16'd0;
    reg [31:0] extra_bytes = 32'd0;
    reg        is_sdhc = 1'b0;

    // FAT32 Metadata
    reg [31:0] target_lba     = 32'd0;
    reg [31:0] vbr_lba        = 32'd0;
    reg [31:0] fat_start_lba  = 32'd0;
    reg [31:0] data_start_lba = 32'd0;
    reg [31:0] sec_per_fat    = 32'd0;
    reg [31:0] root_clus      = 32'd0;
    reg [15:0] rsvd_sec       = 16'd0;
    reg [7:0]  sec_per_clus   = 8'd0;
    reg [7:0]  num_fats       = 8'd0;
    reg [7:0]  dir_sec_idx    = 8'd0;
    reg [3:0]  dir_entry_idx  = 4'd0;
    reg [6:0]  parse_step     = 7'd0;
    reg [31:0] tmp32          = 32'd0;
    reg [1:0]  ram_wait       = 2'd0;
    reg        spi_armed      = 1'b0;
    reg [3:0]  cmd0_retries   = 4'd0;

    // Directory Entry Scratch
    reg [7:0]  entry_name [0:10];
    reg [7:0]  entry_attr = 8'd0;
    reg        root_has_bins = 1'b0;
    reg [2:0]  sub_cnt       = 3'd0; // 0..7 subfolders

    // Folder Table (up to 8 folders)
    reg [31:0] folder_cluster [0:7];

    // Track Table (up to 16 tracks in active folder)
    reg [31:0] track_cluster [0:15];

    // Streaming State
    reg [31:0] cur_cluster  = 32'd0;
    reg [7:0]  clus_sec     = 8'd0;
    reg [31:0] total_frames = 32'd0;
    reg [31:0] frame_idx    = 32'd0;
    reg [23:0] prog_step    = 24'd1;
    reg [23:0] prog_cnt     = 24'd0;
    reg [5:0]  sec_50_cnt   = 6'd0;
    reg [9:0]  byte_ptr     = 10'd0;
    reg [4:0]  reg_fill_idx = 5'd0;

    wire [31:0] cmd_addr = is_sdhc ? target_lba : {target_lba[22:0], 9'd0};
    wire [8:0]  dir_off  = {dir_entry_idx, 5'd0};
    wire [8:0]  fat_off  = {cur_cluster[6:0], 2'b00};

    // Valid name check: ignore empty(0x00), deleted(0xE5), dot('.'), macOS AppleDouble('_'),
    // Hidden(0x02), System(0x04), VolumeID(0x08), and legacy INDEX.BIN
    wire valid_first_char = (entry_name[0] != 8'h00) && (entry_name[0] != 8'hE5) &&
                            (entry_name[0] != ".")   && (entry_name[0] != "_");
    wire is_bin_ext       = (entry_name[8] == "B") && (entry_name[9] == "I") && (entry_name[10] == "N");
    wire is_index_bin     = (entry_name[0] == "I") && (entry_name[1] == "N") && (entry_name[2] == "D") &&
                            (entry_name[3] == "E") && (entry_name[4] == "X") && (entry_name[5] == " ");
    wire is_bin_file      = valid_first_char && ((entry_attr & 8'h1E) == 8'h00) && is_bin_ext && !is_index_bin;
    wire is_subdir        = valid_first_char && ((entry_attr & 8'h1E) == 8'h10);

    integer i;

    always @(posedge clk or posedge reset) begin
        if (reset) begin
            state                  <= ST_POWER_UP;
            init_step              <= INIT_CMD0;
            timer                  <= 16'd0;
            sd_cs_n                <= 1'b1;
            sd_ready               <= 1'b0;
            sd_reading             <= 1'b0;
            sd_error               <= 1'b0;
            no_tracks              <= 1'b0;
            sd_stream_active       <= 1'b0;
            track_finished         <= 1'b0;
            num_folders            <= 4'd1;
            num_tracks             <= 5'd0;
            song_progress          <= 8'd0;
            elapsed_sec            <= 9'd0;
            prog_step              <= 24'd1;
            prog_cnt               <= 24'd0;
            sec_50_cnt             <= 6'd0;
            byte_start             <= 1'b0;
            is_sdhc                <= 1'b0;
            trigger_sid_burst      <= 1'b0;
            clear_folder_latch     <= 1'b0;
            clear_track_latch      <= 1'b0;
            sec_we                 <= 1'b0;
            sec_addr               <= 9'd0;
            meta_we                <= 1'b0;
            fld_we                 <= 1'b0;
            parse_step             <= 7'd0;
            ram_wait               <= 2'd0;
            spi_armed              <= 1'b0;
            cmd0_retries           <= 4'd0;
            root_has_bins          <= 1'b0;
            sub_cnt                <= 3'd0;
            for (i = 0; i < 8; i = i + 1)
                folder_cluster[i] <= 32'd0;
            for (i = 0; i < 16; i = i + 1)
                track_cluster[i]  <= 32'd0;
        end else begin
            trigger_sid_burst  <= 1'b0;
            track_finished     <= 1'b0;
            clear_folder_latch <= 1'b0;
            clear_track_latch  <= 1'b0;
            sec_we             <= 1'b0;
            meta_we            <= 1'b0;
            fld_we             <= 1'b0;

            case (state)
                // --------------------------------------------------------------
                // Fast 27 MHz BSRAM Parsing & Streaming States
                // --------------------------------------------------------------
                ST_WAIT_TICK: begin
                    sd_reading <= 1'b0;
                    if (folder_changed_latched) begin
                        clear_folder_latch <= 1'b1;
                        clear_track_latch  <= 1'b1;
                        state <= ST_START_FLD;
                    end else if (track_changed_latched) begin
                        clear_track_latch <= 1'b1;
                        state <= ST_LOAD_TRACK;
                    end else if (tick_50hz && !is_paused) begin
                        trigger_sid_burst <= 1'b1;
                        if (frame_idx + 32'd1 >= total_frames) begin
                            track_finished <= 1'b1;
                            state          <= ST_NO_TRACK; // Wait for button_ctrl track_changed pulse
                        end else begin
                            frame_idx <= frame_idx + 32'd1;
                            if (prog_cnt + 24'd1 >= prog_step) begin
                                prog_cnt <= 24'd0;
                                if (song_progress < 8'd255)
                                    song_progress <= song_progress + 8'd1;
                            end else begin
                                prog_cnt <= prog_cnt + 24'd1;
                            end
                            if (sec_50_cnt >= 6'd49) begin
                                sec_50_cnt  <= 6'd0;
                                elapsed_sec <= elapsed_sec + 9'd1;
                            end else begin
                                sec_50_cnt <= sec_50_cnt + 6'd1;
                            end
                            reg_fill_idx <= 5'd0;
                            ram_wait     <= 2'd0;
                            state        <= ST_FILL_FRAME;
                        end
                    end
                end

                ST_FILL_FRAME: begin
                    if (folder_changed_latched) begin
                        clear_folder_latch <= 1'b1;
                        clear_track_latch  <= 1'b1;
                        state <= ST_START_FLD;
                    end else if (track_changed_latched) begin
                        clear_track_latch <= 1'b1;
                        state <= ST_LOAD_TRACK;
                    end else if (byte_ptr >= 10'd512) begin
                        ram_wait <= 2'd0;
                        if ({1'b0, clus_sec} + 9'd1 < {1'b0, sec_per_clus}) begin
                            clus_sec   <= clus_sec + 8'd1;
                            target_lba <= data_start_lba + ((cur_cluster - 32'd2) * {24'd0, sec_per_clus}) + {24'd0, clus_sec} + 32'd1;
                            byte_ptr   <= 10'd0;
                            ret_state  <= ST_FILL_FRAME;
                            state      <= ST_RD_START;
                        end else begin
                            target_lba <= fat_start_lba + {7'd0, cur_cluster[31:7]};
                            parse_step <= 7'd0;
                            ram_wait   <= 2'd0;
                            ret_state  <= ST_NEXT_CLUS;
                            state      <= ST_RD_START;
                        end
                    end else if (reg_fill_idx < 5'd25) begin
                        if (ram_wait == 2'd0) begin
                            sec_addr <= byte_ptr[8:0];
                            ram_wait <= 2'd1;
                        end else if (ram_wait == 2'd1) begin
                            ram_wait <= 2'd2;
                        end else begin
                            frame_regs[reg_fill_idx] <= sec_rdata;
                            byte_ptr     <= byte_ptr + 10'd1;
                            reg_fill_idx <= reg_fill_idx + 5'd1;
                            ram_wait     <= 2'd0;
                        end
                    end else begin
                        state <= ST_WAIT_TICK;
                    end
                end

                ST_PARSE_MBR: begin
                    if (ram_wait == 2'd0) begin
                        case (parse_step[2:0])
                            3'd0: sec_addr <= 9'd0;
                            3'd1: sec_addr <= 9'd454;
                            3'd2: sec_addr <= 9'd455;
                            3'd3: sec_addr <= 9'd456;
                            default: sec_addr <= 9'd457;
                        endcase
                        ram_wait <= 2'd1;
                    end else if (ram_wait == 2'd1) begin
                        ram_wait <= 2'd2;
                    end else begin
                        ram_wait <= 2'd0;
                        case (parse_step[2:0])
                            3'd0: begin
                                if (sec_rdata == 8'hEB || sec_rdata == 8'hE9) begin
                                    vbr_lba    <= 32'd0;
                                    parse_step <= 7'd0;
                                    state      <= ST_PARSE_VBR;
                                end else begin
                                    parse_step <= 7'd1;
                                end
                            end
                            3'd1: begin tmp32[7:0]   <= sec_rdata; parse_step <= 7'd2; end
                            3'd2: begin tmp32[15:8]  <= sec_rdata; parse_step <= 7'd3; end
                            3'd3: begin tmp32[23:16] <= sec_rdata; parse_step <= 7'd4; end
                            default: begin
                                vbr_lba    <= {sec_rdata, tmp32[23:0]};
                                target_lba <= {sec_rdata, tmp32[23:0]};
                                parse_step <= 7'd0;
                                ret_state  <= ST_PARSE_VBR;
                                state      <= ST_RD_START;
                            end
                        endcase
                    end
                end

                ST_PARSE_VBR: begin
                    if (ram_wait == 2'd0) begin
                        case (parse_step[3:0])
                            4'd0: sec_addr <= 9'd13;
                            4'd1: sec_addr <= 9'd14;
                            4'd2: sec_addr <= 9'd15;
                            4'd3: sec_addr <= 9'd16;
                            4'd4: sec_addr <= 9'd36;
                            4'd5: sec_addr <= 9'd37;
                            4'd6: sec_addr <= 9'd38;
                            4'd7: sec_addr <= 9'd39;
                            4'd8: sec_addr <= 9'd44;
                            4'd9: sec_addr <= 9'd45;
                            4'd10: sec_addr <= 9'd46;
                            default: sec_addr <= 9'd47;
                        endcase
                        ram_wait <= 2'd1;
                    end else if (ram_wait == 2'd1) begin
                        ram_wait <= 2'd2;
                    end else begin
                        ram_wait <= 2'd0;
                        case (parse_step[3:0])
                            4'd0:  begin sec_per_clus <= sec_rdata; parse_step <= 7'd1; end
                            4'd1:  begin rsvd_sec[7:0] <= sec_rdata; parse_step <= 7'd2; end
                            4'd2:  begin
                                rsvd_sec[15:8] <= sec_rdata;
                                fat_start_lba  <= vbr_lba + {16'd0, sec_rdata, rsvd_sec[7:0]};
                                parse_step     <= 7'd3;
                            end
                            4'd3:  begin num_fats <= sec_rdata; parse_step <= 7'd4; end
                            4'd4:  begin sec_per_fat[7:0]   <= sec_rdata; parse_step <= 7'd5; end
                            4'd5:  begin sec_per_fat[15:8]  <= sec_rdata; parse_step <= 7'd6; end
                            4'd6:  begin sec_per_fat[23:16] <= sec_rdata; parse_step <= 7'd7; end
                            4'd7:  begin
                                sec_per_fat[31:24] <= sec_rdata;
                                data_start_lba <= fat_start_lba + ((num_fats == 8'd2) ?
                                    {sec_rdata[6:0], sec_per_fat[23:0], 1'b0} :
                                    {sec_rdata, sec_per_fat[23:0]});
                                parse_step <= 7'd8;
                            end
                            4'd8:  begin root_clus[7:0]   <= sec_rdata; parse_step <= 7'd9; end
                            4'd9:  begin root_clus[15:8]  <= sec_rdata; parse_step <= 7'd10; end
                            4'd10: begin root_clus[23:16] <= sec_rdata; parse_step <= 7'd11; end
                            default: begin
                                root_clus[31:24] <= sec_rdata;
                                folder_cluster[0] <= {sec_rdata, root_clus[23:0]};
                                dir_sec_idx   <= 8'd0;
                                dir_entry_idx <= 4'd0;
                                parse_step    <= 7'd0;
                                root_has_bins <= 1'b0;
                                sub_cnt       <= 3'd0;
                                target_lba    <= data_start_lba + (({sec_rdata, root_clus[23:0]} - 32'd2) * {24'd0, sec_per_clus});
                                ret_state     <= ST_SCAN_ROOT;
                                state         <= ST_RD_START;
                            end
                        endcase
                    end
                end

                // Scan Root Directory for Subfolders (up to 7) and whether Root has .BIN files
                ST_SCAN_ROOT: begin
                    if (ram_wait == 2'd0) begin
                        case (parse_step[4:0])
                            5'd0:  sec_addr <= dir_off + 9'd0;
                            5'd1:  sec_addr <= dir_off + 9'd1;
                            5'd2:  sec_addr <= dir_off + 9'd2;
                            5'd3:  sec_addr <= dir_off + 9'd3;
                            5'd4:  sec_addr <= dir_off + 9'd4;
                            5'd5:  sec_addr <= dir_off + 9'd5;
                            5'd6:  sec_addr <= dir_off + 9'd6;
                            5'd7:  sec_addr <= dir_off + 9'd7;
                            5'd8:  sec_addr <= dir_off + 9'd8;
                            5'd9:  sec_addr <= dir_off + 9'd9;
                            5'd10: sec_addr <= dir_off + 9'd10;
                            5'd11: sec_addr <= dir_off + 9'd11; // attr
                            5'd12: sec_addr <= dir_off + 9'd26;
                            5'd13: sec_addr <= dir_off + 9'd27;
                            5'd14: sec_addr <= dir_off + 9'd20;
                            default: sec_addr <= dir_off + 9'd21;
                        endcase
                        ram_wait <= 2'd1;
                    end else if (ram_wait == 2'd1) begin
                        ram_wait <= 2'd2;
                    end else begin
                        ram_wait <= 2'd0;
                        if (parse_step[4:0] <= 5'd10) begin
                            entry_name[parse_step[3:0]] <= sec_rdata;
                            parse_step <= parse_step + 7'd1;
                        end else if (parse_step[4:0] == 5'd11) begin
                            entry_attr <= sec_rdata;
                            parse_step <= 7'd12;
                        end else if (parse_step[4:0] == 5'd12) begin
                            tmp32[7:0] <= sec_rdata;
                            parse_step <= 7'd13;
                        end else if (parse_step[4:0] == 5'd13) begin
                            tmp32[15:8] <= sec_rdata;
                            parse_step  <= 7'd14;
                        end else if (parse_step[4:0] == 5'd14) begin
                            tmp32[23:16] <= sec_rdata;
                            parse_step   <= 7'd15;
                        end else if (parse_step[4:0] == 5'd15) begin
                            // Record root .BIN presence or subfolder
                            if (is_bin_file)
                                root_has_bins <= 1'b1;

                            if (is_subdir && sub_cnt < 3'd7) begin
                                folder_cluster[sub_cnt] <= {sec_rdata[3:0], tmp32[23:0]};
                                parse_step <= 7'd16; // Write 8-char folder name
                            end else begin
                                parse_step <= 7'd24; // Advance entry
                            end
                        end else if (parse_step[4:0] < 5'd24) begin
                            // Write 8-char folder name into folder_names[sub_cnt*8 + k]
                            fld_we    <= 1'b1;
                            fld_waddr <= {sub_cnt, parse_step[2:0]};
                            fld_wdata <= entry_name[parse_step[2:0]][6:0];
                            if (parse_step[4:0] == 5'd23) begin
                                sub_cnt    <= sub_cnt + 3'd1;
                                parse_step <= 7'd24;
                            end else begin
                                parse_step <= parse_step + 7'd1;
                            end
                        end else begin
                            // Advance to next directory entry
                            parse_step <= 7'd0;
                            if (dir_entry_idx == 4'd15) begin
                                dir_entry_idx <= 4'd0;
                                if ({1'b0, dir_sec_idx} + 9'd1 < {1'b0, sec_per_clus}) begin
                                    dir_sec_idx <= dir_sec_idx + 8'd1;
                                    target_lba  <= target_lba + 32'd1;
                                    ret_state   <= ST_SCAN_ROOT;
                                    state       <= ST_RD_START;
                                end else begin
                                    // Write "ROOT    " to folder 0 and enter ST_START_FLD
                                    parse_step <= 7'd0;
                                    state      <= ST_START_FLD;
                                end
                            end else begin
                                dir_entry_idx <= dir_entry_idx + 4'd1;
                            end
                        end
                    end
                end

                // Append "ROOT    " only if root has .BIN files; otherwise skip empty ROOT
                ST_START_FLD: begin
                    if ((root_has_bins || sub_cnt == 3'd0) && parse_step[3:0] < 4'd8) begin
                        fld_we    <= 1'b1;
                        fld_waddr <= {sub_cnt, parse_step[2:0]};
                        case (parse_step[2:0])
                            3'd0: fld_wdata <= "R";
                            3'd1: fld_wdata <= "O";
                            3'd2: fld_wdata <= "O";
                            3'd3: fld_wdata <= "T";
                            default: fld_wdata <= " ";
                        endcase
                        parse_step <= parse_step + 7'd1;
                    end else begin
                        if (root_has_bins)
                            folder_cluster[sub_cnt] <= root_clus;
                        num_folders   <= root_has_bins ? ({1'b0, sub_cnt} + 4'd1) :
                                         (sub_cnt > 3'd0 ? {1'b0, sub_cnt} : 4'd1);
                        num_tracks    <= 5'd0;
                        dir_sec_idx   <= 8'd0;
                        dir_entry_idx <= 4'd0;
                        parse_step    <= 7'd0;
                        ram_wait      <= 2'd0;
                        if (!root_has_bins && sub_cnt == 3'd0) begin
                            no_tracks        <= 1'b1;
                            sd_stream_active <= 1'b0;
                            state            <= ST_NO_TRACK;
                        end else begin
                            target_lba <= data_start_lba + (((root_has_bins && folder_idx == sub_cnt ? root_clus : folder_cluster[folder_idx]) - 32'd2) * {24'd0, sec_per_clus});
                            ret_state  <= ST_SCAN_FLD;
                            state      <= ST_RD_START;
                        end
                    end
                end

                // Scan Active Folder for .BIN Tracks (up to 16)
                ST_SCAN_FLD: begin
                    if (ram_wait == 2'd0) begin
                        case (parse_step[3:0])
                            4'd0:  sec_addr <= dir_off + 9'd0;
                            4'd1:  sec_addr <= dir_off + 9'd1;
                            4'd2:  sec_addr <= dir_off + 9'd2;
                            4'd3:  sec_addr <= dir_off + 9'd3;
                            4'd4:  sec_addr <= dir_off + 9'd4;
                            4'd5:  sec_addr <= dir_off + 9'd5;
                            4'd6:  sec_addr <= dir_off + 9'd6;
                            4'd7:  sec_addr <= dir_off + 9'd7;
                            4'd8:  sec_addr <= dir_off + 9'd8;
                            4'd9:  sec_addr <= dir_off + 9'd9;
                            4'd10: sec_addr <= dir_off + 9'd10;
                            4'd11: sec_addr <= dir_off + 9'd11;
                            4'd12: sec_addr <= dir_off + 9'd26;
                            4'd13: sec_addr <= dir_off + 9'd27;
                            4'd14: sec_addr <= dir_off + 9'd20;
                            default: sec_addr <= dir_off + 9'd21;
                        endcase
                        ram_wait <= 2'd1;
                    end else if (ram_wait == 2'd1) begin
                        ram_wait <= 2'd2;
                    end else begin
                        ram_wait <= 2'd0;
                        if (parse_step[3:0] <= 4'd10) begin
                            entry_name[parse_step[3:0]] <= sec_rdata;
                            parse_step <= parse_step + 7'd1;
                        end else if (parse_step[3:0] == 4'd11) begin
                            entry_attr <= sec_rdata;
                            parse_step <= 7'd12;
                        end else if (parse_step[3:0] == 4'd12) begin
                            tmp32[7:0] <= sec_rdata;
                            parse_step <= 7'd13;
                        end else if (parse_step[3:0] == 4'd13) begin
                            tmp32[15:8] <= sec_rdata;
                            parse_step  <= 7'd14;
                        end else if (parse_step[3:0] == 4'd14) begin
                            tmp32[23:16] <= sec_rdata;
                            parse_step   <= 7'd15;
                        end else begin
                            if (is_bin_file && num_tracks < 5'd16) begin
                                track_cluster[num_tracks[3:0]] <= {sec_rdata[3:0], tmp32[23:0]};
                                num_tracks <= num_tracks + 5'd1;
                            end

                            parse_step <= 7'd0;
                            if (dir_entry_idx == 4'd15) begin
                                dir_entry_idx <= 4'd0;
                                if ({1'b0, dir_sec_idx} + 9'd1 < {1'b0, sec_per_clus}) begin
                                    dir_sec_idx <= dir_sec_idx + 8'd1;
                                    target_lba  <= target_lba + 32'd1;
                                    ret_state   <= ST_SCAN_FLD;
                                    state       <= ST_RD_START;
                                end else begin
                                    state <= ST_LOAD_TRACK;
                                end
                            end else begin
                                dir_entry_idx <= dir_entry_idx + 4'd1;
                            end
                        end
                    end
                end

                ST_LOAD_TRACK: begin
                    parse_step <= 7'd0;
                    ram_wait   <= 2'd0;
                    if (num_tracks == 5'd0) begin
                        no_tracks        <= 1'b1;
                        sd_stream_active <= 1'b0;
                        song_progress    <= 8'd0;
                        elapsed_sec      <= 9'd0;
                        state            <= ST_NO_TRACK;
                    end else begin
                        no_tracks   <= 1'b0;
                        cur_cluster <= ({1'b0, track_idx} < num_tracks) ? track_cluster[track_idx] : track_cluster[0];
                        clus_sec    <= 8'd0;
                        target_lba  <= data_start_lba + (((({1'b0, track_idx} < num_tracks) ? track_cluster[track_idx] : track_cluster[0]) - 32'd2) * {24'd0, sec_per_clus});
                        ret_state   <= ST_PARSE_HDR;
                        state       <= ST_RD_START;
                    end
                end

                // Parse SID25 Header: Magic (0..4), Title (6..37), Artist (38..69), TotalFrames (87..90)
                ST_PARSE_HDR: begin
                    if (ram_wait == 2'd0) begin
                        if (parse_step < 7'd5)
                            sec_addr <= {2'd0, parse_step};
                        else if (parse_step < 7'd69)
                            sec_addr <= 9'd6 + ({2'd0, parse_step} - 9'd5); // bytes 6..69
                        else
                            sec_addr <= 9'd87 + ({2'd0, parse_step} - 9'd69); // bytes 87..90
                        ram_wait <= 2'd1;
                    end else if (ram_wait == 2'd1) begin
                        ram_wait <= 2'd2;
                    end else begin
                        ram_wait <= 2'd0;
                        if (parse_step == 7'd0) begin tmp32[0] <= (sec_rdata == "S"); parse_step <= 7'd1; end
                        else if (parse_step == 7'd1) begin tmp32[0] <= tmp32[0] && (sec_rdata == "I"); parse_step <= 7'd2; end
                        else if (parse_step == 7'd2) begin tmp32[0] <= tmp32[0] && (sec_rdata == "D"); parse_step <= 7'd3; end
                        else if (parse_step == 7'd3) begin tmp32[0] <= tmp32[0] && (sec_rdata == "2"); parse_step <= 7'd4; end
                        else if (parse_step == 7'd4) begin
                            if (tmp32[0] && sec_rdata == "5")
                                parse_step <= 7'd5;
                            else begin
                                no_tracks        <= 1'b1;
                                sd_stream_active <= 1'b0;
                                state            <= ST_NO_TRACK;
                            end
                        end else if (parse_step < 7'd69) begin
                            meta_we    <= 1'b1;
                            meta_waddr <= parse_step[5:0] - 6'd5;
                            meta_wdata <= (sec_rdata >= 8'h20 && sec_rdata <= 8'h7E) ?
                                          ((sec_rdata >= 8'h61 && sec_rdata <= 8'h7A) ? (sec_rdata[6:0] - 7'd32) : sec_rdata[6:0]) :
                                          7'h20;
                            parse_step <= parse_step + 7'd1;
                        end else if (parse_step == 7'd69) begin tmp32[7:0]   <= sec_rdata; parse_step <= 7'd70; end
                        else if (parse_step == 7'd70) begin tmp32[15:8]  <= sec_rdata; parse_step <= 7'd71; end
                        else if (parse_step == 7'd71) begin tmp32[23:16] <= sec_rdata; parse_step <= 7'd72; end
                        else begin
                            total_frames     <= {sec_rdata, tmp32[23:0]};
                            prog_step        <= ({sec_rdata, tmp32[23:8]} == 24'd0) ? 24'd1 : {sec_rdata, tmp32[23:8]};
                            prog_cnt         <= 24'd0;
                            song_progress    <= 8'd0;
                            elapsed_sec      <= 9'd0;
                            sec_50_cnt       <= 6'd0;
                            frame_idx        <= 32'd0;
                            byte_ptr         <= 10'd512;
                            reg_fill_idx     <= 5'd0;
                            sd_stream_active <= 1'b1;
                            parse_step       <= 7'd0;
                            state            <= ST_FILL_FRAME;
                        end
                    end
                end

                ST_NEXT_CLUS: begin
                    if (ram_wait == 2'd0) begin
                        sec_addr <= fat_off + {7'd0, parse_step[1:0]};
                        ram_wait <= 2'd1;
                    end else if (ram_wait == 2'd1) begin
                        ram_wait <= 2'd2;
                    end else begin
                        ram_wait <= 2'd0;
                        case (parse_step[1:0])
                            2'd0: begin tmp32[7:0]   <= sec_rdata; parse_step <= 7'd1; end
                            2'd1: begin tmp32[15:8]  <= sec_rdata; parse_step <= 7'd2; end
                            2'd2: begin tmp32[23:16] <= sec_rdata; parse_step <= 7'd3; end
                            default: begin
                                parse_step <= 7'd0;
                                if ({4'd0, sec_rdata[3:0], tmp32[23:0]} >= 32'h0FFFFFF8 ||
                                    {4'd0, sec_rdata[3:0], tmp32[23:0]} < 32'd2) begin
                                    state <= ST_LOAD_TRACK;
                                end else begin
                                    cur_cluster <= {4'd0, sec_rdata[3:0], tmp32[23:0]};
                                    clus_sec    <= 8'd0;
                                    target_lba  <= data_start_lba + (({4'd0, sec_rdata[3:0], tmp32[23:0]} - 32'd2) * {24'd0, sec_per_clus});
                                    byte_ptr    <= 10'd0;
                                    ret_state   <= ST_FILL_FRAME;
                                    state       <= ST_RD_START;
                                end
                            end
                        endcase
                    end
                end

                ST_NO_TRACK: begin
                    sd_reading <= 1'b0;
                    if (folder_changed_latched) begin
                        clear_folder_latch <= 1'b1;
                        clear_track_latch  <= 1'b1;
                        parse_step <= 7'd8; // Skip rewriting ROOT, scan new folder
                        state <= ST_START_FLD;
                    end else if (track_changed_latched && num_tracks > 5'd0) begin
                        clear_track_latch <= 1'b1;
                        state <= ST_LOAD_TRACK;
                    end
                end

                // --------------------------------------------------------------
                // SPI Initialization & Sector Read States (Gated by spi_tick)
                // --------------------------------------------------------------
                default: if (spi_tick) begin
                    byte_start <= 1'b0;

                    case (state)
                        ST_POWER_UP: begin
                            sd_cs_n <= 1'b1;
                            if (timer >= 16'd5000) begin
                                timer        <= 16'd0;
                                byte_counter <= 10'd10;
                                state        <= ST_DUMMY_CLK;
                            end else begin
                                timer <= timer + 16'd1;
                            end
                        end

                        ST_DUMMY_CLK: begin
                            if (!spi_armed && !byte_start && bit_cnt == 4'd0) begin
                                tx_data    <= 8'hFF;
                                byte_start <= 1'b1;
                                spi_armed  <= 1'b1;
                            end else if (spi_armed && byte_done) begin
                                spi_armed <= 1'b0;
                                if (byte_counter > 10'd1) begin
                                    byte_counter <= byte_counter - 10'd1;
                                end else begin
                                    init_step    <= INIT_CMD0;
                                    cmd_frame    <= 48'h40_00_00_00_00_95;
                                    cmd_byte_idx <= 3'd5;
                                    state        <= ST_CS_GAP;
                                end
                            end
                        end

                        ST_CS_GAP: begin
                            sd_cs_n <= 1'b1;
                            if (!spi_armed && !byte_start && bit_cnt == 4'd0) begin
                                tx_data    <= 8'hFF;
                                byte_start <= 1'b1;
                                spi_armed  <= 1'b1;
                            end else if (spi_armed && byte_done) begin
                                spi_armed <= 1'b0;
                                sd_cs_n   <= 1'b0;
                                state     <= ST_SEND_CMD;
                            end
                        end

                        ST_SEND_CMD: begin
                            if (!spi_armed && !byte_start && bit_cnt == 4'd0) begin
                                tx_data    <= cmd_frame[47:40];
                                cmd_frame  <= {cmd_frame[39:0], 8'hFF};
                                byte_start <= 1'b1;
                                spi_armed  <= 1'b1;
                            end else if (spi_armed && byte_done) begin
                                spi_armed <= 1'b0;
                                if (cmd_byte_idx > 3'd0) begin
                                    cmd_byte_idx <= cmd_byte_idx - 3'd1;
                                end else begin
                                    timeout <= 16'd400;
                                    state   <= ST_WAIT_R1;
                                end
                            end
                        end

                        ST_WAIT_R1: begin
                            if (!spi_armed && !byte_start && bit_cnt == 4'd0) begin
                                tx_data    <= 8'hFF;
                                byte_start <= 1'b1;
                                spi_armed  <= 1'b1;
                            end else if (spi_armed && byte_done) begin
                                spi_armed <= 1'b0;
                                if (rx_data[7] == 1'b0) begin
                                    case (init_step)
                                        INIT_CMD0: begin
                                            if (rx_data == 8'h01) begin
                                                init_step    <= INIT_CMD8;
                                                cmd_frame    <= 48'h48_00_00_01_AA_87;
                                                cmd_byte_idx <= 3'd5;
                                                state        <= ST_CS_GAP;
                                            end else if (cmd0_retries < 4'd15) begin
                                                cmd0_retries <= cmd0_retries + 4'd1;
                                                cmd_frame    <= 48'h40_00_00_00_00_95;
                                                cmd_byte_idx <= 3'd5;
                                                state        <= ST_CS_GAP;
                                            end else begin
                                                state <= ST_ERROR;
                                            end
                                        end
                                        INIT_CMD8: begin
                                            byte_counter <= 10'd4;
                                            state        <= ST_READ_EXTRA;
                                        end
                                        INIT_CMD55: begin
                                            init_step    <= INIT_ACMD41;
                                            cmd_frame    <= 48'h69_40_00_00_00_01;
                                            cmd_byte_idx <= 3'd5;
                                            state        <= ST_CS_GAP;
                                        end
                                        INIT_ACMD41: begin
                                            if (rx_data == 8'h00) begin
                                                init_step    <= INIT_CMD58;
                                                cmd_frame    <= 48'h7A_00_00_00_00_01;
                                                cmd_byte_idx <= 3'd5;
                                                state        <= ST_CS_GAP;
                                            end else begin
                                                init_step    <= INIT_CMD55;
                                                cmd_frame    <= 48'h77_00_00_00_00_01;
                                                cmd_byte_idx <= 3'd5;
                                                state        <= ST_CS_GAP;
                                            end
                                        end
                                        INIT_CMD58: begin
                                            byte_counter <= 10'd4;
                                            state        <= ST_READ_EXTRA;
                                        end
                                        default: begin
                                            if (rx_data == 8'h00) begin
                                                timeout <= 16'd20000;
                                                state   <= ST_RD_WAIT_FE;
                                            end else begin
                                                state <= ST_ERROR;
                                            end
                                        end
                                    endcase
                                end else if (timeout > 16'd0) begin
                                    timeout <= timeout - 16'd1;
                                end else begin
                                    state <= ST_ERROR;
                                end
                            end
                        end

                        ST_READ_EXTRA: begin
                            if (!spi_armed && !byte_start && bit_cnt == 4'd0) begin
                                tx_data    <= 8'hFF;
                                byte_start <= 1'b1;
                                spi_armed  <= 1'b1;
                            end else if (spi_armed && byte_done) begin
                                spi_armed   <= 1'b0;
                                extra_bytes <= {extra_bytes[23:0], rx_data};
                                if (byte_counter > 10'd1) begin
                                    byte_counter <= byte_counter - 10'd1;
                                end else if (init_step == INIT_CMD8) begin
                                    init_step    <= INIT_CMD55;
                                    cmd_frame    <= 48'h77_00_00_00_00_01;
                                    cmd_byte_idx <= 3'd5;
                                    state        <= ST_CS_GAP;
                                end else begin
                                    is_sdhc    <= extra_bytes[22];
                                    sd_ready   <= 1'b1;
                                    init_step  <= INIT_DONE;
                                    target_lba <= 32'd0;
                                    parse_step <= 7'd0;
                                    ram_wait   <= 2'd0;
                                    ret_state  <= ST_PARSE_MBR;
                                    state      <= ST_RD_START;
                                end
                            end
                        end

                        ST_RD_START: begin
                            sd_reading   <= 1'b1;
                            cmd_frame    <= {8'h51, cmd_addr, 8'h01};
                            cmd_byte_idx <= 3'd5;
                            state        <= ST_CS_GAP;
                        end

                        ST_RD_WAIT_FE: begin
                            if (!spi_armed && !byte_start && bit_cnt == 4'd0) begin
                                tx_data    <= 8'hFF;
                                byte_start <= 1'b1;
                                spi_armed  <= 1'b1;
                            end else if (spi_armed && byte_done) begin
                                spi_armed <= 1'b0;
                                if (rx_data == 8'hFE) begin
                                    byte_counter <= 10'd0;
                                    state        <= ST_RD_DATA;
                                end else if (timeout > 16'd0) begin
                                    timeout <= timeout - 16'd1;
                                end else begin
                                    state <= ST_ERROR;
                                end
                            end
                        end

                        ST_RD_DATA: begin
                            if (!spi_armed && !byte_start && bit_cnt == 4'd0) begin
                                tx_data    <= 8'hFF;
                                byte_start <= 1'b1;
                                spi_armed  <= 1'b1;
                            end else if (spi_armed && byte_done) begin
                                spi_armed <= 1'b0;
                                sec_we    <= 1'b1;
                                sec_addr  <= byte_counter[8:0];
                                sec_wdata <= rx_data;
                                if (byte_counter == 10'd511) begin
                                    byte_counter <= 10'd2;
                                    state        <= ST_RD_CRC;
                                end else begin
                                    byte_counter <= byte_counter + 10'd1;
                                end
                            end
                        end

                        ST_RD_CRC: begin
                            if (!spi_armed && !byte_start && bit_cnt == 4'd0) begin
                                tx_data    <= 8'hFF;
                                byte_start <= 1'b1;
                                spi_armed  <= 1'b1;
                            end else if (spi_armed && byte_done) begin
                                spi_armed <= 1'b0;
                                if (byte_counter > 10'd0) begin
                                    byte_counter <= byte_counter - 10'd1;
                                end else begin
                                    sd_cs_n    <= 1'b1;
                                    sd_reading <= 1'b0;
                                    parse_step <= 7'd0;
                                    ram_wait   <= 2'd0;
                                    state      <= ret_state;
                                end
                            end
                        end

                        ST_ERROR: begin
                            sd_ready         <= 1'b0;
                            sd_reading       <= 1'b0;
                            sd_error         <= 1'b1;
                            sd_stream_active <= 1'b0;
                            sd_cs_n          <= 1'b1;
                        end

                        default: state <= ST_POWER_UP;
                    endcase
                end
            endcase
        end
    end

endmodule
`default_nettype wire
