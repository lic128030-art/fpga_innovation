module ex_stage
(
input [31:0] pc,
input        ALUSrcA,       // ALU第一个操作数选择：0=rs1_data，1=PC
input        ALUSrcB,       // ALU第二个操作数选择：0=rs2_data，1=立即数
input [3:0]  ALUControl,    // ALU运算控制：ADD、SUB、AND、OR、XOR、SLL、SRL、SRA、SLT、SLTU等
input [2:0]  BranchType,   // 分支类型：NONE、BEQ、BNE、BLT、BGE、BLTU、BGEU
input [1:0]  JumpType,     // 跳转类型：NONE、JAL、JALR
input [31:0] imm,
input [4:0]  rs1,
input [4:0]  rs2,
input [31:0] rd1_data,
input [31:0] rd2_data,
output reg [31:0] alu_result,
output reg [1:0]       pc_sel,
output[31:0] pc_branch_jal_target,
output[31:0] pc_jalr_target,
output wire [31:0] StoreData//要写入内存的数据
);

// ALU运算控制：ADD、SUB、AND、OR、XOR、SLL、SRL、SRA、SLT、SLTU等
 localparam    [3:0]   alu_add=   4'b0000;//加法
 localparam    [3:0]   alu_sub=   4'b0001;//减法
 localparam    [3:0]   alu_and=   4'b0010;//按位与 全一出一
 localparam    [3:0]   alu_or =   4'b0011;//按位或 有一出一
 localparam    [3:0]   alu_xor=   4'b0100;//按位异或 不同出一
 localparam    [3:0]   alu_sll=   4'b0101;//逻辑左移
 localparam    [3:0]   alu_srl=   4'b0110;//逻辑右移
 localparam    [3:0]   alu_sra=   4'b0111;//算数右移
 localparam    [3:0]   alu_slt=   4'b1000;//有符号小于
 localparam    [3:0]   alu_sltu=  4'b1001;//无符号小于
 localparam    [3:0]   alu_pass=  4'b1010;  // 直接输出B，用于LUI
 localparam    [3:0]   alu_mul    = 4'b1011;
 localparam    [3:0]   alu_mulh   = 4'b1100;
 localparam    [3:0]   alu_mulhsu = 4'b1101;
 localparam    [3:0]   alu_mulhu  = 4'b1110;
 // 分支类型：NONE、BEQ、BNE、BLT、BGE、BLTU、BGEU
 localparam    [2:0]   br_none =  3'b000;
 localparam    [2:0]   br_beq  =  3'b001;//相等则改pc      （有符号）
 localparam    [2:0]   br_bne  =  3'b010;//不相等则改pc    （有符号）
 localparam    [2:0]   br_blt  =  3'b011;//小于则改pc      （有符号）
 localparam    [2:0]   br_bge  =  3'b100;//大于或等于则改pc（有符号）
 localparam    [2:0]   br_bltu =  3'b101;//小于则改pc      （无符号）
 localparam    [2:0]   br_bgeu =  3'b110;//大于或等于则改pc（无符号）
 // 跳转类型：NONE、JAL、JALR
 localparam    [1:0]   jump_none  =  2'b00;
 localparam    [1:0]   jump_jal   =  2'b01;
 localparam    [1:0]   jump_jalr  =  2'b10;


 wire [31:0] alu_a;
 wire [31:0] alu_b;

assign alu_a=(ALUSrcA==0)? rd1_data :pc;
assign alu_b=(ALUSrcB==0)? rd2_data :imm;
// 64-bit products for multiply instructions (M extension)
wire signed [63:0] mul_a_s = $signed(alu_a);
wire signed [63:0] mul_b_s = $signed(alu_b);
wire        [63:0] mul_a_u = {32'd0, alu_a};
wire        [63:0] mul_b_u = {32'd0, alu_b};
wire signed [63:0] mul_prod_ss = mul_a_s * mul_b_s;
wire signed [63:0] mul_prod_su = mul_a_s * $signed(mul_b_u);
wire        [63:0] mul_prod_uu = mul_a_u * mul_b_u;

always @(*)
begin
alu_result=32'b0;
case (ALUControl)
    alu_add:alu_result=alu_a+alu_b;
    alu_sub:alu_result=alu_a-alu_b;
    alu_and:alu_result=alu_a&alu_b;
    alu_or :alu_result=alu_a|alu_b;
    alu_xor:alu_result=alu_a^alu_b;
    alu_sll:alu_result=alu_a<<alu_b[4:0];
    alu_srl:alu_result=alu_a>>alu_b[4:0];
    alu_sra:alu_result=$signed(alu_a) >>> alu_b[4:0];
    alu_slt:alu_result=($signed(alu_a) < $signed(alu_b));
    alu_sltu:alu_result=alu_a < alu_b;
    alu_pass:alu_result=alu_b;
    alu_mul:alu_result=mul_prod_ss[31:0];
    alu_mulh:alu_result=mul_prod_ss[63:32];
    alu_mulhsu:alu_result=mul_prod_su[63:32];
    alu_mulhu:alu_result=mul_prod_uu[63:32];
    default: alu_result=alu_a+alu_b;
endcase
end

assign pc_branch_jal_target = pc + imm;
assign pc_jalr_target=(rd1_data+imm) & ~32'h1;  // RISC-V 规范：JALR 目标地址 bit0 清零
always @(*)
begin
pc_sel=2'b00;
case (BranchType)
    br_beq:pc_sel=(rd1_data==rd2_data)?2'b01:2'b00;
    br_bne:pc_sel=(rd1_data!=rd2_data)?2'b01:2'b00;
    br_blt:pc_sel=($signed(rd1_data)<$signed(rd2_data))?2'b01:2'b00;
    br_bge:pc_sel=($signed(rd1_data)>=$signed(rd2_data))?2'b01:2'b00;
    br_bltu:pc_sel=(rd1_data<rd2_data)?2'b01:2'b00;
    br_bgeu:pc_sel=(rd1_data>=rd2_data)?2'b01:2'b00;
    default:
    begin
    case (JumpType)
        jump_jal:pc_sel=2'b01;
        jump_jalr:pc_sel=2'b10;
        jump_none:pc_sel=2'b00;
        default: pc_sel=2'b00;
    endcase
    end
endcase
end

assign StoreData = rd2_data;

endmodule
