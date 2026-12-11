// Generated art ROMs: 8x8 block textures, item icons, player sprite, font.
// Each block uses a 4-color palette; texel index = row*8 + column.

module block_art (
    input logic [4:0] tile,
    input logic [2:0] u, v,
    output logic [23:0] rgb,
    output logic clear
);
    logic [127:0] bits;
    logic [95:0] pal;
    logic [1:0] idx;
    logic leafy;
    always_comb begin
        leafy = 1'b0;
        case (tile)
            5'd1: begin // GRASS
                bits = 128'h0404515145457676abaabaaeaaeaeaab;
                pal = 96'h6B42208B5A2B3E8A265BB33A;
            end
            5'd2: begin // DIRT
                bits = 128'h080410300080c102080000c484020020;
                pal = 96'h553217A0703C6B42208B5A2B;
            end
            5'd3: begin // SAND
                bits = 128'h0100200800c040100800000730400020;
                pal = 96'hBCA868F1E8BED1BF7EE3D59B;
            end
            5'd4: begin // GRAVEL
                bits = 128'h2817a41f53a00fa4a4079d2b1f185000;
                pal = 96'h4D4A47ABA59E6D69658C8782;
            end
            5'd5: begin // STONE
                bits = 128'h010a200000d0500000210b00800c0500;
                pal = 96'h626262A2A2A27B7B7B8E8E8E;
            end
            5'd6: begin // IRON
                bits = 128'h01002c013800006c40380b000e040000;
                pal = 96'hA97A5ADDB4976E6E6E8E8E8E;
            end
            5'd7: begin // GOLD
                bits = 128'h00101b000e00002c04382c0038040000;
                pal = 96'hC79A16FCEB4E6E6E6E8E8E8E;
            end
            5'd8: begin // BEDROCK
                bits = 128'h16347014097093424c06349ca1344e10;
                pal = 96'h1111116E6E6E2626264A4A4A;
            end
            5'd9: begin // OAK_LOG
                bits = 128'h121c121c321412341e1c121c12dc121c;
                pal = 96'h3528168A6A424E3A226B5032;
            end
            5'd10: begin // BIRCH_LOG
                bits = 128'h301028103034100a3430a0303110100a;
                pal = 96'hF3F2EC2E2E2EB6B3A9DAD8CF;
            end
            5'd11: begin // SPRUCE_LOG
                bits = 128'h1e1c121c1234321c121c1e1c121412dc;
                pal = 96'h24170E62473037261A4C3521;
            end
            5'd12: begin // OAK_PLANK
                bits = 128'h00802004ffff10200000ffff08014000;
                pal = 96'h6E5230CBA9729C7A48B8945F;
            end
            5'd13: begin // BIRCH_PLANK
                bits = 128'h00802004ffff10200000ffff08014000;
                pal = 96'h9A8A52E8DCA8C2B276D9CB8E;
            end
            5'd14: begin // SPRUCE_PLANK
                bits = 128'h00802004ffff10200000ffff08014000;
                pal = 96'h45301C8E6A44684A2C7C5A38;
            end
            5'd15: begin // OAK_LEAVES
                bits = 128'h24c81214c81285304223312488111320;
                pal = 96'h0000005BAE3D2C6B1E3F8F2B;
                leafy = 1'b1;
            end
            5'd16: begin // SPRUCE_LEAVES
                bits = 128'h24c81214c81285304223312488111320;
                pal = 96'h000000418A62214D352F6A4A;
                leafy = 1'b1;
            end
            5'd17: begin // PASSAGE
                bits = 128'h00001aa42ff82d782ff82d781aa40000;
                pal = 96'h2020203A3A3A6C6C6C8A8A8A;
            end
            5'd18: begin // OAK_LOG
                bits = 128'h121c121c321412341e1c121c12dc121c;
                pal = 96'h3528168A6A424E3A226B5032;
            end
            5'd19: begin // BIRCH_LOG
                bits = 128'h301028103034100a3430a0303110100a;
                pal = 96'hF3F2EC2E2E2EB6B3A9DAD8CF;
            end
            5'd20: begin // SPRUCE_LOG
                bits = 128'h1e1c121c1234321c121c1e1c121412dc;
                pal = 96'h24170E62473037261A4C3521;
            end
            5'd21: begin // BIRCH_LEAVES
                bits = 128'h24c81214c81285304223312488111320;
                pal = 96'h0000009CC65A5E8C2C7DAF3E;
                leafy = 1'b1;
            end
            5'd22: begin // COBBLE
                bits = 128'h40a00f42b00e858000bce40603005825;
                pal = 96'h3E3E3EA0A0A05E5E5E7F7F7F;
            end
            5'd23: begin // COAL_ORE
                bits = 128'h01002c013800006c40380b000e040000;
                pal = 96'h3A3A3A1E1E1E6E6E6E8E8E8E;
            end
            5'd24: begin // TABLE
                bits = 128'haaaa9ddeb776aaaa403173314cc15555;
                pal = 96'h9C7A484E3A227A5C34B8945F;
            end
            5'd25: begin // FURNACE
                bits = 128'h555540014551469147d1455140015555;
                pal = 96'hC040102A2A2A6A6A6A8E8E8E;
            end
            5'd26: begin // GLASS
                bits = 128'h55557bfd7efd7ffd7fed7ff97ffd5555;
                pal = 96'h000000FFFFFFA8D8E0DDF4F8;
                leafy = 1'b1;
            end
            default: begin bits = '0; pal = '0; end
        endcase
        idx = bits[127 - {v, u, 1'b0} -: 2];
        rgb = pal[idx*24 +: 24];
        clear = leafy && idx == 2'd3;
    end
endmodule

// Icon for a non-block item: 2-bit shape (0 clear) and a 3-color palette.
// Tools are 37 + kind*4 + tier: the shape comes from the kind, colors from the tier.
module item_art (
    input logic [5:0] item,
    input logic [2:0] u, v,
    output logic [23:0] rgb,
    output logic clear
);
    logic [127:0] bits;
    logic [71:0] pal;      // color 3, 2, 1
    logic [1:0] idx;
    always_comb begin
        case (item)
            6'd32: begin bits = 128'h00050014005001400500140050004000; pal = 72'h7A5A347A5A347A5A34; end
            6'd37: begin bits = 128'h3aace14b814201400140014001400140; pal = 72'h7A5C34B8945F7A5A34; end
            6'd38: begin bits = 128'h3aace14b814201400140014001400140; pal = 72'h5E5E5E9A9A9A7A5A34; end
            6'd39: begin bits = 128'h3aace14b814201400140014001400140; pal = 72'hA8A8A8ECECEC7A5A34; end
            6'd40: begin bits = 128'h3aace14b814201400140014001400140; pal = 72'hC79A16FCEB4E7A5A34; end
            6'd41: begin bits = 128'h3940e940a940e9403d40014001400140; pal = 72'h7A5C34B8945F7A5A34; end
            6'd42: begin bits = 128'h3940e940a940e9403d40014001400140; pal = 72'h5E5E5E9A9A9A7A5A34; end
            6'd43: begin bits = 128'h3940e940a940e9403d40014001400140; pal = 72'hA8A8A8ECECEC7A5A34; end
            6'd44: begin bits = 128'h3940e940a940e9403d40014001400140; pal = 72'hC79A16FCEB4E7A5A34; end
            6'd45: begin bits = 128'h02800aa00aa00eb003c0014001400550; pal = 72'h7A5C34B8945F7A5A34; end
            6'd46: begin bits = 128'h02800aa00aa00eb003c0014001400550; pal = 72'h5E5E5E9A9A9A7A5A34; end
            6'd47: begin bits = 128'h02800aa00aa00eb003c0014001400550; pal = 72'hA8A8A8ECECEC7A5A34; end
            6'd48: begin bits = 128'h02800aa00aa00eb003c0014001400550; pal = 72'hC79A16FCEB4E7A5A34; end
            6'd49: begin bits = 128'h00b002c002c002c002c03ffc01400140; pal = 72'h7A5C34B8945F7A5A34; end
            6'd50: begin bits = 128'h00b002c002c002c002c03ffc01400140; pal = 72'h5E5E5E9A9A9A7A5A34; end
            6'd51: begin bits = 128'h00b002c002c002c002c03ffc01400140; pal = 72'hA8A8A8ECECEC7A5A34; end
            6'd52: begin bits = 128'h00b002c002c002c002c03ffc01400140; pal = 72'hC79A16FCEB4E7A5A34; end
            6'd33: begin bits = 128'h000006901ae41fa41bf4069001400000; pal = 72'h5E5E5E3C3C3C1A1A1A; end
            6'd34: begin bits = 128'h000006901ae41fa41bf4069001400000; pal = 72'h6A56404A3A2C2A2018; end
            6'd35: begin bits = 128'h00000000015506a91aad7ffd55550000; pal = 72'hB8B8B8E8E8E87A7A7A; end
            6'd36: begin bits = 128'h00000000015506a91aad7ffd55550000; pal = 72'hDBA213FCEE4BA07810; end
            6'd59: begin bits = 128'h0000000002000b6027e49fe66aa90000; pal = 72'h9A9A9A6A6A6A3A3A3A; end
            6'd60: begin bits = 128'h000005501ae41ba406b401a400500000; pal = 72'h6B8E23A0522D5A2A1A; end
            6'd61: begin bits = 128'h000a002a0064019006401900a800a000; pal = 72'hF4F4E8F4F4E8C8C8B4; end
            6'd62: begin bits = 128'h003f000f0013004001008400a000a800; pal = 72'h9A9A9AF0F0F08A6A42; end
            6'd63: begin bits = 128'h00001000040004100144000400010000; pal = 72'hC8C8C8C8C8C8F0F0F0; end
            default: begin bits = '0; pal = '0; end
        endcase
        idx = bits[127 - {v, u, 1'b0} -: 2];
        rgb = idx == 2'd3 ? pal[71:48] : (idx == 2'd2 ? pal[47:24] : pal[23:0]);
        clear = idx == 2'd0;
    end
endmodule

// Heart for the health bar. kind: 0 empty, 1 half, 2 full.
module heart_art (
    input logic [1:0] kind,
    input logic [2:0] u, v,
    output logic [23:0] rgb,
    output logic clear
);
    logic [7:0] row_k, row_r, row_w;
    always_comb begin
        case (v)
            3'd0: begin row_k = 8'h6c; row_r = 8'h00; row_w = 8'h00; end
            3'd1: begin row_k = 8'h92; row_r = 8'h6c; row_w = 8'h00; end
            3'd2: begin row_k = 8'h82; row_r = 8'h5c; row_w = 8'h20; end
            3'd3: begin row_k = 8'h82; row_r = 8'h7c; row_w = 8'h00; end
            3'd4: begin row_k = 8'h44; row_r = 8'h38; row_w = 8'h00; end
            3'd5: begin row_k = 8'h28; row_r = 8'h10; row_w = 8'h00; end
            3'd6: begin row_k = 8'h10; row_r = 8'h00; row_w = 8'h00; end
            3'd7: begin row_k = 8'h00; row_r = 8'h00; row_w = 8'h00; end
            default: begin row_k = 0; row_r = 0; row_w = 0; end
        endcase
        clear = !(row_k[7 - u] || row_r[7 - u] || row_w[7 - u]);
        if (row_k[7 - u]) rgb = 24'h1A0A0A;
        else if (kind == 2'd2 || (kind == 2'd1 && u < 4))
            rgb = row_w[7 - u] ? 24'hFFC8C8 : 24'hE01818;
        else rgb = 24'h3C1C1C;
    end
endmodule

// Furnace flame for the furnace screen; grey when not burning.
module flame_art (
    input logic lit,
    input logic [2:0] u, v,
    output logic [23:0] rgb,
    output logic clear
);
    logic [15:0] line;
    logic [1:0] idx;
    always_comb begin
        case (v)
            3'd0: line = 16'h0040;
            3'd1: line = 16'h0140;
            3'd2: line = 16'h0644;
            3'd3: line = 16'h1a94;
            3'd4: line = 16'h1ba5;
            3'd5: line = 16'h6fe9;
            3'd6: line = 16'h6ff9;
            3'd7: line = 16'h1aa4;
            default: line = 0;
        endcase
        idx = line[15 - {u, 1'b0} -: 2];
        clear = idx == 0;
        if (!lit) rgb = 24'h4A4A4A;
        else rgb = idx == 2'd1 ? 24'hFF6A00 : (idx == 2'd2 ? 24'hFFC000 : 24'hFFF0A0);
    end
endmodule

// Player sprite, 12 x 28, facing right. Column 0 is the back of the player.
module player_art (
    input logic [3:0] col,
    input logic [4:0] row,
    input logic stride,
    output logic [23:0] rgb,
    output logic clear
);
    logic [47:0] line;
    logic [3:0] idx;
    always_comb begin
        case ({stride, row})
            6'd0: line = 48'h000111110000;
            6'd1: line = 48'h001222221100;
            6'd2: line = 48'h012222222141;
            6'd3: line = 48'h012222222144;
            6'd4: line = 48'h133333333331;
            6'd5: line = 48'h015555555510;
            6'd6: line = 48'h015555577510;
            6'd7: line = 48'h015555578510;
            6'd8: line = 48'h015655555551;
            6'd9: line = 48'h015555555510;
            6'd10: line = 48'h015555599510;
            6'd11: line = 48'h001555555100;
            6'd12: line = 48'h0011aaaa1100;
            6'd13: line = 48'h01aaaaaaaa10;
            6'd14: line = 48'h1aacaaaacaa1;
            6'd15: line = 48'h1aacaaaacaa1;
            6'd16: line = 48'h1abccccccb51;
            6'd17: line = 48'h151cceecc151;
            6'd18: line = 48'h010cccccc010;
            6'd19: line = 48'h000cccccc000;
            6'd20: line = 48'h000ccddcc000;
            6'd21: line = 48'h000cc10cc000;
            6'd22: line = 48'h000cc10cc000;
            6'd23: line = 48'h000cc10cc000;
            6'd24: line = 48'h001ff10ff100;
            6'd25: line = 48'h001fff1fff10;
            6'd26: line = 48'h001111011110;
            6'd27: line = 48'h000000000000;
            6'd32: line = 48'h000111110000;
            6'd33: line = 48'h001222221100;
            6'd34: line = 48'h012222222141;
            6'd35: line = 48'h012222222144;
            6'd36: line = 48'h133333333331;
            6'd37: line = 48'h015555555510;
            6'd38: line = 48'h015555577510;
            6'd39: line = 48'h015555578510;
            6'd40: line = 48'h015655555551;
            6'd41: line = 48'h015555555510;
            6'd42: line = 48'h015555599510;
            6'd43: line = 48'h001555555100;
            6'd44: line = 48'h0011aaaa1100;
            6'd45: line = 48'h01aaaaaaaa10;
            6'd46: line = 48'h1aacaaaacaa1;
            6'd47: line = 48'h1aacaaaacaa1;
            6'd48: line = 48'h1abccccccb51;
            6'd49: line = 48'h151cceecc151;
            6'd50: line = 48'h010cccccc010;
            6'd51: line = 48'h000cccccc000;
            6'd52: line = 48'h000ccddcc000;
            6'd53: line = 48'h00cc1000cc00;
            6'd54: line = 48'h00cc1000cc00;
            6'd55: line = 48'h0cc100000cc0;
            6'd56: line = 48'h01ff10001ff1;
            6'd57: line = 48'h1fff10001fff;
            6'd58: line = 48'h111100001111;
            6'd59: line = 48'h000000000000;
            default: line = '0;
        endcase
        idx = col < 12 ? line[47 - col*4 -: 4] : 4'd0;
        case (idx)
            4'd1: rgb = 24'h1F1B24;
            4'd2: rgb = 24'hF2C230;
            4'd3: rgb = 24'hC08F1C;
            4'd4: rgb = 24'hFFF7A8;
            4'd5: rgb = 24'hF1C6A0;
            4'd6: rgb = 24'hD29C76;
            4'd7: rgb = 24'hFFFFFF;
            4'd8: rgb = 24'h1A1A2A;
            4'd9: rgb = 24'h8E3B32;
            4'd10: rgb = 24'hD9542C;
            4'd11: rgb = 24'hA43A1C;
            4'd12: rgb = 24'h3D62B5;
            4'd13: rgb = 24'h2A4686;
            4'd14: rgb = 24'hF2D45C;
            4'd15: rgb = 24'h5A3A22;
            default: rgb = 24'h000000;
        endcase
        clear = idx == 4'd0;
    end
endmodule

// 5 x 7 font. pixels[4] is the leftmost column.
module font_rom (
    input logic [7:0] character,
    input logic [2:0] row,
    output logic [4:0] pixels
);
    logic [34:0] bitmap;
    always_comb begin
        case (character)
            8'h41: bitmap = 35'h3a31fc631; // A
            8'h42: bitmap = 35'h7a31f463e; // B
            8'h43: bitmap = 35'h3e108420f; // C
            8'h44: bitmap = 35'h7a318c63e; // D
            8'h45: bitmap = 35'h7e10f421f; // E
            8'h46: bitmap = 35'h7e10f4210; // F
            8'h47: bitmap = 35'h3e109c62f; // G
            8'h48: bitmap = 35'h4631fc631; // H
            8'h49: bitmap = 35'h7c842109f; // I
            8'h4a: bitmap = 35'h1c4210a4c; // J
            8'h4b: bitmap = 35'h4654c5251; // K
            8'h4c: bitmap = 35'h42108421f; // L
            8'h4d: bitmap = 35'h4775ac631; // M
            8'h4e: bitmap = 35'h47359c631; // N
            8'h4f: bitmap = 35'h3a318c62e; // O
            8'h50: bitmap = 35'h7a31f4210; // P
            8'h51: bitmap = 35'h3a318d64d; // Q
            8'h52: bitmap = 35'h7a31f5251; // R
            8'h53: bitmap = 35'h3e107043e; // S
            8'h54: bitmap = 35'h7c8421084; // T
            8'h55: bitmap = 35'h46318c62e; // U
            8'h56: bitmap = 35'h46318c544; // V
            8'h57: bitmap = 35'h4631ad6aa; // W
            8'h58: bitmap = 35'h462a22a31; // X
            8'h59: bitmap = 35'h462a21084; // Y
            8'h5a: bitmap = 35'h7c222221f; // Z
            8'h30: bitmap = 35'h3a33ae62e; // 0
            8'h31: bitmap = 35'h11842108e; // 1
            8'h32: bitmap = 35'h3a211111f; // 2
            8'h33: bitmap = 35'h78217043e; // 3
            8'h34: bitmap = 35'h08ca97c42; // 4
            8'h35: bitmap = 35'h7e1e0862e; // 5
            8'h36: bitmap = 35'h3a10f462e; // 6
            8'h37: bitmap = 35'h7c2222108; // 7
            8'h38: bitmap = 35'h3a317462e; // 8
            8'h39: bitmap = 35'h3a317842e; // 9
            8'h3a: bitmap = 35'h008401080; // :
            8'h2e: bitmap = 35'h00000018c; // .
            8'h2c: bitmap = 35'h000003088; // ,
            8'h2d: bitmap = 35'h0000f8000; // -
            8'h2f: bitmap = 35'h044222110; // /
            8'h3e: bitmap = 35'h208208888; // >
            8'h3c: bitmap = 35'h088882082; // <
            8'h3d: bitmap = 35'h001f07c00; // =
            8'h2b: bitmap = 35'h0084f9080; // +
            8'h28: bitmap = 35'h088842082; // (
            8'h29: bitmap = 35'h208210888; // )
            8'h21: bitmap = 35'h108421004; // !
            8'h3f: bitmap = 35'h3a2111004; // ?
            8'h27: bitmap = 35'h108800000; // '
            8'h2a: bitmap = 35'h02aefbaa0; // *
            8'h23: bitmap = 35'h295f57d4a; // #
            8'h5f: bitmap = 35'h00000001f; // _
            default: bitmap = '0;
        endcase
        pixels = row < 7 ? bitmap[34 - row*5 -: 5] : 5'b0;
    end
endmodule
