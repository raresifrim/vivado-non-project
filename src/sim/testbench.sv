module tb();

    logic clk;
    logic rstn;
    logic [1:0] counter;
    logic even;

    counter dut(.clk(clk), .rstn(rstn), .counter(counter), .even(even));

    always #5 clk = ~clk;

    initial begin
        $dumpfile("dump.vcd");
        $dumpvars(0, tb);
        $monitor ("[$monitor] time=%0t clk=0x%0h rstn=0x%0h counter=0x%0h", $time, clk, rstn, counter);
        #0 rstn = 0; clk = 0;
        #10 rstn = 1;
        #50 rstn = 0;
        #10 rstn = 1;
        #50 $finish;
    end

endmodule