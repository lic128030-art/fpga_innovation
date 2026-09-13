
module control
(
input [1:0] pc_sel,
output reg  flush
);

always @(*) 
begin
    case (pc_sel)
        2'b00:flush=0;
        2'b01:flush=1;
        2'b10:flush=1;
        default:flush=0;
    endcase
end

endmodule
