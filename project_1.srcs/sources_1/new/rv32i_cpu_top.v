module rv32i_cpu_top
(
 input   clk,
 input   rst_n,
 input   [31:0] mmio_timer,
 input          irq_software,
 input          irq_timer,
 input          irq_external,
 output  [7:0]  mmio_char,
 output         mmio_char_valid,
 output         mmio_exit_valid
 );

//pc_mux
reg [31:0] pc_next;
reg [31:0] pc_if_id;
reg [31:0] pc_id_ex;
wire[31:0] pc_current;
wire [1:0]  pc_sel;
wire[31:0] pc_branch_jal_target;
wire[31:0] pc_jalr_target;
wire [31:0] pc_plus4;
wire predict_taken;
wire [31:0] predict_target;
reg  predict_taken_if_id, predict_taken_id_ex;
reg [31:0] predict_target_if_id, predict_target_id_ex;
reg [31:0] pc_plus4_id_ex;
wire [31:0] instruction;
wire trap_redirect, mret_ex, prediction_wrong, actual_taken;
wire [31:0] trap_vector, mepc_value, actual_target;

// Separate two-way instruction and data caches (16-byte lines).
wire i_cache_req_valid, i_cache_req_ready;
wire [31:0] i_cache_req_addr;
wire i_cache_rsp_valid;
wire [31:0] i_cache_rsp_rdata;
wire i_line_req_valid, i_line_req_ready, i_line_req_write;
wire [31:0] i_line_req_addr;
wire [127:0] i_line_req_wline, i_line_rsp_rline;
wire i_line_rsp_valid;

wire d_cache_req_valid, d_cache_req_ready, d_cache_req_write;
wire [31:0] d_cache_req_addr, d_cache_req_wdata;
wire [3:0] d_cache_req_wstrb;
wire d_cache_rsp_valid;
wire [31:0] d_cache_rsp_rdata;
wire d_line_req_valid, d_line_req_ready, d_line_req_write;
wire [31:0] d_line_req_addr;
wire [127:0] d_line_req_wline, d_line_rsp_rline;
wire d_line_rsp_valid;
wire d_cache_stall;
wire i_cache_stall = !i_cache_rsp_valid;
wire pipeline_cache_stall = i_cache_stall | d_cache_stall;

always@(*) begin
    if (trap_redirect && !pipeline_cache_stall)
        pc_next = trap_vector;
    else if (mret_ex && !pipeline_cache_stall)
        pc_next = mepc_value;
    else if (prediction_wrong && !pipeline_cache_stall)
        pc_next = actual_taken ? actual_target : pc_plus4_id_ex;
    else
        pc_next = predict_taken ? predict_target : pc_plus4;
end

wire flush = (prediction_wrong | trap_redirect | mret_ex) &&
             !pipeline_cache_stall;
reg fetch_response_valid;

