`default_nettype none

module hammer_bedrock_restart (
    input wire clk, rst_n, quiescent,
    output reg restart_q /* synthesis preserve dont_replicate */,
    output reg restart_ack_q /* synthesis preserve dont_replicate */,
    output reg running_q /* synthesis preserve dont_replicate */,
    output wire online,
    input wire peer_restart, peer_restart_ack, peer_running
);
    reg lowering;
    (* altera_attribute = "-name SYNCHRONIZER_IDENTIFICATION \"FORCED IF ASYNCHRONOUS\"" *)
    reg [1:0] restart_sync /* synthesis preserve dont_replicate */;
    (* altera_attribute = "-name SYNCHRONIZER_IDENTIFICATION \"FORCED IF ASYNCHRONOUS\"" *)
    reg [1:0] restart_ack_sync /* synthesis preserve dont_replicate */;
    (* altera_attribute = "-name SYNCHRONIZER_IDENTIFICATION \"FORCED IF ASYNCHRONOUS\"" *)
    reg [1:0] running_sync /* synthesis preserve dont_replicate */;

    assign online = running_q && running_sync[1] && !restart_sync[1];
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            restart_sync <= 0;
            restart_ack_sync <= 0;
            running_sync <= 0;
            restart_q <= 1;
            restart_ack_q <= 0;
            running_q <= 0;
            lowering <= 0;
        end else begin
            restart_sync <= {restart_sync[0], peer_restart};
            restart_ack_sync <= {restart_ack_sync[0], peer_restart_ack};
            running_sync <= {running_sync[0], peer_running};

            if (!restart_sync[1]) restart_ack_q <= 0;
            else if (quiescent) restart_ack_q <= 1;

            // Hold each reset announcement until the peer drains the old session.
            if (restart_q && restart_ack_sync[1]) begin
                restart_q <= 0;
                lowering <= 1;
            end else if (lowering && !restart_ack_sync[1]) begin
                lowering <= 0;
                running_q <= 1;
            end
        end
    end
endmodule

`default_nettype wire
