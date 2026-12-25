module sid_wave(
    output logic [11:0] out,
    input  logic [23:0] acc,
    input  logic [22:0] lfsr,
    input  logic [7:0]  vol,
    input  logic        noise, pulse, saw, triangle,
    input  logic [11:0] pw,
    input  logic        ring, ring_in
);

always_comb
begin
    logic [11:0] out_noise, out_pulse, out_saw, out_triangle;
    logic [11:0] wave_raw;
    logic [19:0] wave_vol;
    
    out_noise = {
        lfsr[20], lfsr[18], lfsr[14], lfsr[11],
        lfsr[ 9], lfsr[ 5], lfsr[ 2], lfsr[ 0], 4'b0 
    };

    out_pulse    = (acc[23:12] >= pw) ? 12'hFFF : 12'h000;
    out_saw      = acc[23:12];
    out_triangle = acc[22:12] << 1;

    if (acc[23])
        out_triangle = ~out_triangle;
        
    if (ring && ring_in)
        out_triangle = ~out_triangle; 
    
    wave_raw = (noise || pulse || saw || triangle) ? 12'hFFF : 12'h000;
    if (noise)    wave_raw &= out_noise;
    if (pulse)    wave_raw &= out_pulse;
    if (saw)      wave_raw &= out_saw;
    if (triangle) wave_raw &= out_triangle;
    
    wave_vol = (20'(wave_raw) * vol) >> 8;
    out      = wave_vol[11:0];
end

endmodule