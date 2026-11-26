`default_nettype none

module hammer_bedrock_reset (
    input wire clk, arst,
    output wire rst_n
);
    (* altera_attribute = "-name SYNCHRONIZER_IDENTIFICATION \"FORCED IF ASYNCHRONOUS\"" *)
    reg [1:0] release_q /* synthesis preserve dont_replicate */;
    always @(posedge clk or posedge arst) begin
        if (arst) release_q <= 2'b00;
        else release_q <= {release_q[0], 1'b1};
    end
    assign rst_n = !arst && release_q[1];
endmodule

`default_nettype wire
