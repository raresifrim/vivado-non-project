module clk_div (
  input logic clk_in,
  input logic rstn,
  output logic clk_out
);
  logic [23:0] counter;
  always_ff@(posedge clk_in or negedge rstn) begin
    if(!rstn)
      counter <= '0;
    else
      counter <= counter + 1'b1;
    end

  assign clk_out = counter[23];

endmodule
