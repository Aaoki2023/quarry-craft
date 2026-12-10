module hud_glyph_rom (
    input logic [7:0] character,
    input logic [2:0] row,
    output logic [4:0] pixels
);
    logic [34:0] bitmap;
    always_comb begin
        case (character)
            "0": bitmap = 35'h3a33ae62e;
            "1": bitmap = 35'h11842108e;
            "2": bitmap = 35'h3a211111f;
            "3": bitmap = 35'h78217043e;
            "4": bitmap = 35'h08ca97c42;
            "5": bitmap = 35'h7e10f043e;
            "6": bitmap = 35'h3a10f462e;
            "7": bitmap = 35'h7c2222108;
            "8": bitmap = 35'h3a317462e;
            "9": bitmap = 35'h3a317842e;
            "A": bitmap = 35'h3a31fc631;
            "B": bitmap = 35'h7a31f463e;
            "C": bitmap = 35'h3e108420f;
            "D": bitmap = 35'h7a318c63e;
            "E": bitmap = 35'h7e10f421f;
            "I": bitmap = 35'h7c842109f;
            "L": bitmap = 35'h42108421f;
            "M": bitmap = 35'h47758c631;
            "N": bitmap = 35'h47359c631;
            "O": bitmap = 35'h3a318c62e;
            "P": bitmap = 35'h7a31f4210;
            "R": bitmap = 35'h7a31f5251;
            "S": bitmap = 35'h3e107043e;
            "T": bitmap = 35'h7c8421084;
            "U": bitmap = 35'h46318c62e;
            "Y": bitmap = 35'h463151084;
            ":": bitmap = 35'h008401080;
            default: bitmap = 0;
        endcase
        pixels = row < 7 ? bitmap[34-row*5 -: 5] : 5'b0;
    end
endmodule
