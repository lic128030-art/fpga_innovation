
module id_stage
(
input [31:0] instruction,
output[4:0]  rs1,
output[4:0]  rs2,
output[4:0]  rd,
output[31:0] imm,
//EX阶段控制信号 
output reg        ALUSrcA,       // ALU第一个操作数选择：0=rs1_data，1=PC
output reg        ALUSrcB,       // ALU第二个操作数选择：0=rs2_data，1=立即数
output reg [3:0]  ALUControl,    // ALU运算控制：ADD、SUB、AND、OR、XOR、SLL、SRL、SRA、SLT、SLTU等
output reg [2:0]  BranchType,   // 分支类型：NONE、BEQ、BNE、BLT、BGE、BLTU、BGEU
output reg [1:0]  JumpType,     // 跳转类型：NONE、JAL、JALR
// MEM阶段控制信号 
output reg        MemRead,       // 数据存储器读使能：1=读取Data Memory，0=不读取
output reg        MemWrite,      // 数据存储器写使能：1=写入Data Memory，0=不写入
output reg [2:0]  LoadType,      // Load数据类型：LB、LH、LW、LBU、LHU
output reg [1:0]  StoreType,     // Store数据类型：SB、SH、SW
//WB阶段控制信号
output reg        RegWrite,      // 寄存器堆写使能：1=向rd写回数据，0=不写寄存器
output reg [1:0]  ResultSrc      // 写回数据来源：ALU结果、Memory读取数据、PC+4
 );
 
 wire [6:0]funct7=instruction[31:25];
 assign rs2   =instruction[24:20];
 assign rs1   =instruction[19:15];
 wire [2:0]funct3=instruction[14:12];
 assign rd    =instruction[11:7];
 wire [6:0]opcode=instruction[6:0];
 
imm_gen imm_gen_inst_0(
.opcode(opcode),
.instruction(instruction),
.imm(imm)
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
 // Load数据类型：LB、LH、LW、LBU、LHU 从内存中读
 localparam    [2:0]   load_none  =  3'b000;
 localparam    [2:0]   load_lb    =  3'b001;//取一个有符号字节
 localparam    [2:0]   load_lh    =  3'b010;//取两个有符号字节
 localparam    [2:0]   load_lw    =  3'b011;//取四个字节
 localparam    [2:0]   load_lbu   =  3'b100;//取一个无符号字节
 localparam    [2:0]   load_lhu   =  3'b101;//取两个无符号字节
 // Store数据类型：SB、SH、SW 往内存写
 localparam    [1:0]   store_none =  2'b00;
 localparam    [1:0]   store_sb   =  2'b01;
 localparam    [1:0]   store_sh   =  2'b10;
 localparam    [1:0]   store_sw   =  2'b11;
 // 写回数据来源：ALU结果、Memory读取数据、PC+4
 localparam    [1:0]   wb_alu     =  2'b00;
 localparam    [1:0]   wb_mem     =  2'b01;
 localparam    [1:0]   wb_pc4     =  2'b10;
 
 always @(*) 
 begin
ALUSrcA=1'b0;
ALUSrcB=1'b0;
ALUControl=alu_add;
BranchType=br_none;
JumpType=jump_none;

MemRead=1'b0;
MemWrite=1'b0;
LoadType=load_none;
StoreType=store_none;

RegWrite=1'b0;
ResultSrc=wb_alu;

case(opcode)

//R type
7'b0110011:

begin
    ALUSrcA=1'b0;
    ALUSrcB=1'b0;

    RegWrite=1'b1;
    ResultSrc=wb_alu;

    if (funct7 == 7'b0000001)
    begin
        case (funct3)
            3'b000: ALUControl = alu_mul;
            3'b001: ALUControl = alu_mulh;
            3'b010: ALUControl = alu_mulhsu;
            3'b011: ALUControl = alu_mulhu;
            default: ALUControl = alu_add;
        endcase
    end
    else
    begin
        case ({funct7[5],funct3})
            4'b0_000:ALUControl=alu_add;
            4'b1_000:ALUControl=alu_sub;
            4'b0_001:ALUControl=alu_sll;
            4'b0_010:ALUControl=alu_slt;
            4'b0_011:ALUControl=alu_sltu;
            4'b0_100:ALUControl=alu_xor;
            4'b0_101:ALUControl=alu_srl;
            4'b1_101:ALUControl=alu_sra;
            4'b0_110:ALUControl=alu_or;
            4'b0_111:ALUControl=alu_and;
            default: ALUControl=alu_add;
        endcase
    end
end

//I type imm
7'b0010011:

begin
  ALUSrcA=1'b0;
  ALUSrcB=1'b1;
  RegWrite=1'b1;
  ResultSrc=wb_alu;
  case (funct3)
    3'b000:ALUControl=alu_add;
    3'b001:ALUControl=alu_sll;
    3'b010:ALUControl=alu_slt;
    3'b011:ALUControl=alu_sltu;
    3'b100:ALUControl=alu_xor;
    3'b101:
    begin
     if(funct7[5]==1'b0)
    ALUControl=alu_srl;
     else
    ALUControl=alu_sra;
    end
    3'b110:ALUControl=alu_or;
    3'b111:ALUControl=alu_and;
    default: ALUControl=alu_add;
  endcase
end

//load
7'b0000011:

begin
  ALUSrcA=1'b0;
  ALUSrcB=1'b1;
  ALUControl=alu_add;

  MemRead=1'b1;
  RegWrite=1'b1;
  ResultSrc=wb_mem;

  case (funct3)
    3'b000:LoadType=load_lb;
    3'b001:LoadType=load_lh;
    3'b010:LoadType=load_lw;
    3'b100:LoadType=load_lbu;
    3'b101:LoadType=load_lhu;
    default:LoadType = load_none; 
  endcase  
end

//store
7'b0100011: 

begin
  ALUSrcA=1'b0;
  ALUSrcB=1'b1;
  ALUControl=alu_add;
  MemWrite=1'b1;
  case (funct3)
    3'b000:StoreType=store_sb;
    3'b001:StoreType=store_sh;
    3'b010:StoreType=store_sw;
    default: StoreType=store_none;
  endcase
end

//branch
7'b1100011:

begin
  ALUSrcA=1'b0;
  ALUSrcB=1'b0;
  ALUControl=alu_sub;
  case (funct3)
    3'b000:BranchType=br_beq;
    3'b001:BranchType=br_bne;
    3'b100:BranchType=br_blt;
    3'b101:BranchType=br_bge;
    3'b110:BranchType=br_bltu;
    3'b111:BranchType=br_bgeu;
    default:BranchType=br_none;
  endcase    
end

//jal
7'b1101111:

begin
  JumpType=jump_jal;
  RegWrite=1'b1;
  ResultSrc=wb_pc4;  
end

//jalr
7'b1100111:

begin
  ALUSrcA    = 1'b0;      // A = rs1
  ALUSrcB    = 1'b1;      // B = imm
  ALUControl = alu_add;

  JumpType = jump_jalr;

  RegWrite  = 1'b1;
  ResultSrc = wb_pc4;

end

//lui
7'b0110111:

begin
  ALUSrcB=1'b1;
  ALUControl=alu_pass;
  RegWrite=1'b1;
  ResultSrc=wb_alu;
end

//auipc
7'b0010111:

begin
  // ALU A = PC
  // ALU B = imm
  ALUSrcA    = 1'b1;
  ALUSrcB    = 1'b1;
  ALUControl = alu_add;

  RegWrite  = 1'b1;
  ResultSrc = wb_alu;
end

default:
begin
    
end

endcase

 end
 
endmodule

