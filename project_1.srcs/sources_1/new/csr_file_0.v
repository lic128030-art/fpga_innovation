// RV32 machine-mode CSR/trap block. Implements the mandatory machine CSRs
// needed by bare-metal software plus 64-bit cycle/instret counters.
module csr_file_0 #(
    parameter RESET_MTVEC = 32'h00000100
) (
    input wire clk, input wire rst_n,
    input wire retire,
    input wire event_branch, input wire event_mispredict,
    input wire event_load_stall,
    input wire csr_valid, input wire [2:0] csr_funct3,
    input wire [11:0] csr_addr, input wire [31:0] csr_rs1_value,
    input wire [4:0] csr_zimm, output reg [31:0] csr_rdata,
    input wire trap_enter, input wire trap_is_interrupt,
    input wire [4:0] trap_code, input wire [31:0] trap_pc,
    input wire [31:0] trap_value, input wire mret,
    input wire irq_software, input wire irq_timer, input wire irq_external,
    output wire interrupt_pending, output reg [4:0] interrupt_code,
    output wire [31:0] trap_vector, output wire [31:0] mepc_out
);
    reg [31:0] mstatus, mie, mtvec, mscratch, mepc, mcause, mtval, mip;
    reg [63:0] mcycle, minstret;
    reg [63:0] mhpmcounter3, mhpmcounter4, mhpmcounter5;
    wire csr_imm = csr_funct3[2];
    wire [31:0] csr_operand = csr_imm ? {27'b0,csr_zimm} : csr_rs1_value;
    reg [31:0] csr_wdata;
    wire csr_write = csr_valid && (csr_funct3[1:0] == 2'b01 ||
                     ((csr_funct3[1:0] == 2'b10 || csr_funct3[1:0] == 2'b11) && csr_operand != 0));
    always @(*) begin
        case(csr_addr)
          12'h300: csr_rdata=mstatus; 12'h304: csr_rdata=mie;
          12'h305: csr_rdata=mtvec;    12'h340: csr_rdata=mscratch;
          12'h341: csr_rdata=mepc;     12'h342: csr_rdata=mcause;
          12'h343: csr_rdata=mtval;    12'h344: csr_rdata=mip;
          12'hB00,12'hC00: csr_rdata=mcycle[31:0];
          12'hB80,12'hC80: csr_rdata=mcycle[63:32];
          12'hB02,12'hC02: csr_rdata=minstret[31:0];
          12'hB82,12'hC82: csr_rdata=minstret[63:32];
          12'hB03,12'hC03: csr_rdata=mhpmcounter3[31:0]; // control transfers
          12'hB83,12'hC83: csr_rdata=mhpmcounter3[63:32];
          12'hB04,12'hC04: csr_rdata=mhpmcounter4[31:0]; // mispredictions
          12'hB84,12'hC84: csr_rdata=mhpmcounter4[63:32];
          12'hB05,12'hC05: csr_rdata=mhpmcounter5[31:0]; // load-use stalls
          12'hB85,12'hC85: csr_rdata=mhpmcounter5[63:32];
          12'hF11: csr_rdata=32'b0; // mvendorid: non-commercial
          12'hF12: csr_rdata=32'b0; // marchid
          12'hF13: csr_rdata=32'b0; // mimpid
          12'hF14: csr_rdata=32'b0; // mhartid
          default: csr_rdata=32'b0;
        endcase
        case(csr_funct3[1:0])
          2'b01: csr_wdata=csr_operand;
          2'b10: csr_wdata=csr_rdata | csr_operand;
          2'b11: csr_wdata=csr_rdata & ~csr_operand;
          default: csr_wdata=csr_rdata;
        endcase
    end
    wire [31:0] active_irq = mie & mip;
    assign interrupt_pending = mstatus[3] && (|active_irq);
    always @(*) begin
        if(active_irq[11]) interrupt_code=5'd11;
        else if(active_irq[7]) interrupt_code=5'd7;
        else interrupt_code=5'd3;
    end
    assign trap_vector = (mtvec[1:0]==2'b01 && trap_is_interrupt) ?
                         {mtvec[31:2],2'b00}+({27'b0,trap_code}<<2) :
                         {mtvec[31:2],2'b00};
    assign mepc_out=mepc;

    always @(posedge clk or negedge rst_n) begin
      if(!rst_n) begin
        mstatus<=0; mie<=0; mtvec<=RESET_MTVEC; mscratch<=0; mepc<=0;
        mcause<=0; mtval<=0; mip<=0; mcycle<=0; minstret<=0;
        mhpmcounter3<=0; mhpmcounter4<=0; mhpmcounter5<=0;
      end else begin
        mcycle<=mcycle+1'b1; if(retire) minstret<=minstret+1'b1;
        if(event_branch) mhpmcounter3<=mhpmcounter3+1'b1;
        if(event_mispredict) mhpmcounter4<=mhpmcounter4+1'b1;
        if(event_load_stall) mhpmcounter5<=mhpmcounter5+1'b1;
        mip[3]<=irq_software; mip[7]<=irq_timer; mip[11]<=irq_external;
        if(csr_write) case(csr_addr)
          12'h300:mstatus<=csr_wdata; 12'h304:mie<=csr_wdata;
          12'h305:mtvec<=csr_wdata; 12'h340:mscratch<=csr_wdata;
          12'h341:mepc<=csr_wdata; 12'h342:mcause<=csr_wdata;
          12'h343:mtval<=csr_wdata;
          12'hB00:mcycle[31:0]<=csr_wdata; 12'hB80:mcycle[63:32]<=csr_wdata;
          12'hB02:minstret[31:0]<=csr_wdata; 12'hB82:minstret[63:32]<=csr_wdata;
          12'hB03:mhpmcounter3[31:0]<=csr_wdata; 12'hB83:mhpmcounter3[63:32]<=csr_wdata;
          12'hB04:mhpmcounter4[31:0]<=csr_wdata; 12'hB84:mhpmcounter4[63:32]<=csr_wdata;
          12'hB05:mhpmcounter5[31:0]<=csr_wdata; 12'hB85:mhpmcounter5[63:32]<=csr_wdata;
        endcase
        if(trap_enter) begin
          mepc<=trap_pc; mcause<={trap_is_interrupt,26'b0,trap_code}; mtval<=trap_value;
          mstatus[7]<=mstatus[3]; mstatus[3]<=1'b0; mstatus[12:11]<=2'b11;
        end else if(mret) begin
          mstatus[3]<=mstatus[7]; mstatus[7]<=1'b1; mstatus[12:11]<=2'b00;
        end
      end
    end
endmodule
