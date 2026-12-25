// ==============================================================================
// 8x8 Retro Bitmap Font ROM
// Supports ASCII 0x20..0x5F (Uppercase letters, digits, and common symbols)
// ==============================================================================
`default_nettype none

module font_rom (
    input  wire [6:0] char_code, // ASCII 0x20..0x5F
    input  wire [2:0] row,       // 0..7
    output reg  [7:0] data       // 8 horizontal pixels (MSB = left)
);

    always @(*) begin
        case (char_code)
            7'h20: data = 8'h00; // Space
            7'h21: case (row) 0: data = 8'h18; 1: data = 8'h18; 2: data = 8'h18; 3: data = 8'h18; 4: data = 8'h18; 5: data = 8'h00; 6: data = 8'h18; default: data = 8'h00; endcase // !
            7'h25: case (row) 0: data = 8'h62; 1: data = 8'h64; 2: data = 8'h08; 3: data = 8'h10; 4: data = 8'h26; 5: data = 8'h46; default: data = 8'h00; endcase // %
            7'h28: case (row) 0: data = 8'h0C; 1: data = 8'h18; 2: data = 8'h30; 3: data = 8'h30; 4: data = 8'h30; 5: data = 8'h18; 6: data = 8'h0C; default: data = 8'h00; endcase // (
            7'h29: case (row) 0: data = 8'h30; 1: data = 8'h18; 2: data = 8'h0C; 3: data = 8'h0C; 4: data = 8'h0C; 5: data = 8'h18; 6: data = 8'h30; default: data = 8'h00; endcase // )
            7'h2B: case (row) 1: data = 8'h18; 2: data = 8'h18; 3: data = 8'h7E; 4: data = 8'h18; 5: data = 8'h18; default: data = 8'h00; endcase // +
            7'h2D: case (row) 3: data = 8'h7E; default: data = 8'h00; endcase // -
            7'h2E: case (row) 6: data = 8'h18; default: data = 8'h00; endcase // .
            7'h2F: case (row) 0: data = 8'h02; 1: data = 8'h04; 2: data = 8'h08; 3: data = 8'h10; 4: data = 8'h20; 5: data = 8'h40; default: data = 8'h00; endcase // /

            // Digits 0-9
            7'h30: case (row) 0: data = 8'h3C; 1: data = 8'h66; 2: data = 8'h6E; 3: data = 8'h76; 4: data = 8'h66; 5: data = 8'h66; 6: data = 8'h3C; default: data = 8'h00; endcase // 0
            7'h31: case (row) 0: data = 8'h18; 1: data = 8'h38; 2: data = 8'h18; 3: data = 8'h18; 4: data = 8'h18; 5: data = 8'h18; 6: data = 8'h7E; default: data = 8'h00; endcase // 1
            7'h32: case (row) 0: data = 8'h3C; 1: data = 8'h66; 2: data = 8'h06; 3: data = 8'h1C; 4: data = 8'h30; 5: data = 8'h60; 6: data = 8'h7E; default: data = 8'h00; endcase // 2
            7'h33: case (row) 0: data = 8'h3C; 1: data = 8'h66; 2: data = 8'h06; 3: data = 8'h1C; 4: data = 8'h06; 5: data = 8'h66; 6: data = 8'h3C; default: data = 8'h00; endcase // 3
            7'h34: case (row) 0: data = 8'h0C; 1: data = 8'h1C; 2: data = 8'h34; 3: data = 8'h64; 4: data = 8'h7E; 5: data = 8'h04; 6: data = 8'h04; default: data = 8'h00; endcase // 4
            7'h35: case (row) 0: data = 8'h7E; 1: data = 8'h60; 2: data = 8'h7C; 3: data = 8'h06; 4: data = 8'h06; 5: data = 8'h66; 6: data = 8'h3C; default: data = 8'h00; endcase // 5
            7'h36: case (row) 0: data = 8'h1C; 1: data = 8'h30; 2: data = 8'h60; 3: data = 8'h7C; 4: data = 8'h66; 5: data = 8'h66; 6: data = 8'h3C; default: data = 8'h00; endcase // 6
            7'h37: case (row) 0: data = 8'h7E; 1: data = 8'h46; 2: data = 8'h0C; 3: data = 8'h18; 4: data = 8'h18; 5: data = 8'h18; 6: data = 8'h18; default: data = 8'h00; endcase // 7
            7'h38: case (row) 0: data = 8'h3C; 1: data = 8'h66; 2: data = 8'h66; 3: data = 8'h3C; 4: data = 8'h66; 5: data = 8'h66; 6: data = 8'h3C; default: data = 8'h00; endcase // 8
            7'h39: case (row) 0: data = 8'h3C; 1: data = 8'h66; 2: data = 8'h66; 3: data = 8'h3E; 4: data = 8'h06; 5: data = 8'h0C; 6: data = 8'h38; default: data = 8'h00; endcase // 9

            7'h3A: case (row) 2: data = 8'h18; 4: data = 8'h18; default: data = 8'h00; endcase // :
            7'h3C: case (row) 0: data = 8'h06; 1: data = 8'h1C; 2: data = 8'h70; 3: data = 8'h1C; 4: data = 8'h06; default: data = 8'h00; endcase // <
            7'h3D: case (row) 2: data = 8'h7E; 4: data = 8'h7E; default: data = 8'h00; endcase // =
            7'h3E: case (row) 0: data = 8'h60; 1: data = 8'h38; 2: data = 8'h0E; 3: data = 8'h38; 4: data = 8'h60; default: data = 8'h00; endcase // >

            // Uppercase Letters A-Z
            7'h41: case (row) 0: data = 8'h18; 1: data = 8'h3C; 2: data = 8'h66; 3: data = 8'h7E; 4: data = 8'h66; 5: data = 8'h66; 6: data = 8'h66; default: data = 8'h00; endcase // A
            7'h42: case (row) 0: data = 8'h7C; 1: data = 8'h66; 2: data = 8'h66; 3: data = 8'h7C; 4: data = 8'h66; 5: data = 8'h66; 6: data = 8'h7C; default: data = 8'h00; endcase // B
            7'h43: case (row) 0: data = 8'h3C; 1: data = 8'h66; 2: data = 8'h60; 3: data = 8'h60; 4: data = 8'h60; 5: data = 8'h66; 6: data = 8'h3C; default: data = 8'h00; endcase // C
            7'h44: case (row) 0: data = 8'h78; 1: data = 8'h6C; 2: data = 8'h66; 3: data = 8'h66; 4: data = 8'h66; 5: data = 8'h6C; 6: data = 8'h78; default: data = 8'h00; endcase // D
            7'h45: case (row) 0: data = 8'h7E; 1: data = 8'h60; 2: data = 8'h60; 3: data = 8'h7C; 4: data = 8'h60; 5: data = 8'h60; 6: data = 8'h7E; default: data = 8'h00; endcase // E
            7'h46: case (row) 0: data = 8'h7E; 1: data = 8'h60; 2: data = 8'h60; 3: data = 8'h7C; 4: data = 8'h60; 5: data = 8'h60; 6: data = 8'h60; default: data = 8'h00; endcase // F
            7'h47: case (row) 0: data = 8'h3C; 1: data = 8'h66; 2: data = 8'h60; 3: data = 8'h6E; 4: data = 8'h66; 5: data = 8'h66; 6: data = 8'h3E; default: data = 8'h00; endcase // G
            7'h48: case (row) 0: data = 8'h66; 1: data = 8'h66; 2: data = 8'h66; 3: data = 8'h7E; 4: data = 8'h66; 5: data = 8'h66; 6: data = 8'h66; default: data = 8'h00; endcase // H
            7'h49: case (row) 0: data = 8'h3C; 1: data = 8'h18; 2: data = 8'h18; 3: data = 8'h18; 4: data = 8'h18; 5: data = 8'h18; 6: data = 8'h3C; default: data = 8'h00; endcase // I
            7'h4A: case (row) 0: data = 8'h1E; 1: data = 8'h0C; 2: data = 8'h0C; 3: data = 8'h0C; 4: data = 8'h6C; 5: data = 8'h6C; 6: data = 8'h38; default: data = 8'h00; endcase // J
            7'h4B: case (row) 0: data = 8'h66; 1: data = 8'h6C; 2: data = 8'h78; 3: data = 8'h70; 4: data = 8'h78; 5: data = 8'h6C; 6: data = 8'h66; default: data = 8'h00; endcase // K
            7'h4C: case (row) 0: data = 8'h60; 1: data = 8'h60; 2: data = 8'h60; 3: data = 8'h60; 4: data = 8'h60; 5: data = 8'h60; 6: data = 8'h7E; default: data = 8'h00; endcase // L
            7'h4D: case (row) 0: data = 8'h63; 1: data = 8'h77; 2: data = 8'h7F; 3: data = 8'h6B; 4: data = 8'h63; 5: data = 8'h63; 6: data = 8'h63; default: data = 8'h00; endcase // M
            7'h4E: case (row) 0: data = 8'h66; 1: data = 8'h76; 2: data = 8'h7E; 3: data = 8'h7E; 4: data = 8'h6E; 5: data = 8'h66; 6: data = 8'h66; default: data = 8'h00; endcase // N
            7'h4F: case (row) 0: data = 8'h3C; 1: data = 8'h66; 2: data = 8'h66; 3: data = 8'h66; 4: data = 8'h66; 5: data = 8'h66; 6: data = 8'h3C; default: data = 8'h00; endcase // O
            7'h50: case (row) 0: data = 8'h7C; 1: data = 8'h66; 2: data = 8'h66; 3: data = 8'h7C; 4: data = 8'h60; 5: data = 8'h60; 6: data = 8'h60; default: data = 8'h00; endcase // P
            7'h51: case (row) 0: data = 8'h3C; 1: data = 8'h66; 2: data = 8'h66; 3: data = 8'h66; 4: data = 8'h6A; 5: data = 8'h6C; 6: data = 8'h36; default: data = 8'h00; endcase // Q
            7'h52: case (row) 0: data = 8'h7C; 1: data = 8'h66; 2: data = 8'h66; 3: data = 8'h7C; 4: data = 8'h78; 5: data = 8'h6C; 6: data = 8'h66; default: data = 8'h00; endcase // R
            7'h53: case (row) 0: data = 8'h3C; 1: data = 8'h66; 2: data = 8'h60; 3: data = 8'h3C; 4: data = 8'h06; 5: data = 8'h66; 6: data = 8'h3C; default: data = 8'h00; endcase // S
            7'h54: case (row) 0: data = 8'h7E; 1: data = 8'h18; 2: data = 8'h18; 3: data = 8'h18; 4: data = 8'h18; 5: data = 8'h18; 6: data = 8'h18; default: data = 8'h00; endcase // T
            7'h55: case (row) 0: data = 8'h66; 1: data = 8'h66; 2: data = 8'h66; 3: data = 8'h66; 4: data = 8'h66; 5: data = 8'h66; 6: data = 8'h3C; default: data = 8'h00; endcase // U
            7'h56: case (row) 0: data = 8'h66; 1: data = 8'h66; 2: data = 8'h66; 3: data = 8'h66; 4: data = 8'h66; 5: data = 8'h3C; 6: data = 8'h18; default: data = 8'h00; endcase // V
            7'h57: case (row) 0: data = 8'h63; 1: data = 8'h63; 2: data = 8'h63; 3: data = 8'h6B; 4: data = 8'h7F; 5: data = 8'h77; 6: data = 8'h63; default: data = 8'h00; endcase // W
            7'h58: case (row) 0: data = 8'h66; 1: data = 8'h66; 2: data = 8'h3C; 3: data = 8'h18; 4: data = 8'h3C; 5: data = 8'h66; 6: data = 8'h66; default: data = 8'h00; endcase // X
            7'h59: case (row) 0: data = 8'h66; 1: data = 8'h66; 2: data = 8'h66; 3: data = 8'h3C; 4: data = 8'h18; 5: data = 8'h18; 6: data = 8'h18; default: data = 8'h00; endcase // Y
            7'h5A: case (row) 0: data = 8'h7E; 1: data = 8'h06; 2: data = 8'h0C; 3: data = 8'h18; 4: data = 8'h30; 5: data = 8'h60; 6: data = 8'h7E; default: data = 8'h00; endcase // Z

            7'h5B: case (row) 0: data = 8'h3C; 1: data = 8'h30; 2: data = 8'h30; 3: data = 8'h30; 4: data = 8'h30; 5: data = 8'h30; 6: data = 8'h3C; default: data = 8'h00; endcase // [
            7'h5D: case (row) 0: data = 8'h3C; 1: data = 8'h0C; 2: data = 8'h0C; 3: data = 8'h0C; 4: data = 8'h0C; 5: data = 8'h0C; 6: data = 8'h3C; default: data = 8'h00; endcase // ]
            7'h7C: case (row) 0: data = 8'h18; 1: data = 8'h18; 2: data = 8'h18; 3: data = 8'h18; 4: data = 8'h18; 5: data = 8'h18; 6: data = 8'h18; default: data = 8'h00; endcase // |
            default: data = 8'h00;
        endcase
    end

endmodule
`default_nettype wire
