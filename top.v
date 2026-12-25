// ==============================================================================
// Tang Nano 20K Retro Music Box - Top Level Module
//
// Target: Gowin GW2AR-LV18QN88C8/I7 (Sipeed Tang Nano 20K)
// Video:  720x480p @ 60Hz CEA-861 VIC 2 via Gowin True LVDS HDMI (Bank 5)
// Audio:  MOS 6581 SID 3-Voice Synthesizer -> HDMI 48 kHz Digital L-PCM
// Control: Dual-Button (S1/S2) Multi-Function Controller with Hold-to-Switch Modes
// Display: Retro Segmented LED VU Meters, Track Banner, Volume HUD
// Storage: MicroSD (TF Card) SPI Interface
// Pure Silicon Baremetal Appliance: NO OS, Instant-Boot Chiptune Player
// ==============================================================================

`default_nettype none

module top (
    input  wire       sys_clk,      // 27.000 MHz onboard crystal (Pin 4)
    input  wire       btn_s1,       // Button S1 (Pin 88, active high w/ pulldown)
    input  wire       btn_s2,       // Button S2 (Pin 87, active high w/ pulldown)
    output wire [5:0] led,          // 6 onboard user LEDs (Pins 15-20, active low)

    // MicroSD (TF Card) Hardware SPI Interface
    output wire       sd_cs_n,      // Pin 81
    output wire       sd_mosi,      // Pin 82
    output wire       sd_sck,       // Pin 83
    input  wire       sd_miso,      // Pin 84

    // HDMI Differential TMDS Pairs (Bank 5 True LVDS)
    output wire       tmds_clk_p,
    output wire       tmds_clk_n,
    output wire [2:0] tmds_d_p,
    output wire [2:0] tmds_d_n
);

    // --------------------------------------------------------------------------
    // 1. High-Precision Clocks
    // --------------------------------------------------------------------------
    // Pixel Clock:  27.000 MHz (720x480 @ 60Hz CEA-861)
    // Serial Clock: 135.000 MHz (5x Pixel Clock for 10:1 DDR serialization)
    // --------------------------------------------------------------------------
    wire clk_pixel;
    wire clk_serial;
    wire pll_lock;

    rPLL #(
        .FCLKIN("27.0"),
        .DEVICE("GW2AR-18C"),
        .DYN_IDIV_SEL("false"),
        .IDIV_SEL(0),       // /1 = 27 MHz
        .DYN_FBDIV_SEL("false"),
        .FBDIV_SEL(4),      // *5 = 135 MHz
        .DYN_ODIV_SEL("false"),
        .ODIV_SEL(4)
    ) u_pll (
        .CLKIN(sys_clk),
        .CLKFB(1'b0),
        .RESET(1'b0),
        .RESET_P(1'b0),
        .FBDSEL(6'b0),
        .IDSEL(6'b0),
        .ODSEL(6'b0),
        .PSDA(4'b0),
        .DUTYDA(4'b0),
        .FDLY(4'b0),
        .CLKOUT(clk_serial),    // 135 MHz
        .CLKOUTP(),
        .CLKOUTD(),
        .CLKOUTD3(),
        .LOCK(pll_lock)
    );

    // Divide 135 MHz by 5 to obtain synchronous 27 MHz pixel clock
    CLKDIV #(
        .DIV_MODE("5"),
        .GSREN("false")
    ) u_clkdiv (
        .CLKOUT(clk_pixel),
        .HCLKIN(clk_serial),
        .RESETN(1'b1),
        .CALIB(1'b0)
    );

    // --------------------------------------------------------------------------
    // 2. Audio Clocks: 1 MHz for SID & Exact 48.000 kHz for HDMI L-PCM
    // --------------------------------------------------------------------------
    // 1.000 MHz SID clock enable: 27 MHz / 27
    reg [4:0] cnt_1mhz = 5'd0;
    reg       clk_en_1mhz = 1'b0;
    always @(posedge clk_pixel) begin
        if (cnt_1mhz == 5'd26) begin
            cnt_1mhz    <= 5'd0;
            clk_en_1mhz <= 1'b1;
        end else begin
            cnt_1mhz    <= cnt_1mhz + 1'b1;
            clk_en_1mhz <= 1'b0;
        end
    end

    // Exact 48.000 kHz clock: 27,000,000 / 562.5 = 48,000.000 Hz
    // Alternating 562 and 563 cycle periods (1125 cycles per 2 periods)
    reg [9:0] cnt_48k = 10'd0;
    reg       phase_48k_odd = 1'b0;
    reg       clk_48k = 1'b0;
    reg       strobe_48k = 1'b0;
    always @(posedge clk_pixel) begin
        strobe_48k <= 1'b0;
        if (cnt_48k >= (phase_48k_odd ? 10'd562 : 10'd561)) begin
            cnt_48k       <= 10'd0;
            phase_48k_odd <= ~phase_48k_odd;
            clk_48k       <= 1'b0;
            strobe_48k    <= 1'b1;
        end else begin
            cnt_48k <= cnt_48k + 1'b1;
            if (cnt_48k == 10'd280)
                clk_48k <= 1'b1;
        end
    end

    // --------------------------------------------------------------------------
    // 3. MOS 6581 SID Sound Synthesizer Core
    // --------------------------------------------------------------------------
    wire [15:0] sid_audio_raw;
    wire        sd_stream_active;
    wire [4:0]  sd_sid_addr;
    wire [7:0]  sd_sid_data;
    wire        sd_sid_n_cs;
    wire        sd_sid_rw;
    wire [4:0]  ply_sid_addr;
    wire [7:0]  ply_sid_data;
    wire        ply_sid_n_cs;
    wire        ply_sid_rw;

    wire [4:0]  sid_addr = sd_stream_active ? sd_sid_addr : ply_sid_addr;
    wire [7:0]  sid_data = sd_stream_active ? sd_sid_data : ply_sid_data;
    wire        sid_n_cs = sd_stream_active ? sd_sid_n_cs : ply_sid_n_cs;
    wire        sid_rw   = sd_stream_active ? sd_sid_rw   : ply_sid_rw;

    MOS6581 u_sid (
        .clk      (clk_pixel),
        .clk_en   (clk_en_1mhz),
        .n_reset  (pll_lock),
        .addr     (sid_addr),
        .data     (sid_data),
        .n_cs     (sid_n_cs),
        .rw       (sid_rw),
        .audio_out(sid_audio_raw),
        .debug_in (12'd0),
        .debug_out()
    );

    // --------------------------------------------------------------------------
    // 4. Dual-Button Multi-Function Controller (S1 / S2)
    // --------------------------------------------------------------------------
    wire [3:0] volume;
    wire [2:0] folder_idx;
    wire [3:0] track_idx;
    wire [1:0] mode_idx;
    wire       is_paused;
    wire       is_muted;
    wire       folder_changed;
    wire       track_changed;
    wire       track_finished;

    wire [3:0] num_folders;
    wire [4:0] num_tracks;
    wire       no_tracks;

    button_ctrl #(
        .CLK_HZ    (27_000_000)
    ) u_btn_ctrl (
        .clk           (clk_pixel),
        .reset         (~pll_lock),
        .btn_s1_raw    (btn_s1),
        .btn_s2_raw    (btn_s2),
        .num_folders   (num_folders),
        .num_tracks    (num_tracks),
        .track_finished(track_finished),
        .volume        (volume),
        .folder_idx    (folder_idx),
        .track_idx     (track_idx),
        .mode_idx      (mode_idx),
        .is_paused     (is_paused),
        .is_muted      (is_muted),
        .folder_changed(folder_changed),
        .track_changed (track_changed)
    );

    // --------------------------------------------------------------------------
    // 5. Baremetal Multi-Track SID Sequencer & MicroSD SPI Engine
    // --------------------------------------------------------------------------
    wire [9:0] cx;
    wire [9:0] cy;
    wire tick_60hz = (cx == 10'd0 && cy == 10'd480);

    // MicroSD Card SPI Controller
    wire       sd_ready;
    wire       sd_reading;
    wire       sd_error;
    wire [7:0] song_progress;
    wire [8:0] elapsed_sec;
    wire [5:0] meta_addr;
    wire [6:0] meta_char;
    wire [2:0] fld_char_idx;
    wire [6:0] fld_char;

    sd_card_stream u_sd_stream (
        .clk             (clk_pixel),
        .reset           (~pll_lock),
        .folder_idx      (folder_idx),
        .track_idx       (track_idx),
        .folder_changed  (folder_changed),
        .track_changed   (track_changed),
        .is_paused       (is_paused),
        .sd_cs_n         (sd_cs_n),
        .sd_mosi         (sd_mosi),
        .sd_sck          (sd_sck),
        .sd_miso         (sd_miso),
        .sd_stream_active(sd_stream_active),
        .track_finished  (track_finished),
        .sid_addr        (sd_sid_addr),
        .sid_data        (sd_sid_data),
        .sid_n_cs        (sd_sid_n_cs),
        .sid_rw          (sd_sid_rw),
        .num_folders     (num_folders),
        .num_tracks      (num_tracks),
        .no_tracks       (no_tracks),
        .sd_ready        (sd_ready),
        .sd_reading      (sd_reading),
        .sd_error        (sd_error),
        .song_progress   (song_progress),
        .elapsed_sec     (osd_elapsed_sec),
        .meta_addr       (meta_addr),
        .meta_char       (meta_char),
        .fld_char_idx    (fld_char_idx),
        .fld_char        (fld_char)
    );

    // Demo Track Sequencer (Only active when no SD card / SD error)
    sid_player u_player (
        .clk          (clk_pixel),
        .reset        (~pll_lock),
        .tick_60hz    (tick_60hz),
        .track_idx    (track_idx[2:0]),
        .is_paused    (is_paused || no_tracks),
        .track_changed(track_changed),
        .sid_addr     (ply_sid_addr),
        .sid_data     (ply_sid_data),
        .sid_n_cs     (ply_sid_n_cs),
        .sid_rw       (ply_sid_rw)
    );

    // Master Digital Volume Scaler, Attenuator, and True Peak Meter
    wire [15:0] sid_audio_scaled;
    wire [7:0]  vu_level;

    volume_scaler u_vol_scale (
        .clk        (clk_pixel),
        .sample_tick(strobe_48k),
        .volume     (volume),
        .is_paused  (is_paused || is_muted || no_tracks),
        .audio_in   (sid_audio_raw),
        .audio_out  (sid_audio_scaled),
        .vu_level   (vu_level)
    );

    // Demo Mode Elapsed Time Counter (60 Hz)
    reg [5:0] demo_60_cnt = 6'd0;
    reg [8:0] demo_elapsed_sec = 9'd0;
    always @(posedge clk_pixel or negedge pll_lock) begin
        if (!pll_lock) begin
            demo_60_cnt      <= 6'd0;
            demo_elapsed_sec <= 9'd0;
        end else if (sd_stream_active || no_tracks || track_changed) begin
            demo_60_cnt      <= 6'd0;
            demo_elapsed_sec <= 9'd0;
        end else if (tick_60hz && !is_paused) begin
            if (demo_60_cnt >= 6'd59) begin
                demo_60_cnt      <= 6'd0;
                demo_elapsed_sec <= demo_elapsed_sec + 9'd1;
            end else begin
                demo_60_cnt <= demo_60_cnt + 6'd1;
            end
        end
    end

    wire [8:0] osd_elapsed_sec = sd_stream_active ? elapsed_sec : demo_elapsed_sec;

    // --------------------------------------------------------------------------
    // 6. Commodore 64 Segmented LED VU Meters & Retro OSD Engine
    // --------------------------------------------------------------------------
    wire [7:0] red;
    wire [7:0] green;
    wire [7:0] blue;

    retro_osd u_osd (
        .clk_pixel       (clk_pixel),
        .cx              (cx),
        .cy              (cy),
        .vu_level        (vu_level),
        .volume          (volume),
        .folder_idx      (folder_idx),
        .num_folders     (num_folders),
        .track_idx       (track_idx),
        .num_tracks      (num_tracks),
        .mode_idx        (mode_idx),
        .is_paused       (is_paused),
        .is_muted        (is_muted),
        .sd_stream_active(sd_stream_active),
        .no_tracks       (no_tracks),
        .sd_error        (sd_error),
        .song_progress   (song_progress),
        .elapsed_sec     (osd_elapsed_sec),
        .meta_addr       (meta_addr),
        .meta_char       (meta_char),
        .fld_char_idx    (fld_char_idx),
        .fld_char        (fld_char),
        .red             (red),
        .green           (green),
        .blue            (blue)
    );

    // --------------------------------------------------------------------------
    // 7. HDMI Video & Digital Audio Pipeline (hdl-util/hdmi)
    // --------------------------------------------------------------------------
    wire [9:0] tmds_blue;
    wire [9:0] tmds_green;
    wire [9:0] tmds_red;
    wire [9:0] tmds_clk;

    hdmi #(
        .VIDEO_ID_CODE(2),          // 720x480p @ 60Hz CEA-861
        .DVI_OUTPUT(1'b0),          // 1'b0 = True HDMI with Audio Data Islands
        .VIDEO_REFRESH_RATE(60.0),
        .AUDIO_RATE(48000),         // 48 kHz L-PCM Stereo
        .AUDIO_BIT_WIDTH(16),
        .START_X(0),
        .START_Y(0)
    ) u_hdmi (
        .clk_pixel_x5       (clk_serial),
        .clk_pixel          (clk_pixel),
        .clk_audio          (clk_48k),
        .reset              (~pll_lock),
        .rgb                ({red, green, blue}),
        .audio_sample_word_l(sid_audio_scaled),
        .audio_sample_word_r(sid_audio_scaled),
        .cx                 (cx),
        .cy                 (cy),
        .tmds_d0            (tmds_blue),
        .tmds_d1            (tmds_green),
        .tmds_d2            (tmds_red),
        .tmds_clk           (tmds_clk)
    );

    // --------------------------------------------------------------------------
    // 8. Physical Layer: Gowin 10:1 DDR Serializers & Bank 5 True LVDS Drivers
    // --------------------------------------------------------------------------
    tmds_channel_out u_ch_blue (
        .clk_pixel (clk_pixel),
        .clk_serial(clk_serial),
        .reset     (~pll_lock),
        .tmds_data (tmds_blue),
        .pad_p     (tmds_d_p[0]),
        .pad_n     (tmds_d_n[0])
    );

    tmds_channel_out u_ch_green (
        .clk_pixel (clk_pixel),
        .clk_serial(clk_serial),
        .reset     (~pll_lock),
        .tmds_data (tmds_green),
        .pad_p     (tmds_d_p[1]),
        .pad_n     (tmds_d_n[1])
    );

    tmds_channel_out u_ch_red (
        .clk_pixel (clk_pixel),
        .clk_serial(clk_serial),
        .reset     (~pll_lock),
        .tmds_data (tmds_red),
        .pad_p     (tmds_d_p[2]),
        .pad_n     (tmds_d_n[2])
    );

    tmds_channel_out u_ch_clk (
        .clk_pixel (clk_pixel),
        .clk_serial(clk_serial),
        .reset     (~pll_lock),
        .tmds_data (tmds_clk),
        .pad_p     (tmds_clk_p),
        .pad_n     (tmds_clk_n)
    );

    // --------------------------------------------------------------------------
    // 9. Onboard Diagnostic LEDs (Active High)
    // --------------------------------------------------------------------------
    reg [24:0] sys_cnt = 25'd0;
    always @(posedge sys_clk) begin
        sys_cnt <= sys_cnt + 1'b1;
    end

    assign led[0] = ~sd_ready;           // LED 0: Solid ON when MicroSD initialized & ready
    assign led[1] = ~sd_reading;         // LED 1: Pulses during SD read activity
    assign led[2] = ~sd_error;           // LED 2: ON if SD initialization/read error
    assign led[3] = ~(vu_level > 8'd24);  // LED 3: Audio peak activity indicator
    assign led[4] = ~is_paused;          // LED 4: ON when paused (active low)
    assign led[5] = sys_cnt[24];         // LED 5: Heartbeat blinker (~1.6 Hz)

endmodule


// ==============================================================================
// Gowin Hardware 10:1 DDR Output Channel (OSER10 + TLVDS_OBUF)
// Maps parallel 10-bit TMDS word to Bank 5 True LVDS Physical Pins
// ==============================================================================
module tmds_channel_out (
    input  wire       clk_pixel,
    input  wire       clk_serial,
    input  wire       reset,
    input  wire [9:0] tmds_data,
    output wire       pad_p,
    output wire       pad_n
);
    wire serial_stream;

    OSER10 #(
        .GSREN("false"),
        .LSREN("true")
    ) u_oser (
        .Q(serial_stream),
        .D0(tmds_data[0]),
        .D1(tmds_data[1]),
        .D2(tmds_data[2]),
        .D3(tmds_data[3]),
        .D4(tmds_data[4]),
        .D5(tmds_data[5]),
        .D6(tmds_data[6]),
        .D7(tmds_data[7]),
        .D8(tmds_data[8]),
        .D9(tmds_data[9]),
        .PCLK(clk_pixel),
        .FCLK(clk_serial),
        .RESET(reset)
    );

    TLVDS_OBUF u_obuf (
        .I(serial_stream),
        .O(pad_p),
        .OB(pad_n)
    );

endmodule
`default_nettype wire
