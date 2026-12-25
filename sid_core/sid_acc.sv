// SID phase accumulator
//
module sid_acc(
    input  logic [15:0] freq,
    output logic [23:0] acc,
    output logic [22:0] lfsr,
    
    input  logic        test, sync,
    input  logic        sync_in,
    output logic        sync_out,
 
    input  logic        clk, clk_en, n_reset
);

logic [23:0] acc_next;
logic [22:0] lfsr_next;

always_comb
begin
    acc_next = acc + freq;
    lfsr_next = { lfsr[21:0], lfsr[17] ^ lfsr[22] };

    if (test) begin
        acc_next = 24'd0;
        lfsr_next = 23'h7FFFFF;
    end
end

always_ff @(posedge clk or negedge n_reset)
begin
    if (!n_reset) begin
        acc      <= 24'd0;
        lfsr     <= 23'h7FFFFF;
        sync_out <= 1'b0;
    end
    else if (clk_en) begin
        if (sync && sync_in)
            acc <= 24'd0;
        else
            acc <= acc_next;
        
        if (test || (!acc[19] && acc_next[19]))
            lfsr <= lfsr_next;

        sync_out <= (!acc[23] && acc_next[23]);
    end   
end

endmodule