//Load-Use 冲突检测
wire load_use_stall;
wire [6:0] id_opcode = instruction[6:0];
wire id_uses_rs1 = (id_opcode==7'b0110011) || (id_opcode==7'b0010011) ||
                   (id_opcode==7'b0000011) || (id_opcode==7'b0100011) ||
                   (id_opcode==7'b1100011) || (id_opcode==7'b1100111) ||
                   (id_opcode==7'b1110011);
wire id_uses_rs2 = (id_opcode==7'b0110011) || (id_opcode==7'b0100011) ||
                   (id_opcode==7'b1100011);


// Cache instances and line-memory adapters. These adapters are simulation/
// local-memory backends and can later be replaced by AXI burst masters.
cache_0 #(.SETS(32), .INDEX_W(5), .LINE_WORDS(4), .OFFSET_W(2))
icache_inst_0 (
    .clk(clk), .rst_n(rst_n),
    .req_valid(i_cache_req_valid), .req_ready(i_cache_req_ready),
    .req_write(1'b0), .req_addr(i_cache_req_addr),
    .req_wdata(32'b0), .req_wstrb(4'b0),
    .rsp_valid(i_cache_rsp_valid), .rsp_rdata(i_cache_rsp_rdata),
    .mem_req_valid(i_line_req_valid), .mem_req_ready(i_line_req_ready),
    .mem_req_write(i_line_req_write), .mem_req_addr(i_line_req_addr),
    .mem_req_wline(i_line_req_wline), .mem_rsp_valid(i_line_rsp_valid),
    .mem_rsp_rline(i_line_rsp_rline)
);

cache_mem_adapter #(.LINE_WORDS(4), .OFFSET_W(2),
                    .MEM_WORDS(16384), .ADDR_W(14),
                    .INIT_FILE("imem.hex"))
icache_mem_inst_0 (
    .clk(clk), .rst_n(rst_n), .req_valid(i_line_req_valid),
    .req_ready(i_line_req_ready), .req_write(i_line_req_write),
    .req_addr(i_line_req_addr), .req_wline(i_line_req_wline),
    .rsp_valid(i_line_rsp_valid), .rsp_rline(i_line_rsp_rline)
);

cache_0 #(.SETS(16), .INDEX_W(4), .LINE_WORDS(4), .OFFSET_W(2))
dcache_inst_0 (
    .clk(clk), .rst_n(rst_n),
    .req_valid(d_cache_req_valid), .req_ready(d_cache_req_ready),
    .req_write(d_cache_req_write), .req_addr(d_cache_req_addr),
    .req_wdata(d_cache_req_wdata), .req_wstrb(d_cache_req_wstrb),
    .rsp_valid(d_cache_rsp_valid), .rsp_rdata(d_cache_rsp_rdata),
    .mem_req_valid(d_line_req_valid), .mem_req_ready(d_line_req_ready),
    .mem_req_write(d_line_req_write), .mem_req_addr(d_line_req_addr),
    .mem_req_wline(d_line_req_wline), .mem_rsp_valid(d_line_rsp_valid),
    .mem_rsp_rline(d_line_rsp_rline)
);

cache_mem_adapter #(.LINE_WORDS(4), .OFFSET_W(2),
                    .MEM_WORDS(16384), .ADDR_W(14),
                    .INIT_FILE("dmem.hex"))
dcache_mem_inst_0 (
    .clk(clk), .rst_n(rst_n), .req_valid(d_line_req_valid),
    .req_ready(d_line_req_ready), .req_write(d_line_req_write),
    .req_addr(d_line_req_addr), .req_wline(d_line_req_wline),
    .rsp_valid(d_line_rsp_valid), .rsp_rline(d_line_rsp_rline)
);

//if阶段


if_stage if_stage_inst_0
(
    .clk        (clk),
    .rst_n      (rst_n),
    .stall      (load_use_stall | pipeline_cache_stall),
    .flush      ({1'b0,flush}),
    .pc_next    (pc_next),       // ★ PC下一值
    .cache_rsp_valid(i_cache_rsp_valid),
    .cache_rsp_data(i_cache_rsp_rdata),
    .cache_req_valid(i_cache_req_valid),
    .cache_req_addr(i_cache_req_addr),
    .pc         (pc_current),    // ★ 当前PC
    .instruction(instruction),
    .pc_plus4   (pc_plus4)
);

 reg [31:0] pc_plus4_if_id;
 reg [31:0] pc_plus4_ex_mem;
 reg [31:0] pc_plus4_mem_wb;
 reg [31:0] instruction_id_ex;

//if_id寄存器
always @(posedge clk or negedge rst_n)
begin
    if(!rst_n)
    begin
        pc_if_id       <=32'b0;
        pc_plus4_if_id <=32'b0;
        predict_taken_if_id <= 1'b0;
        predict_target_if_id <= 32'b0;
    end
    else if(flush)
    begin
        pc_if_id       <=32'b0;
        pc_plus4_if_id <=32'b0;
        predict_taken_if_id <= 1'b0;
        predict_target_if_id <= 32'b0;
    end
    else if(load_use_stall || pipeline_cache_stall)
    begin
        // 暂停：保持 IF/ID 寄存器不变
    end
    else
    begin
        pc_if_id       <=pc_current;
        pc_plus4_if_id <=pc_plus4;
        predict_taken_if_id <= predict_taken;
        predict_target_if_id <= predict_target;
    end
end

 //id阶段
wire [4:0]  rs1;
reg  [4:0]  rs1_id_ex;
wire [4:0]  rs2;
reg  [4:0]  rs2_id_ex;
wire [4:0]  rd;
reg  [4:0]  rd_id_ex;
reg  [4:0]  rd_ex_mem;
reg  [4:0]  rd_mem_wb;
wire [31:0] imm;
reg  [31:0] imm_id_ex;

// EX阶段控制信号
wire        ALUSrcA;       // ALU第一个操作数选择：0=rs1_data，1=PC
reg         ALUSrcA_id_ex;
wire        ALUSrcB;       // ALU第二个操作数选择：0=rs2_data，1=立即数
reg         ALUSrcB_id_ex;
wire [3:0]  ALUControl;    // ALU运算控制：ADD、SUB、AND、OR、XOR、SLL、SRL、SRA、SLT、SLTU等
reg  [3:0]  ALUControl_id_ex;
wire [2:0]  BranchType;    // 分支类型：NONE、BEQ、BNE、BLT、BGE、BLTU、BGEU
reg  [2:0]  BranchType_id_ex;
wire [1:0]  JumpType;      // 跳转类型：NONE、JAL、JALR
reg  [1:0]  JumpType_id_ex;
// MEM阶段控制信号
wire        MemRead;       // 数据存储器读使能：1=读取Data Memory，0=不读取
reg         MemRead_id_ex;
// Load-Use conflict (declared here: references signals declared above)
assign load_use_stall = MemRead_id_ex && (rd_id_ex != 5'd0) &&
                        ((id_uses_rs1 && rd_id_ex == rs1) ||
                         (id_uses_rs2 && rd_id_ex == rs2));
reg         MemRead_ex_mem;
wire        MemWrite;      // 数据存储器写使能：1=写入Data Memory，0=不写入
reg         MemWrite_id_ex;
reg         MemWrite_ex_mem;
wire [2:0]  LoadType;      // Load数据类型：LB、LH、LW、LBU、LHU
reg  [2:0]  LoadType_id_ex;
reg  [2:0]  LoadType_ex_mem;
wire [1:0]  StoreType;     // Store数据类型：SB、SH、SW
reg  [1:0]  StoreType_id_ex;
reg  [1:0]  StoreType_ex_mem;

// WB阶段控制信号
wire        RegWrite;      // 寄存器堆写使能：1=向rd写回数据，0=不写寄存器
reg         RegWrite_id_ex;
reg         RegWrite_ex_mem;
reg         RegWrite_mem_wb;
wire [1:0]  ResultSrc;     // 写回数据来源：ALU结果、Memory读取数据、PC+4
reg  [1:0]  ResultSrc_id_ex;
reg  [1:0]  ResultSrc_ex_mem;
reg  [1:0]  ResultSrc_mem_wb;
reg  [31:0] csr_data_ex_mem, csr_data_mem_wb;
reg valid_id_ex, valid_ex_mem, valid_mem_wb;
wire [31:0] alu_rs1_data;
wire [31:0] alu_result;

function automatic instruction_legal;
 input [31:0] insn;
 reg [6:0] op; reg [2:0] f3; reg [6:0] f7;
 begin
  op=insn[6:0]; f3=insn[14:12]; f7=insn[31:25]; instruction_legal=1'b0;
  case(op)
   7'b0110111,7'b0010111,7'b1101111: instruction_legal=1'b1;
   7'b1100111: instruction_legal=(f3==3'b000);
   7'b1100011: instruction_legal=(f3==3'b000)||(f3==3'b001)||(f3>=3'b100);
   7'b0000011: instruction_legal=(f3==3'b000)||(f3==3'b001)||(f3==3'b010)||(f3==3'b100)||(f3==3'b101);
   7'b0100011: instruction_legal=(f3<=3'b010);
   7'b0010011: begin
     instruction_legal=1'b1;
     if(f3==3'b001) instruction_legal=(f7==7'b0000000);
     if(f3==3'b101) instruction_legal=(f7==7'b0000000)||(f7==7'b0100000);
   end
   7'b0110011: instruction_legal=(f7==7'b0000000)||
     (f7==7'b0100000 && ((f3==3'b000)||(f3==3'b101)))||
     (f7==7'b0000001 && f3<=3'b011);
   7'b0001111: instruction_legal=(f3==3'b000)||(f3==3'b001);
   7'b1110011: instruction_legal=(f3!=3'b000)||(insn==32'h00000073)||
     (insn==32'h00100073)||(insn==32'h30200073);
   default: instruction_legal=1'b0;
  endcase
 end
endfunction

wire id_system = (instruction[6:0] == 7'b1110011);
wire id_csr = id_system && (instruction[14:12] != 3'b000);
wire decoded_regwrite = RegWrite | id_csr;
wire [1:0] decoded_resultsrc = id_csr ? 2'b11 : ResultSrc;

wire ex_system = (instruction_id_ex[6:0] == 7'b1110011);
wire ex_ecall  = ex_system && (instruction_id_ex[14:12] == 3'b000) && (instruction_id_ex[31:20] == 12'h000);
wire ex_ebreak = ex_system && (instruction_id_ex[14:12] == 3'b000) && (instruction_id_ex[31:20] == 12'h001);
assign mret_ex = ex_system && (instruction_id_ex == 32'h30200073);
wire ex_csr    = ex_system && (instruction_id_ex[14:12] != 3'b000);
wire control_id_ex = (BranchType_id_ex != 3'b000) || (JumpType_id_ex != 2'b00);
assign actual_taken = (pc_sel != 2'b00);
assign actual_target = (pc_sel == 2'b10) ? pc_jalr_target : pc_branch_jal_target;
assign prediction_wrong = control_id_ex &&
                          ((predict_taken_id_ex != actual_taken) ||
                           (actual_taken && (predict_target_id_ex != actual_target)));
wire ex_illegal = valid_id_ex && !instruction_legal(instruction_id_ex);
wire ex_instr_misaligned = control_id_ex && actual_taken && (actual_target[1:0] != 2'b00);
wire ex_load_misaligned = MemRead_id_ex &&
  (((LoadType_id_ex==3'b010)||(LoadType_id_ex==3'b101)) ? alu_result[0] :
   ((LoadType_id_ex==3'b011) ? (|alu_result[1:0]) : 1'b0));
wire ex_store_misaligned = MemWrite_id_ex &&
  ((StoreType_id_ex==2'b10) ? alu_result[0] :
   ((StoreType_id_ex==2'b11) ? (|alu_result[1:0]) : 1'b0));
wire exception_ex = ex_ecall | ex_ebreak | ex_illegal | ex_instr_misaligned |
                    ex_load_misaligned | ex_store_misaligned;
wire interrupt_pending;
wire [4:0] interrupt_code;
wire take_interrupt = interrupt_pending && !exception_ex;
assign trap_redirect = exception_ex | take_interrupt;
wire [4:0] sync_cause = ex_instr_misaligned ? 5'd0 : ex_illegal ? 5'd2 :
                         ex_ebreak ? 5'd3 : ex_load_misaligned ? 5'd4 :
                         ex_store_misaligned ? 5'd6 : 5'd11;
wire [4:0] selected_cause = take_interrupt ? interrupt_code : sync_cause;
wire [31:0] trap_value = ex_instr_misaligned ? actual_target : ex_illegal ?
                         instruction_id_ex : (ex_load_misaligned||ex_store_misaligned) ?
                         alu_result : 32'b0;
wire [31:0] csr_read_data;

csr_file_0 csr_file_inst_0(
 .clk(clk), .rst_n(rst_n), .retire(valid_mem_wb && !pipeline_cache_stall),
 .event_branch(control_id_ex && valid_id_ex && !pipeline_cache_stall),
 .event_mispredict(prediction_wrong && !pipeline_cache_stall),
 .event_load_stall(load_use_stall && !pipeline_cache_stall),
 .csr_valid(ex_csr && !trap_redirect && !pipeline_cache_stall), .csr_funct3(instruction_id_ex[14:12]),
 .csr_addr(instruction_id_ex[31:20]), .csr_rs1_value(alu_rs1_data),
 .csr_zimm(instruction_id_ex[19:15]), .csr_rdata(csr_read_data),
 .trap_enter(trap_redirect && !pipeline_cache_stall), .trap_is_interrupt(take_interrupt),
 .trap_code(selected_cause), .trap_pc(pc_id_ex), .trap_value(trap_value), .mret(mret_ex),
 .irq_software(irq_software), .irq_timer(irq_timer), .irq_external(irq_external),
 .interrupt_pending(interrupt_pending), .interrupt_code(interrupt_code),
 .trap_vector(trap_vector), .mepc_out(mepc_value)
);

// instr_mem is a synchronous BRAM.  Its output is not a valid instruction
// during reset or in the cycle immediately following a redirect/flush.
// Without this bit, the reset value 0x00000000 is decoded as an illegal
// instruction and the core traps to mtvec before executing address zero.
always @(posedge clk or negedge rst_n) begin
    if (!rst_n)
        fetch_response_valid <= 1'b0;
    else if (flush)
        fetch_response_valid <= 1'b0;
    else if (!load_use_stall && !pipeline_cache_stall)
        fetch_response_valid <= i_cache_rsp_valid;
end

branch_0 #(.ENTRIES(128), .INDEX_W(7)) branch_predictor_inst_0(
 .clk(clk), .rst_n(rst_n), .fetch_pc(pc_current),
 .predict_taken(predict_taken), .predict_target(predict_target),
 .update_valid(control_id_ex && !pipeline_cache_stall), .update_pc(pc_id_ex),
 .update_taken(actual_taken), .update_target(actual_target),
 .update_unconditional(JumpType_id_ex != 2'b00)
);

id_stage id_stage_inst_0
(
    .instruction (instruction),
    .rs1         (rs1),
    .rs2         (rs2),
    .rd          (rd),
    .imm         (imm),
    // EX阶段
    .ALUSrcA     (ALUSrcA),
    .ALUSrcB     (ALUSrcB),
    .ALUControl  (ALUControl),
    .BranchType  (BranchType),
    .JumpType    (JumpType),
    // MEM阶段
    .MemRead     (MemRead),
    .MemWrite    (MemWrite),
    .LoadType    (LoadType),
    .StoreType   (StoreType),
    // WB阶段
    .RegWrite    (RegWrite),
    .ResultSrc   (ResultSrc)
);

wire [31:0]  rd1_data;
reg  [31:0]  rd1_data_id_ex;
wire [31:0]  rd2_data;
reg  [31:0]  rd2_data_id_ex;
wire [31:0]  wb_data;

// 寄存器堆读旁路（WB -> ID）：等价于“先写后读”寄存器堆，修复距离3的依赖
wire [31:0] id_rd1 = (RegWrite_mem_wb && rd_mem_wb != 5'd0 && rd_mem_wb == rs1) ? wb_data : rd1_data;
wire [31:0] id_rd2 = (RegWrite_mem_wb && rd_mem_wb != 5'd0 && rd_mem_wb == rs2) ? wb_data : rd2_data;


reg_file reg_file_inst_0(
.clk(clk),
.rst_n(rst_n),
.rs1(rs1),
.rs2(rs2),
.rd(rd_mem_wb),
.wd(wb_data),
.we(RegWrite_mem_wb),
.rd1_data(rd1_data),
.rd2_data(rd2_data)
);

//id_ex寄存器
always @(posedge clk or negedge rst_n)
begin
    if(!rst_n)
    begin
        pc_id_ex      <=32'b0;
        pc_plus4_id_ex<=32'b0;

        rs1_id_ex     <=5'b0;
        rs2_id_ex     <=5'b0;
        rd_id_ex      <=5'b0;
        rd1_data_id_ex<=32'b0;
        rd2_data_id_ex<=32'b0;
        imm_id_ex     <=32'b0;

        ALUSrcA_id_ex <=0;
        ALUSrcB_id_ex <=0;
        ALUControl_id_ex<=4'b0;
        BranchType_id_ex<=3'b0;
        JumpType_id_ex<=2'b0;

        MemRead_id_ex<=0;
        MemWrite_id_ex<=0;
        LoadType_id_ex<=3'b0;
        StoreType_id_ex<=2'b0;

        RegWrite_id_ex<=0;
        ResultSrc_id_ex<=2'b0;
        instruction_id_ex<=32'h00000013;
        valid_id_ex<=1'b0;
        predict_taken_id_ex<=1'b0;
        predict_target_id_ex<=32'b0;
    end
    else if(flush)
    begin
               pc_id_ex      <=32'b0;
        pc_plus4_id_ex<=32'b0;

        rs1_id_ex     <=5'b0;
        rs2_id_ex     <=5'b0;
        rd_id_ex      <=5'b0;
        rd1_data_id_ex<=32'b0;
        rd2_data_id_ex<=32'b0;
        imm_id_ex     <=32'b0;

        ALUSrcA_id_ex <=0;
        ALUSrcB_id_ex <=0;
        ALUControl_id_ex<=4'b0;
        BranchType_id_ex<=3'b0;
        JumpType_id_ex<=2'b0;

        MemRead_id_ex<=0;
        MemWrite_id_ex<=0;
        LoadType_id_ex<=3'b0;
        StoreType_id_ex<=2'b0;

        RegWrite_id_ex<=0;
        ResultSrc_id_ex<=2'b0;
        instruction_id_ex<=32'h00000013;
        valid_id_ex<=1'b0;
        predict_taken_id_ex<=1'b0;
        predict_target_id_ex<=32'b0;
    end
    else if(pipeline_cache_stall)
    begin
        // Cache miss: freeze the complete pipeline until refill/writeback ends.
    end
    else if(load_use_stall)
    begin
        // 插入气泡：把当前指令变成 NOP，防止误前递
        pc_id_ex      <=32'b0;
        pc_plus4_id_ex<=32'b0;

        rs1_id_ex     <=5'b0;
        rs2_id_ex     <=5'b0;
        rd_id_ex      <=5'b0;
        rd1_data_id_ex<=32'b0;
        rd2_data_id_ex<=32'b0;
        imm_id_ex     <=32'b0;

        ALUSrcA_id_ex <=0;
        ALUSrcB_id_ex <=0;
        ALUControl_id_ex<=4'b0;
        BranchType_id_ex<=3'b0;
        JumpType_id_ex<=2'b0;

        MemRead_id_ex<=0;
        MemWrite_id_ex<=0;
        LoadType_id_ex<=3'b0;
        StoreType_id_ex<=2'b0;

        RegWrite_id_ex<=0;
        ResultSrc_id_ex<=2'b0;
        instruction_id_ex<=32'h00000013;
        valid_id_ex<=1'b0;
        predict_taken_id_ex<=1'b0;
        predict_target_id_ex<=32'b0;
    end
    else if(!pipeline_cache_stall)
    begin
        pc_id_ex      <=pc_if_id;
        pc_plus4_id_ex<=pc_plus4_if_id;

        rs1_id_ex     <=rs1;
        rs2_id_ex     <=rs2;
        rd_id_ex      <=rd;
        rd1_data_id_ex<=id_rd1;
        rd2_data_id_ex<=id_rd2;
        imm_id_ex     <=imm;

        ALUSrcA_id_ex <=ALUSrcA;
        ALUSrcB_id_ex <=ALUSrcB;
        ALUControl_id_ex<=ALUControl;
        BranchType_id_ex<=BranchType;
        JumpType_id_ex<=JumpType;

        MemRead_id_ex<=MemRead;
        MemWrite_id_ex<=MemWrite;
        LoadType_id_ex<=LoadType;
        StoreType_id_ex<=StoreType;

        RegWrite_id_ex<=decoded_regwrite;
        ResultSrc_id_ex<=decoded_resultsrc;
        instruction_id_ex<=instruction;
        valid_id_ex<=fetch_response_valid;
        predict_taken_id_ex<=predict_taken_if_id;
        predict_target_id_ex<=predict_target_if_id;
    end
end

reg [31:0] alu_result_ex_mem;
reg [31:0] alu_result_mem_wb;
wire[31:0] store_data;//要写入内存的数据
reg [31:0] StoreData_ex_mem;

//前推单元
wire fwd_a_ex;
wire fwd_b_ex;
wire fwd_a_wb;
wire fwd_b_wb;

wire [31:0] alu_rs2_data;

assign fwd_a_ex =RegWrite_ex_mem &&!MemRead_ex_mem &&(rd_ex_mem != 5'd0) &&(rd_ex_mem == rs1_id_ex);

assign fwd_b_ex =RegWrite_ex_mem &&!MemRead_ex_mem &&(rd_ex_mem != 5'd0) &&(rd_ex_mem == rs2_id_ex);

assign fwd_a_wb =RegWrite_mem_wb &&(rd_mem_wb != 5'd0) &&(rd_mem_wb == rs1_id_ex) &&!fwd_a_ex;

assign fwd_b_wb =RegWrite_mem_wb &&(rd_mem_wb != 5'd0) &&(rd_mem_wb == rs2_id_ex) &&!fwd_b_ex;

wire [31:0] ex_mem_wb_value;

assign ex_mem_wb_value =
    (ResultSrc_ex_mem == 2'b10) ?
        pc_plus4_ex_mem :
    (ResultSrc_ex_mem == 2'b11) ?
        csr_data_ex_mem :
        alu_result_ex_mem;

assign alu_rs1_data =
    fwd_a_ex ? ex_mem_wb_value :
    fwd_a_wb ? wb_data :
               rd1_data_id_ex;

assign alu_rs2_data =
    fwd_b_ex ? ex_mem_wb_value :
    fwd_b_wb ? wb_data :
               rd2_data_id_ex;

ex_stage ex_stage_inst_0 (
    .pc(pc_id_ex),
    .ALUSrcA(ALUSrcA_id_ex),
    .ALUSrcB(ALUSrcB_id_ex),
    .ALUControl(ALUControl_id_ex),
    .BranchType(BranchType_id_ex),
    .JumpType(JumpType_id_ex),
    .imm(imm_id_ex),
    .rs1(rs1_id_ex),
    .rs2(rs2_id_ex),
    .rd1_data(alu_rs1_data),
    .rd2_data(alu_rs2_data),
    .alu_result(alu_result),
    .pc_sel(pc_sel),
    .pc_branch_jal_target(pc_branch_jal_target),
    .pc_jalr_target(pc_jalr_target),
    .StoreData(store_data)
);

//ex_mem寄存器
always @(posedge clk or negedge rst_n)
begin
    if(!rst_n)
    begin
        pc_plus4_ex_mem<=32'b0;
        alu_result_ex_mem<=32'b0;
        StoreData_ex_mem<=32'b0;
        rd_ex_mem<=5'b0;

        MemRead_ex_mem<=0;
        MemWrite_ex_mem<=0;
        LoadType_ex_mem<=3'b0;
        StoreType_ex_mem<=2'b0;

        RegWrite_ex_mem<=0;
        ResultSrc_ex_mem<=2'b0;
        csr_data_ex_mem<=32'b0;
        valid_ex_mem<=1'b0;
    end
    else if(!pipeline_cache_stall)
    begin
        pc_plus4_ex_mem<=pc_plus4_id_ex;
        alu_result_ex_mem<=alu_result;
        StoreData_ex_mem<=store_data;
        rd_ex_mem<=rd_id_ex;

        MemRead_ex_mem<=MemRead_id_ex && !trap_redirect;
        MemWrite_ex_mem<=MemWrite_id_ex && !trap_redirect;
        LoadType_ex_mem<=LoadType_id_ex;
        StoreType_ex_mem<=StoreType_id_ex;

        RegWrite_ex_mem<=RegWrite_id_ex && !trap_redirect;
        ResultSrc_ex_mem<=ResultSrc_id_ex;
        csr_data_ex_mem<=csr_read_data;
        valid_ex_mem<=valid_id_ex && !trap_redirect;
    end
end

wire [31:0] mem_data;
reg  [31:0] mem_data_mem_wb;

mem_stage mem_stage_inst_0 (
    .clk(clk),
    .rst_n(rst_n),
    .pipeline_advance(!pipeline_cache_stall),
    .memread(MemRead_ex_mem),
    .memwrite(MemWrite_ex_mem),
    .loadtype(LoadType_ex_mem),
    .storetype(StoreType_ex_mem),
    .alu_result(alu_result_ex_mem),
    .store_data(StoreData_ex_mem),
    .mmio_timer(mmio_timer),

    .cache_req_valid(d_cache_req_valid),
    .cache_req_write(d_cache_req_write),
    .cache_req_addr(d_cache_req_addr),
    .cache_req_wdata(d_cache_req_wdata),
    .cache_req_wstrb(d_cache_req_wstrb),
    .cache_rsp_valid(d_cache_rsp_valid),
    .cache_rsp_rdata(d_cache_rsp_rdata),
    .cache_stall(d_cache_stall),

    .mem_data(mem_data),
    .mmio_char(mmio_char),
    .mmio_char_valid(mmio_char_valid),
    .mmio_exit_valid(mmio_exit_valid)
);

//mem_wb寄存器
always @(posedge clk or negedge rst_n)
begin
    if(!rst_n)
    begin
        pc_plus4_mem_wb<=32'b0;
        alu_result_mem_wb<=32'b0;
        rd_mem_wb<=5'b0;

        RegWrite_mem_wb<=0;
        ResultSrc_mem_wb<=2'b0;
        csr_data_mem_wb<=32'b0;
        mem_data_mem_wb<=32'b0;
        valid_mem_wb<=1'b0;
    end
    else if(!pipeline_cache_stall)
    begin
        pc_plus4_mem_wb<=pc_plus4_ex_mem;
        alu_result_mem_wb<=alu_result_ex_mem;
        rd_mem_wb<=rd_ex_mem;

        RegWrite_mem_wb<=RegWrite_ex_mem;
        ResultSrc_mem_wb<=ResultSrc_ex_mem;
        csr_data_mem_wb<=csr_data_ex_mem;
        mem_data_mem_wb<=mem_data;
        valid_mem_wb<=valid_ex_mem;
    end
end

wb_stage wb_stage_inst_0(
.ResultSrc(ResultSrc_mem_wb),
.pc_plus4(pc_plus4_mem_wb),
.alu_result(alu_result_mem_wb),
.mem_data(mem_data_mem_wb),
.csr_data(csr_data_mem_wb),

.wb_data(wb_data)
);

endmodule
