// Implementation of HDMI packet choice logic.
// By Sameer Puri https://github.com/sameer

module packet_picker
#(
    parameter int VIDEO_ID_CODE = 2,
    parameter real VIDEO_RATE = 27.0E6,
    parameter bit IT_CONTENT = 1'b1,
    parameter int AUDIO_BIT_WIDTH = 16,
    parameter int AUDIO_RATE = 48000,
    parameter bit [8*8-1:0] VENDOR_NAME = {"Unknown", 8'd0},
    parameter bit [8*16-1:0] PRODUCT_DESCRIPTION = {"C64 Music Box", 48'd0},
    parameter bit [7:0] SOURCE_DEVICE_INFORMATION = 8'h00
)
(
    input  logic clk_pixel,
    input  logic clk_audio,
    input  logic reset,
    input  logic video_field_end,
    input  logic packet_enable,
    input  logic [4:0] packet_pixel_counter,
    input  logic [AUDIO_BIT_WIDTH-1:0] audio_sample_word_l,
    input  logic [AUDIO_BIT_WIDTH-1:0] audio_sample_word_r,
    output logic [23:0] header,
    output logic [3:0][55:0] sub
);

    // Current packet type
    logic [7:0] packet_type = 8'd0;
    logic [255:0][23:0] headers;
    logic [255:0][3:0][55:0] subs;

    assign header = headers[packet_type];
    assign sub    = subs[packet_type];

    // NULL packet (type 0)
    assign headers[0] = 24'd0;
    assign subs[0]    = '0;

    // Audio Clock Regeneration Packet (type 1)
    logic clk_audio_counter_wrap;
    audio_clock_regeneration_packet #(
        .VIDEO_RATE(VIDEO_RATE),
        .AUDIO_RATE(AUDIO_RATE)
    ) u_acr (
        .clk_pixel(clk_pixel),
        .clk_audio(clk_audio),
        .clk_audio_counter_wrap(clk_audio_counter_wrap),
        .header(headers[1]),
        .sub(subs[1])
    );

    // Audio Sample packet (type 2)
    localparam bit [3:0] SAMPLING_FREQUENCY = (AUDIO_RATE == 48000) ? 4'b0010 :
                                              (AUDIO_RATE == 44100) ? 4'b0000 : 4'b0011; // 32 kHz
    localparam bit [3:0] WORD_LENGTH_PARAM = 4'b0010; // 16 bit

    // Clock domain crossing for audio samples: clk_audio -> clk_pixel
    logic [AUDIO_BIT_WIDTH-1:0] sample_xfer_l = '0;
    logic [AUDIO_BIT_WIDTH-1:0] sample_xfer_r = '0;
    logic sample_xfer_tog = 1'b0;

    always_ff @(posedge clk_audio) begin
        sample_xfer_l   <= audio_sample_word_l;
        sample_xfer_r   <= audio_sample_word_r;
        sample_xfer_tog <= ~sample_xfer_tog;
    end

    logic [2:0] sample_sync = 3'd0;
    always_ff @(posedge clk_pixel) begin
        sample_sync <= {sample_sync[1:0], sample_xfer_tog};
    end
    wire sample_strobe = sample_sync[2] ^ sample_sync[1];

    // Ping-pong 4-sample buffer
    logic sample_buf_idx = 1'b0;
    logic [1:0] sample_buf_cnt = 2'd0;
    logic sample_buf_ready = 1'b0;
    logic sample_buf_used = 1'b0;

    logic [3:0][23:0] buf_l [1:0];
    logic [3:0][23:0] buf_r [1:0];

    always_ff @(posedge clk_pixel) begin
        if (reset) begin
            sample_buf_idx   <= 1'b0;
            sample_buf_cnt   <= 2'd0;
            sample_buf_ready <= 1'b0;
        end else begin
            if (sample_buf_used)
                sample_buf_ready <= 1'b0;

            if (sample_strobe) begin
                buf_l[sample_buf_idx][sample_buf_cnt] <= {sample_xfer_l, {(24 - AUDIO_BIT_WIDTH){1'b0}}};
                buf_r[sample_buf_idx][sample_buf_cnt] <= {sample_xfer_r, {(24 - AUDIO_BIT_WIDTH){1'b0}}};
                if (sample_buf_cnt == 2'd3) begin
                    sample_buf_cnt   <= 2'd0;
                    sample_buf_ready <= 1'b1;
                    sample_buf_idx   <= ~sample_buf_idx;
                end else begin
                    sample_buf_cnt <= sample_buf_cnt + 2'd1;
                end
            end
        end
    end

    logic [3:0][23:0] packet_samples_l;
    logic [3:0][23:0] packet_samples_r;
    logic [3:0]       packet_samples_present;

    logic [7:0] frame_counter = 8'd0;
    always_ff @(posedge clk_pixel) begin
        if (reset) begin
            frame_counter <= 8'd0;
        end else if (packet_pixel_counter == 5'd31 && packet_type == 8'h02) begin
            if (frame_counter + 8'd4 >= 8'd192)
                frame_counter <= frame_counter + 8'd4 - 8'd192;
            else
                frame_counter <= frame_counter + 8'd4;
        end
    end

    audio_sample_packet #(
        .SAMPLING_FREQUENCY(SAMPLING_FREQUENCY),
        .WORD_LENGTH(WORD_LENGTH_PARAM)
    ) u_asp (
        .frame_counter(frame_counter),
        .valid_bit(8'd0),
        .user_data_bit(8'd0),
        .audio_sample_word_l(packet_samples_l),
        .audio_sample_word_r(packet_samples_r),
        .audio_sample_word_present(packet_samples_present),
        .header(headers[2]),
        .sub(subs[2])
    );

    // AVI InfoFrame (type 0x82 = 130)
    auxiliary_video_information_info_frame #(
        .VIDEO_ID_CODE(VIDEO_ID_CODE),
        .IT_CONTENT(IT_CONTENT)
    ) u_avi (
        .header(headers[130]),
        .sub(subs[130])
    );

    // SPD InfoFrame (type 0x83 = 131)
    source_product_description_info_frame #(
        .VENDOR_NAME(VENDOR_NAME),
        .PRODUCT_DESCRIPTION(PRODUCT_DESCRIPTION),
        .SOURCE_DEVICE_INFORMATION(SOURCE_DEVICE_INFORMATION)
    ) u_spd (
        .header(headers[131]),
        .sub(subs[131])
    );

    // Audio InfoFrame (type 0x84 = 132)
    audio_info_frame u_aif (
        .header(headers[132]),
        .sub(subs[132])
    );

    // Packet Scheduling FSM
    logic audio_info_frame_sent = 1'b0;
    logic avi_info_frame_sent   = 1'b0;
    logic spd_info_frame_sent   = 1'b0;
    logic last_acr_wrap         = 1'b0;

    always_ff @(posedge clk_pixel) begin
        if (sample_buf_used)
            sample_buf_used <= 1'b0;

        if (reset || video_field_end) begin
            audio_info_frame_sent <= 1'b0;
            avi_info_frame_sent   <= 1'b0;
            spd_info_frame_sent   <= 1'b0;
            packet_type           <= 8'd0;
        end else if (packet_enable) begin
            if (last_acr_wrap ^ clk_audio_counter_wrap) begin
                packet_type   <= 8'd1; // ACR packet
                last_acr_wrap <= clk_audio_counter_wrap;
            end else if (sample_buf_ready) begin
                packet_type            <= 8'd2; // Audio Sample packet
                packet_samples_l       <= buf_l[~sample_buf_idx];
                packet_samples_r       <= buf_r[~sample_buf_idx];
                packet_samples_present <= 4'b1111;
                sample_buf_used        <= 1'b1;
            end else if (!audio_info_frame_sent) begin
                packet_type           <= 8'h84;
                audio_info_frame_sent <= 1'b1;
            end else if (!avi_info_frame_sent) begin
                packet_type         <= 8'h82;
                avi_info_frame_sent <= 1'b1;
            end else if (!spd_info_frame_sent) begin
                packet_type        <= 8'h83;
                spd_info_frame_sent <= 1'b1;
            end else begin
                packet_type <= 8'd0; // NULL packet
            end
        end
    end

endmodule
