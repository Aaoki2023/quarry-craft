module hud_glyph_rom (
    input logic [7:0] character,
    input logic [2:0] row,
    output logic [4:0] pixels
);
    logic [34:0] bitmap;
    always_comb begin
        case (character)
            "0": bitmap = 'h3a33ae62e;
            "1": bitmap = 'h11842108e;
            "2": bitmap = 'h3a211111f;
            "3": bitmap = 'h78217043e;
            "4": bitmap = 'h08ca97c42;
            "5": bitmap = 'h7e10f043e;
            "6": bitmap = 'h3a10f462e;
            "7": bitmap = 'h7c2222108;
            "8": bitmap = 'h3a317462e;
            "9": bitmap = 'h3a317842e;
            "A": bitmap = 'h3a31fc631;
            "B": bitmap = 'h7a31f463e;
            "C": bitmap = 'h3e108420f;
            "D": bitmap = 'h7a318c63e;
            "E": bitmap = 'h7e10f421f;
            "I": bitmap = 'h7c842109f;
            "L": bitmap = 'h42108421f;
            "M": bitmap = 'h47758c631;
            "N": bitmap = 'h47359c631;
            "O": bitmap = 'h3a318c62e;
            "P": bitmap = 'h7a31f4210;
            "R": bitmap = 'h7a31f5251;
            "S": bitmap = 'h3e107043e;
            "T": bitmap = 'h7c8421084;
            "U": bitmap = 'h46318c62e;
            "Y": bitmap = 'h463151084;
            ":": bitmap = 'h008401080;
            default: bitmap = 0;
        endcase
        pixels = row < 7 ? bitmap[34-row*5 -: 5] : 5'b0;
    end
endmodule
