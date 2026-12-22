/*
 * SPDX-License-Identifier: MIT
 */

`timescale 1 ns / 1 ps

module crc_terms (
    input  wire [127:0] line,
    input  wire [31:0]  state,
    output wire [31:0]  data_term,
    output wire [31:0]  state_term
);

  assign data_term[0] = ^(line & 128'h04D101DF481B4E5AF182FA07EB46DE2F);
  assign data_term[1] = ^(line & 128'h09A203BE90369CB5E305F40FD68DBC5E);
  assign data_term[2] = ^(line & 128'h1344077D206D396BC60BE81FAD1B78BC);
  assign data_term[3] = ^(line & 128'h26880EFA40DA72D78C17D03F5A36F178);
  assign data_term[4] = ^(line & 128'h4D101DF481B4E5AF182FA07EB46DE2F1);
  assign data_term[5] = ^(line & 128'h9A203BE90369CB5E305F40FD68DBC5E2);
  assign data_term[6] = ^(line & 128'h3091760D4EC8D8E6913C7BFD3AF155EA);
  assign data_term[7] = ^(line & 128'h6122EC1A9D91B1CD2278F7FA75E2ABD5);
  assign data_term[8] = ^(line & 128'hC245D8353B23639A44F1EFF4EBC557AB);
  assign data_term[9] = ^(line & 128'h805AB1B53E5D896E786125EE3CCC7178);
  assign data_term[10] = ^(line & 128'h046462B534A05C860140B1DB92DE3CDE);
  assign data_term[11] = ^(line & 128'h08C8C56A6940B90C028163B725BC79BC);
  assign data_term[12] = ^(line & 128'h11918AD4D28172180502C76E4B78F379);
  assign data_term[13] = ^(line & 128'h232315A9A502E4300A058EDC96F1E6F2);
  assign data_term[14] = ^(line & 128'h46462B534A05C860140B1DB92DE3CDE4);
  assign data_term[15] = ^(line & 128'h8C8C56A6940B90C028163B725BC79BC9);
  assign data_term[16] = ^(line & 128'h1DC9AC92600C6FDAA1AE8CE35CC9E9BC);
  assign data_term[17] = ^(line & 128'h3B935924C018DFB5435D19C6B993D378);
  assign data_term[18] = ^(line & 128'h7726B2498031BF6A86BA338D7327A6F0);
  assign data_term[19] = ^(line & 128'hEE4D649300637ED50D74671AE64F4DE1);
  assign data_term[20] = ^(line & 128'hD84BC8F948DDB3F0EB6A343227D845EC);
  assign data_term[21] = ^(line & 128'hB446902DD9A029BB27569263A4F655F7);
  assign data_term[22] = ^(line & 128'h6C5C2184FB5B1D2CBF2FDEC0A2AA75C1);
  assign data_term[23] = ^(line & 128'hD8B84309F6B63A597E5FBD814554EB82);
  assign data_term[24] = ^(line & 128'hB5A187CCA5773AE80D3D810561EF092A);
  assign data_term[25] = ^(line & 128'h6F920E4602F53B8AEBF9F80D2898CC7B);
  assign data_term[26] = ^(line & 128'hDF241C8C05EA7715D7F3F01A513198F7);
  assign data_term[27] = ^(line & 128'hBA9938C743CFA0715E651A334925EFC1);
  assign data_term[28] = ^(line & 128'h71E37051CF840EB84D48CE61790D01AC);
  assign data_term[29] = ^(line & 128'hE3C6E0A39F081D709A919CC2F21A0359);
  assign data_term[30] = ^(line & 128'hC35CC098760B74BBC4A1C3820F72D89C);
  assign data_term[31] = ^(line & 128'h826880EFA40DA72D78C17D03F5A36F17);

  assign state_term[0] = ^(state & 32'hEB46DE2F);
  assign state_term[1] = ^(state & 32'hD68DBC5E);
  assign state_term[2] = ^(state & 32'hAD1B78BC);
  assign state_term[3] = ^(state & 32'h5A36F178);
  assign state_term[4] = ^(state & 32'hB46DE2F1);
  assign state_term[5] = ^(state & 32'h68DBC5E2);
  assign state_term[6] = ^(state & 32'h3AF155EA);
  assign state_term[7] = ^(state & 32'h75E2ABD5);
  assign state_term[8] = ^(state & 32'hEBC557AB);
  assign state_term[9] = ^(state & 32'h3CCC7178);
  assign state_term[10] = ^(state & 32'h92DE3CDE);
  assign state_term[11] = ^(state & 32'h25BC79BC);
  assign state_term[12] = ^(state & 32'h4B78F379);
  assign state_term[13] = ^(state & 32'h96F1E6F2);
  assign state_term[14] = ^(state & 32'h2DE3CDE4);
  assign state_term[15] = ^(state & 32'h5BC79BC9);
  assign state_term[16] = ^(state & 32'h5CC9E9BC);
  assign state_term[17] = ^(state & 32'hB993D378);
  assign state_term[18] = ^(state & 32'h7327A6F0);
  assign state_term[19] = ^(state & 32'hE64F4DE1);
  assign state_term[20] = ^(state & 32'h27D845EC);
  assign state_term[21] = ^(state & 32'hA4F655F7);
  assign state_term[22] = ^(state & 32'hA2AA75C1);
  assign state_term[23] = ^(state & 32'h4554EB82);
  assign state_term[24] = ^(state & 32'h61EF092A);
  assign state_term[25] = ^(state & 32'h2898CC7B);
  assign state_term[26] = ^(state & 32'h513198F7);
  assign state_term[27] = ^(state & 32'h4925EFC1);
  assign state_term[28] = ^(state & 32'h790D01AC);
  assign state_term[29] = ^(state & 32'hF21A0359);
  assign state_term[30] = ^(state & 32'h0F72D89C);
  assign state_term[31] = ^(state & 32'hF5A36F17);

endmodule
