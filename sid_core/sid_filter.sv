module sid_filter(
    output logic [15:0]    audio_out,
    
    input  logic [11:0]    voice0,
    input  logic [11:0]    voice1,
    input  logic [11:0]    voice2,
    input  logic [10:0]    reg_fc,
    input  logic [3:0]     reg_res,
    input  logic [3:0]     reg_en,
    input  logic           reg_off3, reg_hp, reg_bp, reg_lp,
    input  logic [3:0]     reg_vol,
    
    input  logic           clk, clk_en, n_reset
);

    logic signed [31:0] low,  low_next;
    logic signed [31:0] band, band_next;
    logic signed [31:0] high, high_next;
    logic signed [31:0] out_next;

    always_ff @(posedge clk or negedge n_reset)
    begin
        if (!n_reset) begin
            low       <= 32'sd0;
            band      <= 32'sd0;
            high      <= 32'sd0;
            audio_out <= 16'd0;
        end
        else if (clk_en) begin
            low       <= low_next;
            band      <= band_next;
            high      <= high_next;
            audio_out <= out_next[15:0];
        end
    end

    always_comb
    begin       
        logic signed [31:0] out_filt;
        logic signed [31:0] fc, res;

        out_filt = 32'sd0;
        out_next = 32'sd0;
        
        if (reg_en[0]) out_filt = out_filt + $signed({20'd0, voice0}); else out_next = out_next + $signed({20'd0, voice0});
        if (reg_en[1]) out_filt = out_filt + $signed({20'd0, voice1}); else out_next = out_next + $signed({20'd0, voice1});
        if (reg_en[2]) out_filt = out_filt + $signed({20'd0, voice2}); else if (!reg_off3) out_next = out_next + $signed({20'd0, voice2});
        
        fc  = $signed({21'd0, reg_fc}) + 32'sd64;
        res = 32'sd256 - $signed({28'd0, reg_res}) * 32'sd10;
            
        high_next = out_filt - low - ((band * res) >>> 8);
        band_next = band + ((high_next * fc) >>> 16);
        low_next  = low  + ((band_next * fc) >>> 16);
        
        if (reg_lp)  out_next = out_next + low;
        if (reg_bp)  out_next = out_next + band;
        if (reg_hp)  out_next = out_next + high;

        // Scale by master volume (0..15), bias by +20480 to preserve bipolar BP/HP swings, then clamp [0, 65535]
        out_next = ((out_next * $signed({28'd0, reg_vol})) >>> 2) + 32'sd20480;

        if (out_next < 32'sd0)
            out_next = 32'sd0;
        if (out_next > 32'sd65535)
            out_next = 32'sd65535;
    end

endmodule
