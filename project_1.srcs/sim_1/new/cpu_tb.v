`timescale 1ns / 1ps

// ============================================================================
// RV32I 五级流水线 Stress / Corner Case Testbench
//
// 针对当前 CPU / 当前 BRAM Memory 结构：
//
//   Instruction Memory:
//       reg [31:0] instr_mem [0:32767]
//       32-bit word array
//
//   Data Memory:
//       reg [31:0] mem [0:16383]
//       32-bit word array
//       总容量 = 16384 * 4 = 64KB
//
// 覆盖：
//   101. I-type immediate boundary
//   102. 32-bit wraparound
//   103. signed overflow boundary
//   104. back-to-back RAW
//   105. forwarding priority
//   106. same-register overwrite
//   107. long arithmetic dependency
//   108. shift amount boundary
//   109. SRL/SRA boundary
//   110. signed/unsigned compare
//   111. x0 stress
//   112. store address forwarding
//   113. store address/data dependency
//   114. load followed by multiple uses
//   115. multiple memory locations
//   116. byte/halfword overwrite
//   117. branch target
//   118. branch forwarding
//   119. backward branch loop
//   120. JAL link forwarding
//   121. JALR link forwarding
//   122. AUIPC forwarding
//   123. LUI dependency
//   124. control-flow chain
//   125. CSR read/modify/write and immediate form
//   126. ECALL trap and MRET return
//   127. illegal-instruction trap
//   128. machine timer interrupt
//   129. dynamic branch-predictor counters
//   130. load-use stall counter
//   131. two-way cache miss/hit/writeback
//
// ============================================================================

module cpu_tb #(
    parameter integer COREMARK_ITERATIONS = 10,
    parameter integer COREMARK_MAX_CYCLES = 20000000
) ();

reg clk;
reg rst_n;
reg irq_software;
reg irq_timer;
reg irq_external;
reg [31:0] mmio_timer;

wire [7:0] mmio_char;
wire       mmio_char_valid;
wire       mmio_exit_valid;

reg        coremark_active;
integer    coremark_uart_fd;
integer    coremark_cycles;
integer    coremark_chars;
integer    coremark_timer_reads;
integer    coremark_icache_stall_cycles;
integer    coremark_dcache_stall_cycles;
reg [31:0] coremark_start_tick;
reg [31:0] coremark_stop_tick;
integer    coremark_timed_cycles;
real       coremark_per_mhz;

integer errors = 0;

reg         cache_req_valid;
wire        cache_req_ready;
reg         cache_req_write;
reg  [31:0] cache_req_addr;
reg  [31:0] cache_req_wdata;
reg  [3:0]  cache_req_wstrb;
wire        cache_rsp_valid;
wire [31:0] cache_rsp_rdata;
wire        line_req_valid, line_req_ready, line_req_write;
wire [31:0] line_req_addr;
wire [127:0] line_req_wline, line_rsp_rline;
wire line_rsp_valid;

// ============================================================================
// DUT
// ============================================================================

rv32i_cpu_top dut (
    .clk              (clk),
    .rst_n            (rst_n),
    .mmio_timer       (mmio_timer),
    .irq_software     (irq_software),
    .irq_timer        (irq_timer),
    .irq_external     (irq_external),
    .mmio_char        (mmio_char),
    .mmio_char_valid  (mmio_char_valid),
    .mmio_exit_valid  (mmio_exit_valid)
);

cache_0 #(.SETS(2), .INDEX_W(1), .LINE_WORDS(4), .OFFSET_W(2)) cache_test_dut (
    .clk(clk), .rst_n(rst_n),
    .req_valid(cache_req_valid), .req_ready(cache_req_ready),
    .req_write(cache_req_write), .req_addr(cache_req_addr),
    .req_wdata(cache_req_wdata), .req_wstrb(cache_req_wstrb),
    .rsp_valid(cache_rsp_valid), .rsp_rdata(cache_rsp_rdata),
    .mem_req_valid(line_req_valid), .mem_req_ready(line_req_ready),
    .mem_req_write(line_req_write), .mem_req_addr(line_req_addr),
    .mem_req_wline(line_req_wline), .mem_rsp_valid(line_rsp_valid),
    .mem_rsp_rline(line_rsp_rline)
);

cache_mem_adapter #(.LINE_WORDS(4), .OFFSET_W(2), .MEM_WORDS(256), .ADDR_W(8))
cache_test_backend (
    .clk(clk), .rst_n(rst_n), .req_valid(line_req_valid),
    .req_ready(line_req_ready), .req_write(line_req_write),
    .req_addr(line_req_addr), .req_wline(line_req_wline),
    .rsp_valid(line_rsp_valid), .rsp_rline(line_rsp_rline)
);

// ============================================================================
// Clock
// ============================================================================

initial clk = 1'b0;

always #10 clk = ~clk;

// 50 MHz cycle counter used by the CoreMark port.
always @(posedge clk) begin
    if (!rst_n)
        mmio_timer <= 32'd0;
    else
        mmio_timer <= mmio_timer + 32'd1;
end

// CoreMark UART/exit activity is sampled at the opposite clock edge so that
// the DUT's nonblocking updates have settled.
always @(negedge clk) begin
    if (rst_n && coremark_active) begin
        coremark_cycles = coremark_cycles + 1;
        if (dut.i_cache_stall)
            coremark_icache_stall_cycles = coremark_icache_stall_cycles + 1;
        if (dut.d_cache_stall)
            coremark_dcache_stall_cycles = coremark_dcache_stall_cycles + 1;

        if (mmio_char_valid) begin
            coremark_chars = coremark_chars + 1;
            $write("%c", mmio_char);
            $fwrite(coremark_uart_fd, "%c", mmio_char);
        end
    end
end

// The CoreMark port reads the cycle timer once before and once after the
// measured region. Capture those reads to calculate CoreMark/MHz.
always @(posedge clk) begin
    if (rst_n && coremark_active &&
        dut.mem_stage_inst_0.mmio_timer_r &&
        dut.mem_stage_inst_0.memread) begin
        if (coremark_timer_reads == 0)
            coremark_start_tick = mmio_timer;
        else
            coremark_stop_tick = mmio_timer;

        coremark_timer_reads = coremark_timer_reads + 1;
    end
end

// ============================================================================
// Instruction encoding helpers
// ============================================================================

function [31:0] r_ins;
    input [6:0] f7;
    input [4:0] rs2;
    input [4:0] rs1;
    input [2:0] f3;
    input [4:0] rd;
    input [6:0] op;
    begin
        r_ins = {f7, rs2, rs1, f3, rd, op};
    end
endfunction

function [31:0] i_ins;
    input [11:0] imm;
    input [4:0] rs1;
    input [2:0] f3;
    input [4:0] rd;
    input [6:0] op;
    begin
        i_ins = {imm, rs1, f3, rd, op};
    end
endfunction

function [31:0] s_ins;
    input [11:0] imm;
    input [4:0] rs2;
    input [4:0] rs1;
    input [2:0] f3;
    input [6:0] op;
    begin
        s_ins = {
            imm[11:5],
            rs2,
            rs1,
            f3,
            imm[4:0],
            op
        };
    end
endfunction

function [31:0] b_ins;
    input [12:0] imm;
    input [4:0] rs2;
    input [4:0] rs1;
    input [2:0] f3;
    input [6:0] op;
    begin
        b_ins = {
            imm[12],
            imm[10:5],
            rs2,
            rs1,
            f3,
            imm[4:1],
            imm[11],
            op
        };
    end
endfunction

function [31:0] u_ins;
    input [19:0] imm20;
    input [4:0] rd;
    input [6:0] op;
    begin
        u_ins = {imm20, rd, op};
    end
endfunction

function [31:0] j_ins;
    input [20:0] imm;
    input [4:0] rd;
    input [6:0] op;
    begin
        j_ins = {
            imm[20],
            imm[10:1],
            imm[11],
            imm[19:12],
            rd,
            op
        };
    end
endfunction

// ============================================================================
// Opcodes
// ============================================================================

localparam [6:0] OP_R     = 7'b0110011;
localparam [6:0] OP_I     = 7'b0010011;
localparam [6:0] OP_L     = 7'b0000011;
localparam [6:0] OP_S     = 7'b0100011;
localparam [6:0] OP_B     = 7'b1100011;
localparam [6:0] OP_JAL   = 7'b1101111;
localparam [6:0] OP_JALR  = 7'b1100111;
localparam [6:0] OP_LUI   = 7'b0110111;
localparam [6:0] OP_AUIPC = 7'b0010111;
localparam [6:0] OP_SYSTEM= 7'b1110011;

function [31:0] csr_ins;
    input [11:0] csr;
    input [4:0]  rs1_or_zimm;
    input [2:0]  funct3;
    input [4:0]  rd;
    begin
        csr_ins = {csr, rs1_or_zimm, funct3, rd, OP_SYSTEM};
    end
endfunction

// ============================================================================
// ALU funct3
// ============================================================================

localparam [2:0] F3_ADD  = 3'b000;
localparam [2:0] F3_SLL  = 3'b001;
localparam [2:0] F3_SLT  = 3'b010;
localparam [2:0] F3_SLTU = 3'b011;
localparam [2:0] F3_XOR  = 3'b100;
localparam [2:0] F3_SR   = 3'b101;
localparam [2:0] F3_OR   = 3'b110;
localparam [2:0] F3_AND  = 3'b111;

// ============================================================================
// Branch funct3
// ============================================================================

localparam [2:0] F3_BEQ  = 3'b000;
localparam [2:0] F3_BNE  = 3'b001;
localparam [2:0] F3_BLT  = 3'b100;
localparam [2:0] F3_BGE  = 3'b101;
localparam [2:0] F3_BLTU = 3'b110;
localparam [2:0] F3_BGEU = 3'b111;

// ============================================================================
// Load funct3
// ============================================================================

localparam [2:0] F3_LB  = 3'b000;
localparam [2:0] F3_LH  = 3'b001;
localparam [2:0] F3_LW  = 3'b010;
localparam [2:0] F3_LBU = 3'b100;
localparam [2:0] F3_LHU = 3'b101;

// ============================================================================
// Store funct3
// ============================================================================

localparam [2:0] F3_SB = 3'b000;
localparam [2:0] F3_SH = 3'b001;
localparam [2:0] F3_SW = 3'b010;

// ============================================================================
// funct7
// ============================================================================

localparam [6:0] F7_ZERO    = 7'b0000000;
localparam [6:0] F7_SUB_SRA = 7'b0100000;

// ============================================================================
// NOP
// ============================================================================

localparam [31:0] NOP = 32'h00000013;

// ============================================================================
// Clear memories
//
// 注意：Data RAM 是 [31:0] mem [0:16383]，不是 byte array。
// ============================================================================

task clear_mem;
    integer i;

    begin

        // Instruction memory:
        // 32768 words
        for (i = 0; i < 32768; i = i + 1)
            dut.icache_mem_inst_0.mem[i] = 32'h00000000;

        // Data memory:
        // 16384 words
        for (i = 0; i < 16384; i = i + 1)
            dut.dcache_mem_inst_0.mem[i] = 32'h00000000;

    end
endtask

task cache_read_word;
    input [31:0] addr;
    output [31:0] data;
    integer timeout;
    begin
        @(negedge clk);
        cache_req_addr  = addr;
        cache_req_write = 1'b0;
        cache_req_wdata = 32'b0;
        cache_req_wstrb = 4'b0;
        cache_req_valid = 1'b1;
        while (!cache_req_ready) @(negedge clk);
        #1;
        timeout = 0;
        while (!cache_rsp_valid && timeout < 30) begin
            @(posedge clk); #1;
            timeout = timeout + 1;
        end
        if (!cache_rsp_valid) begin
            $display("  [FAIL] cache read timeout at 0x%08h", addr);
            errors = errors + 1;
            data = 32'hXXXXXXXX;
        end else data = cache_rsp_rdata;
        @(negedge clk);
        cache_req_valid = 1'b0;
    end
endtask

task cache_write_word;
    input [31:0] addr;
    input [31:0] data;
    input [3:0] strb;
    integer timeout;
    begin
        @(negedge clk);
        cache_req_addr  = addr;
        cache_req_write = 1'b1;
        cache_req_wdata = data;
        cache_req_wstrb = strb;
        cache_req_valid = 1'b1;
        while (!cache_req_ready) @(negedge clk);
        #1;
        timeout = 0;
        while (!cache_rsp_valid && timeout < 30) begin
            @(posedge clk); #1;
            timeout = timeout + 1;
        end
        if (!cache_rsp_valid) begin
            $display("  [FAIL] cache write timeout at 0x%08h", addr);
            errors = errors + 1;
        end
        @(negedge clk);
        cache_req_valid = 1'b0;
    end
endtask

// ============================================================================
// Reset CPU
// ============================================================================

task reset_cpu;
    begin

        irq_software = 1'b0;
        irq_timer    = 1'b0;
        irq_external = 1'b0;

        @(negedge clk);

        rst_n = 1'b0;

        repeat (3) @(posedge clk);

        clear_mem();

        @(negedge clk);

        rst_n = 1'b1;

    end
endtask

// ============================================================================
// Load and run the software CoreMark image after the directed regressions.
// The absolute paths make Vivado GUI and command-line simulation behave the
// same regardless of the xsim working directory.
// ============================================================================

task run_coremark;
    integer watchdog_cycles;
    begin
        $display("");
        $display("====================================================");
        $display(" COREMARK RV32I SIMULATION (%0d iterations)",
                 COREMARK_ITERATIONS);
        $display("====================================================");

        coremark_active      = 1'b0;
        coremark_cycles      = 0;
        coremark_chars       = 0;
        coremark_timer_reads = 0;
        coremark_icache_stall_cycles = 0;
        coremark_dcache_stall_cycles = 0;
        coremark_start_tick  = 32'd0;
        coremark_stop_tick   = 32'd0;

        @(negedge clk);
        rst_n = 1'b0;
        repeat (5) @(posedge clk);
        @(negedge clk);

        clear_mem();
        $readmemh(
            "D:/15168/FPGAprogramme/2026fpgainnovation/coremark/build/imem.hex",
            dut.icache_mem_inst_0.mem
        );
        $readmemh(
            "D:/15168/FPGAprogramme/2026fpgainnovation/coremark/build/dmem.hex",
            dut.dcache_mem_inst_0.mem
        );

        coremark_uart_fd = $fopen(
            "D:/15168/FPGAprogramme/2026fpgainnovation/coremark/build/coremark_output.txt",
            "w"
        );
        if (coremark_uart_fd == 0) begin
            $display("[FAIL] cannot open CoreMark output file");
            errors = errors + 1;
            $finish;
        end

        $display(" imem[0..3] = %08x %08x %08x %08x",
                 dut.icache_mem_inst_0.mem[0],
                 dut.icache_mem_inst_0.mem[1],
                 dut.icache_mem_inst_0.mem[2],
                 dut.icache_mem_inst_0.mem[3]);

        rst_n = 1'b1;
        coremark_active = 1'b1;
        watchdog_cycles = 0;

        while (!mmio_exit_valid &&
               watchdog_cycles < COREMARK_MAX_CYCLES) begin
            @(negedge clk);
            watchdog_cycles = watchdog_cycles + 1;
        end

        coremark_active = 1'b0;
        $fclose(coremark_uart_fd);

        $display("");
        $display("====================================================");
        if (mmio_exit_valid) begin
            $display(" COREMARK FINISHED");
            $display("   total cycles : %0d", coremark_cycles);
            $display("   output chars : %0d", coremark_chars);

            if (coremark_timer_reads >= 2) begin
                coremark_timed_cycles = coremark_stop_tick -
                                        coremark_start_tick;
                coremark_per_mhz = (COREMARK_ITERATIONS * 1000000.0) /
                                   coremark_timed_cycles;
                $display("   timed cycles : %0d", coremark_timed_cycles);
                $display("   CoreMark/MHz : %0f", coremark_per_mhz);
            end
            else begin
                $display("[FAIL] expected two timer reads, observed %0d",
                         coremark_timer_reads);
                errors = errors + 1;
            end

            $display("   retired      : %0d",
                     dut.csr_file_inst_0.minstret[31:0]);
            $display("   control flow : %0d",
                     dut.csr_file_inst_0.mhpmcounter3[31:0]);
            $display("   mispredicts  : %0d",
                     dut.csr_file_inst_0.mhpmcounter4[31:0]);
            $display("   load stalls  : %0d",
                     dut.csr_file_inst_0.mhpmcounter5[31:0]);
            $display("   I$ stall cyc : %0d", coremark_icache_stall_cycles);
            $display("   D$ stall cyc : %0d", coremark_dcache_stall_cycles);
        end
        else begin
            $display(" COREMARK TIMEOUT after %0d cycles",
                     COREMARK_MAX_CYCLES);
            errors = errors + 1;
        end
        $display("====================================================");
    end
endtask

task check_value;
    input integer test_id;
    input [255:0] label_text;
    input [31:0] actual;
    input [31:0] expected;
    begin
        if (actual === expected)
            $display("  [PASS] test %0d: %0s = 0x%08h", test_id, label_text, actual);
        else begin
            $display("  [FAIL] test %0d: %0s = 0x%08h, expected 0x%08h",
                     test_id, label_text, actual, expected);
            errors = errors + 1;
        end
    end
endtask

// ============================================================================
// Write instruction
// ============================================================================

task write_instr;
    input integer idx;
    input [31:0] word;

    begin
        dut.icache_mem_inst_0.mem[idx] = word;
    end
endtask

// ============================================================================
// Run cycles
// ============================================================================

task run_cycles;
    input integer n;

    begin
        // Allow for cold I/D-cache line fills in each independently reset test.
        repeat (n + 40) @(posedge clk);
        @(negedge clk);
    end
endtask

// ============================================================================
// Check register
// ============================================================================

task check_reg;
    input integer test_id;
    input [4:0] r;
    input [31:0] expected;

    reg [31:0] actual;

    begin

        actual = dut.reg_file_inst_0.file_reg[r];

        if (actual === expected)
        begin
            $display(
                "  [PASS] test %0d: x%0d = 0x%08h",
                test_id,
                r,
                actual
            );
        end
        else
        begin
            $display(
                "  [FAIL] test %0d: x%0d = 0x%08h, expected 0x%08h",
                test_id,
                r,
                actual,
                expected
            );

            errors = errors + 1;
        end

    end
endtask

// ============================================================================
// Check one byte using BYTE ADDRESS
//
// Data RAM:
//
//   mem[0]  -> byte address 0x000 ~ 0x003
//   mem[1]  -> byte address 0x004 ~ 0x007
//
// 所以不能直接 mem[byte_addr]。
// ============================================================================

task peek_data_word;
    input integer word_index;
    output [31:0] value;
    integer set_index;
    integer word_offset;
    reg [31:0] byte_address;
    reg [21:0] address_tag;
    begin
        byte_address = word_index << 2;
        set_index = byte_address[9:4];
        word_offset = byte_address[3:2];
        address_tag = byte_address[31:10];

        if (dut.dcache_inst_0.valid0[set_index] &&
            dut.dcache_inst_0.tag0[set_index] == address_tag)
            value = dut.dcache_inst_0.data0[set_index]
                    [word_offset*32 +: 32];
        else if (dut.dcache_inst_0.valid1[set_index] &&
                 dut.dcache_inst_0.tag1[set_index] == address_tag)
            value = dut.dcache_inst_0.data1[set_index]
                    [word_offset*32 +: 32];
        else
            value = dut.dcache_mem_inst_0.mem[word_index];
    end
endtask

task check_mem_byte;
    input integer test_id;
    input integer byte_addr;
    input [7:0] expected;

    integer word_index;
    integer lane;

    reg [31:0] word_data;
    reg [7:0] actual;

    begin

        word_index = byte_addr >> 2;
        lane       = byte_addr & 3;

        peek_data_word(word_index, word_data);

        case (lane)

            0: actual = word_data[7:0];
            1: actual = word_data[15:8];
            2: actual = word_data[23:16];
            3: actual = word_data[31:24];

            default:
                actual = 8'hXX;

        endcase

        if (actual === expected)
        begin
            $display(
                "  [PASS] test %0d: mem[0x%03h] = 0x%02h",
                test_id,
                byte_addr,
                actual
            );
        end
        else
        begin
            $display(
                "  [FAIL] test %0d: mem[0x%03h] = 0x%02h, expected 0x%02h",
                test_id,
                byte_addr,
                actual,
                expected
            );

            errors = errors + 1;
        end

    end
endtask

// ============================================================================
// Check entire 32-bit word using BYTE ADDRESS
// ============================================================================

task check_mem_word;
    input integer test_id;
    input integer byte_addr;
    input [31:0] expected;

    integer word_index;
    reg [31:0] actual;

    begin

        word_index = byte_addr >> 2;

        peek_data_word(word_index, actual);

        if (actual === expected)
        begin
            $display(
                "  [PASS] test %0d: mem[0x%03h] word = 0x%08h",
                test_id,
                byte_addr,
                actual
            );
        end
        else
        begin
            $display(
                "  [FAIL] test %0d: mem[0x%03h] word = 0x%08h, expected 0x%08h",
                test_id,
                byte_addr,
                actual,
                expected
            );

            errors = errors + 1;
        end

    end
endtask

// ============================================================================
// Main
// ============================================================================

initial
begin

    rst_n = 1'b0;
    mmio_timer = 32'd0;
    coremark_active = 1'b0;
    coremark_uart_fd = 0;
    coremark_cycles = 0;
    coremark_chars = 0;
    coremark_timer_reads = 0;
    coremark_icache_stall_cycles = 0;
    coremark_dcache_stall_cycles = 0;
    coremark_start_tick = 32'd0;
    coremark_stop_tick = 32'd0;
    cache_req_valid = 1'b0;
    cache_req_write = 1'b0;
    cache_req_addr  = 32'b0;
    cache_req_wdata = 32'b0;
    cache_req_wstrb = 4'b0;

    $display("====================================================");
    $display(" RV32I Stress / Corner Case Test");
    $display("====================================================");


    // ========================================================================
    // TEST 101
    // I-type immediate boundaries
    // ========================================================================

    $display("[101] I-type immediate boundaries");

    reset_cpu();

    write_instr(
        0,
        i_ins(12'h7FF, 5'd0, F3_ADD, 5'd1, OP_I)
    );

    write_instr(
        1,
        i_ins(12'h800, 5'd0, F3_ADD, 5'd2, OP_I)
    );

    write_instr(
        2,
        i_ins(12'hFFF, 5'd0, F3_ADD, 5'd3, OP_I)
    );

    write_instr(
        3,
        i_ins(12'h001, 5'd0, F3_ADD, 5'd4, OP_I)
    );

    run_cycles(15);

    check_reg(101, 5'd1, 32'h000007FF);
    check_reg(101, 5'd2, 32'hFFFFF800);
    check_reg(101, 5'd3, 32'hFFFFFFFF);
    check_reg(101, 5'd4, 32'h00000001);


    // ========================================================================
    // TEST 102
    // 32-bit wraparound:
    //
    //   x1 = -1
    //   x2 = x1 + 1 = 0
    // ========================================================================

    $display("[102] ADD overflow / wraparound");

    reset_cpu();

    write_instr(
        0,
        i_ins(12'hFFF, 5'd0, F3_ADD, 5'd1, OP_I)
    ); // x1 = -1

    write_instr(
        1,
        i_ins(12'd1, 5'd1, F3_ADD, 5'd2, OP_I)
    ); // x2 = 0

    run_cycles(15);

    check_reg(102, 5'd1, 32'hFFFFFFFF);
    check_reg(102, 5'd2, 32'h00000000);


    // ========================================================================
    // TEST 103
    // Signed overflow boundary:
    //
    //   0x80000000
    //   - 1
    //   = 0x7fffffff
    //
    //   +1
    //   = 0x80000000
    // ========================================================================

    $display("[103] Signed overflow wraparound");

    reset_cpu();

    write_instr(
        0,
        u_ins(20'h80000, 5'd1, OP_LUI)
    ); // x1 = 0x80000000

    write_instr(
        1,
        i_ins(12'hFFF, 5'd1, F3_ADD, 5'd1, OP_I)
    ); // x1 = 0x7fffffff

    write_instr(
        2,
        i_ins(12'd1, 5'd1, F3_ADD, 5'd2, OP_I)
    ); // x2 = 0x80000000

    run_cycles(20);

    check_reg(103, 5'd1, 32'h7FFFFFFF);
    check_reg(103, 5'd2, 32'h80000000);


    // ========================================================================
    // TEST 104
    // Back-to-back RAW chain
    // ========================================================================

    $display("[104] Back-to-back RAW chain");

    reset_cpu();

    write_instr(0, i_ins(12'd1, 5'd0, F3_ADD, 5'd1, OP_I));
    write_instr(1, i_ins(12'd2, 5'd1, F3_ADD, 5'd1, OP_I));
    write_instr(2, i_ins(12'd3, 5'd1, F3_ADD, 5'd1, OP_I));
    write_instr(3, i_ins(12'd4, 5'd1, F3_ADD, 5'd1, OP_I));
    write_instr(4, i_ins(12'd5, 5'd1, F3_ADD, 5'd1, OP_I));

    run_cycles(20);

    check_reg(104, 5'd1, 32'd15);


    // ========================================================================
    // TEST 105
    // Forwarding priority
    // ========================================================================

    $display("[105] Forwarding priority");

    reset_cpu();

    write_instr(0, i_ins(12'd1, 5'd0, F3_ADD, 5'd1, OP_I));
    write_instr(1, i_ins(12'd1, 5'd1, F3_ADD, 5'd1, OP_I));
    write_instr(2, i_ins(12'd10, 5'd1, F3_ADD, 5'd2, OP_I));

    run_cycles(15);

    check_reg(105, 5'd1, 32'd2);
    check_reg(105, 5'd2, 32'd12);


    // ========================================================================
    // TEST 106
    // Same register continuously overwritten
    // ========================================================================

    $display("[106] Same-register overwrite stress");

    reset_cpu();

    write_instr(0, i_ins(12'd10, 5'd0, F3_ADD, 5'd5, OP_I));
    write_instr(1, i_ins(12'd20, 5'd5, F3_ADD, 5'd5, OP_I));
    write_instr(2, i_ins(12'd30, 5'd5, F3_ADD, 5'd5, OP_I));
    write_instr(3, i_ins(12'd40, 5'd5, F3_ADD, 5'd5, OP_I));
    write_instr(4, i_ins(12'd50, 5'd5, F3_ADD, 5'd5, OP_I));

    run_cycles(20);

    check_reg(106, 5'd5, 32'd150);


    // ========================================================================
    // TEST 107
    // Long arithmetic dependency chain
    // ========================================================================

    $display("[107] Long arithmetic chain");

    reset_cpu();

    write_instr(0, i_ins(12'd3,  5'd0, F3_ADD, 5'd1, OP_I));
    write_instr(1, i_ins(12'd4,  5'd1, F3_ADD, 5'd2, OP_I));
    write_instr(2, i_ins(12'd5,  5'd2, F3_ADD, 5'd3, OP_I));
    write_instr(3, i_ins(12'd6,  5'd3, F3_ADD, 5'd4, OP_I));
    write_instr(4, i_ins(12'd7,  5'd4, F3_ADD, 5'd5, OP_I));
    write_instr(5, i_ins(12'd8,  5'd5, F3_ADD, 5'd6, OP_I));

    run_cycles(25);

    check_reg(107, 5'd1, 32'd3);
    check_reg(107, 5'd2, 32'd7);
    check_reg(107, 5'd3, 32'd12);
    check_reg(107, 5'd4, 32'd18);
    check_reg(107, 5'd5, 32'd25);
    check_reg(107, 5'd6, 32'd33);


    // ========================================================================
    // TEST 108
    // Shift amount = 0 / 1 / 31
    // ========================================================================

    $display("[108] Shift boundary amounts");

    reset_cpu();

    write_instr(0, i_ins(12'h800, 5'd0, F3_ADD, 5'd1, OP_I));
    write_instr(1, i_ins(12'd0,   5'd0, F3_ADD, 5'd2, OP_I));

    write_instr(
        2,
        r_ins(F7_ZERO, 5'd2, 5'd1, F3_SLL, 5'd3, OP_R)
    );

    write_instr(3, i_ins(12'd1, 5'd0, F3_ADD, 5'd4, OP_I));

    write_instr(
        4,
        r_ins(F7_ZERO, 5'd4, 5'd1, F3_SLL, 5'd5, OP_R)
    );

    write_instr(5, i_ins(12'd31, 5'd0, F3_ADD, 5'd6, OP_I));

    write_instr(
        6,
        r_ins(F7_ZERO, 5'd6, 5'd1, F3_SLL, 5'd7, OP_R)
    );

    run_cycles(25);

    check_reg(108, 5'd3, 32'hFFFFF800);
    check_reg(108, 5'd5, 32'hFFFFF000);
    check_reg(108, 5'd7, 32'h00000000);


    // ========================================================================
    // TEST 109
    // SRL / SRA boundary
    // ========================================================================

    $display("[109] SRL / SRA boundary");

    reset_cpu();

    write_instr(
        0,
        u_ins(20'h80000, 5'd1, OP_LUI)
    ); // 0x80000000

    write_instr(
        1,
        i_ins(12'd31, 5'd0, F3_ADD, 5'd2, OP_I)
    );

    write_instr(
        2,
        r_ins(F7_ZERO, 5'd2, 5'd1, F3_SR, 5'd3, OP_R)
    );

    write_instr(
        3,
        r_ins(F7_SUB_SRA, 5'd2, 5'd1, F3_SR, 5'd4, OP_R)
    );

    run_cycles(18);

    check_reg(109, 5'd3, 32'h00000001);
    check_reg(109, 5'd4, 32'hFFFFFFFF);


    // ========================================================================
    // TEST 110
    // Signed / unsigned extreme comparison
    // ========================================================================

    $display("[110] Signed/unsigned extreme compare");

    reset_cpu();

    write_instr(
        0,
        u_ins(20'h80000, 5'd1, OP_LUI)
    ); // 0x80000000

    write_instr(
        1,
        u_ins(20'h7FFFF, 5'd2, OP_LUI)
    ); // 0x7ffff000

    write_instr(
        2,
        r_ins(F7_ZERO, 5'd2, 5'd1, F3_SLT, 5'd3, OP_R)
    );

    write_instr(
        3,
        r_ins(F7_ZERO, 5'd2, 5'd1, F3_SLTU, 5'd4, OP_R)
    );

    write_instr(
        4,
        r_ins(F7_ZERO, 5'd1, 5'd2, F3_SLT, 5'd5, OP_R)
    );

    write_instr(
        5,
        r_ins(F7_ZERO, 5'd1, 5'd2, F3_SLTU, 5'd6, OP_R)
    );

    run_cycles(25);

    check_reg(110, 5'd3, 32'd1);
    check_reg(110, 5'd4, 32'd0);
    check_reg(110, 5'd5, 32'd0);
    check_reg(110, 5'd6, 32'd1);


    // ========================================================================
    // TEST 111
    // x0 stress
    //
    // sub x3,x2,x0 = 5 - 0 = 5
    // or  x4,x3,x0 = 5 | 0 = 5
    // and x5,x4,x0 = 5 & 0 = 0
    // ========================================================================

    $display("[111] x0 stress");

    reset_cpu();

    write_instr(
        0,
        i_ins(12'd100, 5'd0, F3_ADD, 5'd0, OP_I)
    );

    write_instr(
        1,
        i_ins(12'd5, 5'd0, F3_ADD, 5'd1, OP_I)
    );

    write_instr(
        2,
        r_ins(F7_ZERO, 5'd0, 5'd1, F3_ADD, 5'd2, OP_R)
    );

    write_instr(
        3,
        r_ins(F7_SUB_SRA, 5'd0, 5'd2, F3_ADD, 5'd3, OP_R)
    );

    write_instr(
        4,
        r_ins(F7_ZERO, 5'd3, 5'd0, F3_OR, 5'd4, OP_R)
    );

    write_instr(
        5,
        r_ins(F7_ZERO, 5'd4, 5'd0, F3_AND, 5'd5, OP_R)
    );

    run_cycles(20);

    check_reg(111, 5'd0, 32'd0);
    check_reg(111, 5'd1, 32'd5);
    check_reg(111, 5'd2, 32'd5);
    check_reg(111, 5'd3, 32'd5);
    check_reg(111, 5'd4, 32'd5);
    check_reg(111, 5'd5, 32'd0);


    // ========================================================================
    // TEST 112
    // Store address forwarding
    // ========================================================================

    $display("[112] Store address forwarding");

    reset_cpu();

    write_instr(
        0,
        i_ins(12'h180, 5'd0, F3_ADD, 5'd1, OP_I)
    );

    write_instr(
        1,
        i_ins(12'd123, 5'd0, F3_ADD, 5'd2, OP_I)
    );

    write_instr(
        2,
        s_ins(12'd4, 5'd2, 5'd1, F3_SW, OP_S)
    );

    write_instr(
        3,
        i_ins(12'd4, 5'd1, F3_LW, 5'd3, OP_L)
    );

    run_cycles(20);

    check_reg(112, 5'd3, 32'd123);

    check_mem_byte(112, 32'h184, 8'h7B);
    check_mem_byte(112, 32'h185, 8'h00);
    check_mem_byte(112, 32'h186, 8'h00);
    check_mem_byte(112, 32'h187, 8'h00);


    // ========================================================================
    // TEST 113
    // Store address/data dependency
    // ========================================================================

    $display("[113] Store address/data dependency");

    reset_cpu();

    write_instr(
        0,
        i_ins(12'h200, 5'd0, F3_ADD, 5'd1, OP_I)
    );

    write_instr(
        1,
        i_ins(12'h12A, 5'd0, F3_ADD, 5'd2, OP_I)
    );

    write_instr(
        2,
        s_ins(12'd8, 5'd2, 5'd1, F3_SW, OP_S)
    );

    write_instr(
        3,
        i_ins(12'd8, 5'd1, F3_LW, 5'd3, OP_L)
    );

    run_cycles(20);

    check_reg(113, 5'd3, 32'h0000012A);

    check_mem_byte(113, 32'h208, 8'h2A);
    check_mem_byte(113, 32'h209, 8'h01);
    check_mem_byte(113, 32'h20A, 8'h00);
    check_mem_byte(113, 32'h20B, 8'h00);


    // ========================================================================
    // TEST 114
    // Load followed by multiple uses
    // ========================================================================

    $display("[114] Load followed by multiple uses");

    reset_cpu();

    write_instr(
        0,
        i_ins(12'h240, 5'd0, F3_ADD, 5'd1, OP_I)
    );

    write_instr(
        1,
        i_ins(12'h055, 5'd0, F3_ADD, 5'd2, OP_I)
    );

    write_instr(
        2,
        s_ins(12'd0, 5'd2, 5'd1, F3_SW, OP_S)
    );

    write_instr(
        3,
        i_ins(12'd0, 5'd1, F3_LW, 5'd3, OP_L)
    );

    write_instr(
        4,
        i_ins(12'd1, 5'd3, F3_ADD, 5'd4, OP_I)
    );

    write_instr(
        5,
        i_ins(12'd2, 5'd4, F3_ADD, 5'd5, OP_I)
    );

    write_instr(
        6,
        i_ins(12'd3, 5'd5, F3_ADD, 5'd6, OP_I)
    );

    run_cycles(30);

    check_reg(114, 5'd3, 32'd85);
    check_reg(114, 5'd4, 32'd86);
    check_reg(114, 5'd5, 32'd88);
    check_reg(114, 5'd6, 32'd91);


    // ========================================================================
    // TEST 115
    // Multiple memory locations
    // ========================================================================

    $display("[115] Multiple memory locations");

    reset_cpu();

    write_instr(
        0,
        i_ins(12'h280, 5'd0, F3_ADD, 5'd1, OP_I)
    );

    write_instr(
        1,
        i_ins(12'd11, 5'd0, F3_ADD, 5'd2, OP_I)
    );

    write_instr(
        2,
        i_ins(12'd22, 5'd0, F3_ADD, 5'd3, OP_I)
    );

    write_instr(
        3,
        i_ins(12'd33, 5'd0, F3_ADD, 5'd4, OP_I)
    );

    write_instr(
        4,
        s_ins(12'd0, 5'd2, 5'd1, F3_SW, OP_S)
    );

    write_instr(
        5,
        s_ins(12'd4, 5'd3, 5'd1, F3_SW, OP_S)
    );

    write_instr(
        6,
        s_ins(12'd8, 5'd4, 5'd1, F3_SW, OP_S)
    );

    write_instr(
        7,
        i_ins(12'd0, 5'd1, F3_LW, 5'd5, OP_L)
    );

    write_instr(
        8,
        i_ins(12'd4, 5'd1, F3_LW, 5'd6, OP_L)
    );

    write_instr(
        9,
        i_ins(12'd8, 5'd1, F3_LW, 5'd7, OP_L)
    );

    run_cycles(30);

    check_reg(115, 5'd5, 32'd11);
    check_reg(115, 5'd6, 32'd22);
    check_reg(115, 5'd7, 32'd33);


    // ========================================================================
    // TEST 116
    // Byte / halfword overwrite
    //
    // initial:
    //   0x12345678
    //
    // sb +1:
    //   byte +1 = 0x78
    //
    // sh +2:
    //   byte +2 = 0x78
    //   byte +3 = 0x56
    //
    // final:
    //   0x56787878
    // ========================================================================

    $display("[116] Byte/halfword overwrite");

    reset_cpu();

    write_instr(
        0,
        i_ins(12'h2C0, 5'd0, F3_ADD, 5'd1, OP_I)
    );

    write_instr(
        1,
        u_ins(20'h12345, 5'd2, OP_LUI)
    );

    write_instr(
        2,
        i_ins(12'h678, 5'd2, F3_ADD, 5'd2, OP_I)
    );

    write_instr(
        3,
        s_ins(12'd0, 5'd2, 5'd1, F3_SW, OP_S)
    );

    write_instr(
        4,
        s_ins(12'd1, 5'd2, 5'd1, F3_SB, OP_S)
    );

    write_instr(
        5,
        s_ins(12'd2, 5'd2, 5'd1, F3_SH, OP_S)
    );

    write_instr(
        6,
        i_ins(12'd0, 5'd1, F3_LW, 5'd3, OP_L)
    );

    run_cycles(25);

    check_reg(116, 5'd3, 32'h56787878);

    check_mem_byte(116, 32'h2C0, 8'h78);
    check_mem_byte(116, 32'h2C1, 8'h78);
    check_mem_byte(116, 32'h2C2, 8'h78);
    check_mem_byte(116, 32'h2C3, 8'h56);


    // ========================================================================
    // TEST 117
    // Branch target exactness
    // ========================================================================

    $display("[117] Branch target exactness");

    reset_cpu();

    write_instr(
        0,
        i_ins(12'd5, 5'd0, F3_ADD, 5'd1, OP_I)
    );

    write_instr(
        1,
        i_ins(12'd5, 5'd0, F3_ADD, 5'd2, OP_I)
    );

    write_instr(
        2,
        b_ins(13'd8, 5'd2, 5'd1, F3_BEQ, OP_B)
    );

    write_instr(
        3,
        i_ins(12'd1, 5'd0, F3_ADD, 5'd3, OP_I)
    );

    write_instr(
        4,
        i_ins(12'd7, 5'd0, F3_ADD, 5'd4, OP_I)
    );

    run_cycles(20);

    check_reg(117, 5'd3, 32'd0);
    check_reg(117, 5'd4, 32'd7);


    // ========================================================================
    // TEST 118
    // Branch with forwarded operands
    // ========================================================================

    $display("[118] Branch with forwarded operands");

    reset_cpu();

    write_instr(
        0,
        i_ins(12'd8, 5'd0, F3_ADD, 5'd1, OP_I)
    );

    write_instr(
        1,
        i_ins(12'd8, 5'd0, F3_ADD, 5'd2, OP_I)
    );

    write_instr(
        2,
        b_ins(13'd8, 5'd2, 5'd1, F3_BEQ, OP_B)
    );

    write_instr(
        3,
        i_ins(12'd99, 5'd0, F3_ADD, 5'd3, OP_I)
    );

    write_instr(
        4,
        i_ins(12'd11, 5'd0, F3_ADD, 5'd4, OP_I)
    );

    run_cycles(20);

    check_reg(118, 5'd3, 32'd0);
    check_reg(118, 5'd4, 32'd11);


    // ========================================================================
    // TEST 119
    // Backward branch / loop
    //
    // slot2: add  x2, x2, x1
    // slot3: addi x1, x1, -1
    // slot4: bne  x1, x0, -8
    //
    // IMPORTANT:
    //   -8 in 13-bit signed representation = 13'h1FF8
    //
    // 3 + 2 + 1 = 6
    // ========================================================================

    $display("[119] Backward branch loop");

    reset_cpu();

    write_instr(
        0,
        i_ins(12'd3, 5'd0, F3_ADD, 5'd1, OP_I)
    ); // x1=3

    write_instr(
        1,
        i_ins(12'd0, 5'd0, F3_ADD, 5'd2, OP_I)
    ); // x2=0

    write_instr(
        2,
        r_ins(F7_ZERO, 5'd1, 5'd2, F3_ADD, 5'd2, OP_R)
    ); // x2 += x1

    write_instr(
        3,
        i_ins(12'hFFF, 5'd1, F3_ADD, 5'd1, OP_I)
    ); // x1--

    write_instr(
        4,
        b_ins(13'h1FF8, 5'd0, 5'd1, F3_BNE, OP_B)
    ); // -8 -> slot2

    write_instr(5, NOP);

    run_cycles(50);

    check_reg(119, 5'd1, 32'd0);
    check_reg(119, 5'd2, 32'd6);


    // ========================================================================
    // TEST 120
    // JAL link forwarding
    // ========================================================================

    $display("[120] JAL link forwarding");

    reset_cpu();

    write_instr(
        0,
        j_ins(21'd8, 5'd1, OP_JAL)
    );

    write_instr(
        1,
        i_ins(12'd99, 5'd0, F3_ADD, 5'd2, OP_I)
    );

    write_instr(
        2,
        i_ins(12'd4, 5'd1, F3_ADD, 5'd3, OP_I)
    );

    run_cycles(20);

    check_reg(120, 5'd1, 32'd4);
    check_reg(120, 5'd3, 32'd8);


    // ========================================================================
    // TEST 121
    // JALR link forwarding
    // ========================================================================

    $display("[121] JALR link forwarding");

    reset_cpu();

    write_instr(
        0,
        i_ins(12'd12, 5'd0, F3_ADD, 5'd1, OP_I)
    );

    write_instr(
        1,
        i_ins(12'd0, 5'd1, F3_ADD, 5'd2, OP_JALR)
    );

    write_instr(
        2,
        i_ins(12'd99, 5'd0, F3_ADD, 5'd3, OP_I)
    );

    write_instr(
        3,
        i_ins(12'd4, 5'd2, F3_ADD, 5'd4, OP_I)
    );

    run_cycles(25);

    check_reg(121, 5'd2, 32'd8);
    check_reg(121, 5'd4, 32'd12);


    // ========================================================================
    // TEST 122
    // AUIPC forwarding
    // ========================================================================

    $display("[122] AUIPC forwarding");

    reset_cpu();

    write_instr(
        0,
        u_ins(20'h00010, 5'd1, OP_AUIPC)
    );

    write_instr(
        1,
        i_ins(12'd4, 5'd1, F3_ADD, 5'd2, OP_I)
    );

    write_instr(
        2,
        i_ins(12'd8, 5'd2, F3_ADD, 5'd3, OP_I)
    );

    run_cycles(20);

    check_reg(122, 5'd1, 32'h00010000);
    check_reg(122, 5'd2, 32'h00010004);
    check_reg(122, 5'd3, 32'h0001000C);


    // ========================================================================
    // TEST 123
    // LUI dependency chain
    // ========================================================================

    $display("[123] LUI dependency chain");

    reset_cpu();

    write_instr(
        0,
        u_ins(20'hABCDE, 5'd1, OP_LUI)
    );

    write_instr(
        1,
        i_ins(12'd1, 5'd1, F3_ADD, 5'd2, OP_I)
    );

    write_instr(
        2,
        i_ins(12'd2, 5'd2, F3_ADD, 5'd3, OP_I)
    );

    run_cycles(20);

    check_reg(123, 5'd1, 32'hABCDE000);
    check_reg(123, 5'd2, 32'hABCDE001);
    check_reg(123, 5'd3, 32'hABCDE003);


    // ========================================================================
    // TEST 124
    // Control-flow chain
    // ========================================================================

    $display("[124] Control-flow chain");

    reset_cpu();

    // slot0: JAL -> slot2
    write_instr(
        0,
        j_ins(21'd8, 5'd1, OP_JAL)
    );

    // skipped
    write_instr(
        1,
        i_ins(12'd11, 5'd0, F3_ADD, 5'd2, OP_I)
    );

    // slot2
    write_instr(
        2,
        i_ins(12'd22, 5'd0, F3_ADD, 5'd2, OP_I)
    );

    // slot3: BEQ -> slot5
    write_instr(
        3,
        b_ins(13'd8, 5'd2, 5'd2, F3_BEQ, OP_B)
    );

    // skipped
    write_instr(
        4,
        i_ins(12'd44, 5'd0, F3_ADD, 5'd3, OP_I)
    );

    // target
    write_instr(
        5,
        i_ins(12'd55, 5'd0, F3_ADD, 5'd4, OP_I)
    );

    run_cycles(30);

    check_reg(124, 5'd1, 32'd4);
    check_reg(124, 5'd2, 32'd22);
    check_reg(124, 5'd3, 32'd0);
    check_reg(124, 5'd4, 32'd55);


    // ========================================================================
    // TEST 125 - CSR register and immediate operations
    // ========================================================================
    $display("[125] CSR read/modify/write");
    reset_cpu();
    write_instr(0, i_ins(12'h055, 5'd0, F3_ADD, 5'd4, OP_I));
    write_instr(1, csr_ins(12'h340, 5'd4, 3'b001, 5'd3)); // csrrw x3,mscratch,x4
    write_instr(2, csr_ins(12'h340, 5'd0, 3'b010, 5'd5)); // csrrs x5,mscratch,x0
    write_instr(3, csr_ins(12'h340, 5'd3, 3'b101, 5'd6)); // csrrwi x6,mscratch,3
    write_instr(4, csr_ins(12'h340, 5'd0, 3'b010, 5'd7)); // csrrs x7,mscratch,x0
    write_instr(5, j_ins(21'd0, 5'd0, OP_JAL));
    run_cycles(35);
    check_reg(125, 5'd3, 32'h00000000);
    check_reg(125, 5'd5, 32'h00000055);
    check_reg(125, 5'd6, 32'h00000055);
    check_reg(125, 5'd7, 32'h00000003);


    // ========================================================================
    // TEST 126 - ECALL, mcause/mepc and MRET
    // ========================================================================
    $display("[126] ECALL trap and MRET");
    reset_cpu();
    write_instr(0, i_ins(12'd1, 5'd0, F3_ADD, 5'd1, OP_I));
    write_instr(1, 32'h00000073); // ecall
    write_instr(2, i_ins(12'd2, 5'd0, F3_ADD, 5'd2, OP_I));
    write_instr(3, j_ins(21'd0, 5'd0, OP_JAL));
    write_instr(64, csr_ins(12'h342, 5'd0, 3'b010, 5'd3)); // mcause
    write_instr(65, csr_ins(12'h341, 5'd0, 3'b010, 5'd4)); // mepc
    write_instr(66, i_ins(12'd4, 5'd4, F3_ADD, 5'd4, OP_I));
    write_instr(67, csr_ins(12'h341, 5'd4, 3'b001, 5'd0));
    write_instr(68, 32'h30200073); // mret
    run_cycles(70);
    check_reg(126, 5'd2, 32'd2);
    check_reg(126, 5'd3, 32'd11);
    check_reg(126, 5'd4, 32'd8);


    // ========================================================================
    // TEST 127 - illegal instruction, mtval and return
    // ========================================================================
    $display("[127] Illegal-instruction trap");
    reset_cpu();
    write_instr(0, 32'hFFFFFFFF);
    write_instr(1, i_ins(12'd6, 5'd0, F3_ADD, 5'd6, OP_I));
    write_instr(2, j_ins(21'd0, 5'd0, OP_JAL));
    write_instr(64, csr_ins(12'h342, 5'd0, 3'b010, 5'd8)); // mcause
    write_instr(65, csr_ins(12'h343, 5'd0, 3'b010, 5'd9)); // mtval
    write_instr(66, csr_ins(12'h341, 5'd0, 3'b010, 5'd10));
    write_instr(67, i_ins(12'd4, 5'd10, F3_ADD, 5'd10, OP_I));
    write_instr(68, csr_ins(12'h341, 5'd10, 3'b001, 5'd0));
    write_instr(69, 32'h30200073);
    run_cycles(75);
    check_reg(127, 5'd6, 32'd6);
    check_reg(127, 5'd8, 32'd2);
    check_reg(127, 5'd9, 32'hFFFFFFFF);


    // ========================================================================
    // TEST 128 - machine timer interrupt
    // ========================================================================
    $display("[128] Machine timer interrupt");
    reset_cpu();
    write_instr(0, i_ins(12'd128, 5'd0, F3_ADD, 5'd1, OP_I));
    write_instr(1, csr_ins(12'h304, 5'd1, 3'b010, 5'd0)); // set mie.MTIE
    write_instr(2, csr_ins(12'h300, 5'd8, 3'b110, 5'd0)); // csrsi mstatus,8
    write_instr(3, j_ins(21'd0, 5'd0, OP_JAL));
    write_instr(64, i_ins(12'd12, 5'd0, F3_ADD, 5'd12, OP_I));
    write_instr(65, j_ins(21'd0, 5'd0, OP_JAL));
    run_cycles(18);
    irq_timer = 1'b1;
    run_cycles(30);
    irq_timer = 1'b0;
    check_reg(128, 5'd12, 32'd12);
    check_value(128, "mcause", dut.csr_file_inst_0.mcause, 32'h80000007);


    // ========================================================================
    // TEST 129 - predictor training: one initial taken miss and one loop-exit miss
    // ========================================================================
    $display("[129] Dynamic branch predictor counters");
    reset_cpu();
    write_instr(0, i_ins(12'd4, 5'd0, F3_ADD, 5'd1, OP_I));
    write_instr(1, i_ins(12'd1, 5'd2, F3_ADD, 5'd2, OP_I));
    write_instr(2, i_ins(12'hFFF, 5'd1, F3_ADD, 5'd1, OP_I));
    write_instr(3, b_ins(13'h1FF8, 5'd0, 5'd1, F3_BNE, OP_B)); // -8
    write_instr(4, csr_ins(12'hC03, 5'd0, 3'b010, 5'd3));
    write_instr(5, csr_ins(12'hC04, 5'd0, 3'b010, 5'd4));
    write_instr(6, j_ins(21'd0, 5'd0, OP_JAL));
    run_cycles(65);
    check_reg(129, 5'd2, 32'd4);
    check_reg(129, 5'd3, 32'd4);
    check_reg(129, 5'd4, 32'd2);


    // ========================================================================
    // TEST 130 - exactly one load-use interlock
    // ========================================================================
    $display("[130] Load-use stall counter");
    reset_cpu();
    dut.dcache_mem_inst_0.mem[16] = 32'h0000002A;
    write_instr(0, i_ins(12'd64, 5'd0, F3_ADD, 5'd1, OP_I));
    write_instr(1, i_ins(12'd0, 5'd1, F3_LW, 5'd2, OP_L));
    write_instr(2, i_ins(12'd1, 5'd2, F3_ADD, 5'd3, OP_I));
    write_instr(3, csr_ins(12'hC05, 5'd0, 3'b010, 5'd4));
    write_instr(4, j_ins(21'd0, 5'd0, OP_JAL));
    run_cycles(40);
    check_reg(130, 5'd3, 32'h0000002B);
    check_reg(130, 5'd4, 32'd1);


    // ========================================================================
    // TEST 131 - cache cold miss, hit, dirty eviction and refill
    // ========================================================================
    $display("[131] Two-way cache and dirty writeback");
    reset_cpu();
    cache_test_backend.mem[0]  = 32'h11111111;
    cache_test_backend.mem[1]  = 32'h22222222;
    cache_test_backend.mem[8]  = 32'hAAAAAAAA; // byte address 0x20
    cache_test_backend.mem[16] = 32'hBBBBBBBB; // byte address 0x40
    begin : cache_test_values
        reg [31:0] cache_data;
        cache_read_word(32'h00000000, cache_data);
        check_value(131, "cold refill word0", cache_data, 32'h11111111);
        cache_read_word(32'h00000004, cache_data);
        check_value(131, "same-line hit word1", cache_data, 32'h22222222);
        cache_write_word(32'h00000000, 32'hDEADBEEF, 4'b1111);
        cache_read_word(32'h00000000, cache_data);
        check_value(131, "write hit", cache_data, 32'hDEADBEEF);
        cache_read_word(32'h00000020, cache_data);
        check_value(131, "second way refill", cache_data, 32'hAAAAAAAA);
        cache_read_word(32'h00000040, cache_data);
        check_value(131, "conflict refill", cache_data, 32'hBBBBBBBB);
        check_value(131, "dirty line writeback", cache_test_backend.mem[0], 32'hDEADBEEF);
        cache_read_word(32'h00000000, cache_data);
        check_value(131, "reload written line", cache_data, 32'hDEADBEEF);
    end


    // ========================================================================
    // Summary
    // ========================================================================

    $display("====================================================");

    if (errors == 0)
    begin
        $display(" STRESS TEST PASSED: 0 failures");
    end
    else
    begin
        $display(
            " STRESS TEST FAILED: %0d failures",
            errors
        );
    end

    $display("====================================================");

    // Run the compiled CoreMark image in the same Vivado simulation.
    run_coremark();

    $display("");
    $display("====================================================");
    if (errors == 0)
        $display(" ALL TESTS AND COREMARK COMPLETED: 0 failures");
    else
        $display(" FINAL RESULT: %0d failures", errors);
    $display("====================================================");

    $finish;

end

endmodule
