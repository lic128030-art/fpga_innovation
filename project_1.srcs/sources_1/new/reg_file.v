module reg_file
(
input clk,
input rst_n,
input [4:0] rs1,//第一个读地址
input [4:0] rs2,//第二个读地址
input [4:0]  rd,//写地址
input [31:0] wd,//写数据
input        we,//写使能
output[31:0]rd1_data,//第一个读数据
output[31:0]rd2_data //第二个读数据
);

reg [31:0] file_reg[31:0];
assign rd1_data=(rs1==5'd0) ? 32'd0 : file_reg[rs1];//寄存器0为0
assign rd2_data=(rs2==5'd0) ? 32'd0 : file_reg[rs2];

integer i;

always @(posedge clk or negedge rst_n) 
begin
    if(!rst_n)
    begin
        for(i=0;i<32;i=i+1)
        file_reg[i]<=32'b0;
    end
    else
    begin
        if(we&&(rd!=5'd0))
        file_reg[rd]<=wd;
    end
end

endmodule
