
module wb_stage
(
input [1:0]  ResultSrc,      // 写回数据来源：ALU结果、Memory读取数据、PC+4
input [31:0] pc_plus4,
input [31:0] alu_result,
input [31:0] mem_data,
input [31:0] csr_data,

output reg [31:0] wb_data
);

 // 写回数据来源：ALU结果、Memory读取数据、PC+4
 localparam    [1:0]   wb_alu     =  2'b00;
 localparam    [1:0]   wb_mem     =  2'b01;
 localparam    [1:0]   wb_pc4     =  2'b10;
 localparam    [1:0]   wb_csr     =  2'b11;

always @(*) 
begin
    case (ResultSrc)
        wb_alu:wb_data=alu_result;
        wb_mem:wb_data=mem_data;
        wb_pc4:wb_data=pc_plus4;
        wb_csr:wb_data=csr_data;
        default:wb_data=alu_result;
    endcase    
end
endmodule
