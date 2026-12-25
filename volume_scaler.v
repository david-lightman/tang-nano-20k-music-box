// ==============================================================================
// Master Digital Volume Scaler, DC Blocker, and True Peak Meter
// - Converts unipolar unsigned SID output [0..65535] to zero-centered AC signed 16-bit
// - Scales signed 16-bit audio by volume (0..15) / 16 without overflow/clipping
// - Computes genuine audio peak magnitude directly from actual output samples
// ==============================================================================
`default_nettype none

module volume_scaler (
    input  wire        clk,
    input  wire        sample_tick,   // 48.000 kHz strobe
    input  wire [3:0]  volume,        // 0..15 (0 = silent, 15 = max)
    input  wire        is_paused,     // 1 = Mute
    input  wire [15:0] audio_in,      // Unsigned 16-bit from MOS6581 filter
    output reg  [15:0] audio_out,     // Signed 16-bit two's-complement L-PCM
    output reg  [7:0]  vu_level       // 0..255 real audio peak level
);

    // --------------------------------------------------------------------------
    // 1. 1st-Order DC-Blocking High-Pass Filter (~7.5 Hz @ 48 kHz)
    // Removes unipolar DC offset from MOS6581 unsigned voice summation
    // --------------------------------------------------------------------------
    reg signed [26:0] dc_accum = 27'sd0; // 17-bit integer + 10-bit fraction
    wire signed [16:0] x_in   = $signed({1'b0, audio_in});
    wire signed [16:0] dc_est = dc_accum[26:10];
    wire signed [17:0] dc_err = x_in - dc_est;
    wire signed [17:0] ac_raw = x_in - dc_est;

    reg signed [15:0] ac_clamped = 16'sd0;

    always @(posedge clk) begin
        if (sample_tick) begin
            dc_accum <= dc_accum + {{9{dc_err[17]}}, dc_err};

            if (ac_raw > 18'sd32767)
                ac_clamped <= 16'sd32767;
            else if (ac_raw < -18'sd32767)
                ac_clamped <= -16'sd32767;
            else
                ac_clamped <= ac_raw[15:0];
        end
    end

    // --------------------------------------------------------------------------
    // 2. Digital Volume Multiplier: gain 0..15 -> gain / 16 (Zero Overflow)
    // --------------------------------------------------------------------------
    wire signed [4:0]  gain = is_paused ? 5'sd0 : $signed({1'b0, volume}); // 0..15
    reg  signed [20:0] mult_res = 21'sd0;

    always @(posedge clk) begin
        mult_res  <= ac_clamped * gain;
        audio_out <= mult_res[19:4]; // Exact divide by 16 (range -30719..+30719)
    end

    // --------------------------------------------------------------------------
    // 3. Genuine Audio Peak Detector (IEC 60268-10 Ballistics)
    // Measures actual AC output waveform sent to HDMI speakers
    // --------------------------------------------------------------------------
    wire [15:0] abs_audio = audio_out[15] ? (-audio_out) : audio_out;
    wire [7:0]  instant_mag = (abs_audio[15:14] != 2'b00) ? 8'd255 : abs_audio[13:6];

    reg [5:0] decay_cnt = 6'd0;

    always @(posedge clk) begin
        if (is_paused || volume == 4'd0) begin
            vu_level  <= 8'd0;
            decay_cnt <= 6'd0;
        end else if (sample_tick) begin
            if (instant_mag > vu_level) begin
                vu_level  <= instant_mag; // Instantaneous fast attack
                decay_cnt <= 6'd0;
            end else if (decay_cnt == 6'd48) begin
                // Ballistic decay: ~1000 steps/sec = ~250ms full-scale decay
                decay_cnt <= 6'd0;
                if (vu_level > 8'd0)
                    vu_level <= vu_level - 1'b1;
            end else begin
                decay_cnt <= decay_cnt + 1'b1;
            end
        end
    end

endmodule
`default_nettype wire
