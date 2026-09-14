`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// Company:
// Engineer:
//
// Create Date: 2026/09/14 13:31:45
// Design Name:
// Module Name: cpu_sys_top
// Project Name:
// Target Devices:
// Tool Versions:
// Description:
//
// Dependencies:
//
// Revision:
// Revision 0.01 - File Created
// Additional Comments:
//
//////////////////////////////////////////////////////////////////////////////////


module cpu_sys_top
(
    input wire clk,
    input wire rst_n,
    output reg uart_tx
);

localparam integer UART_CLKS_PER_BIT = 434; // 50 MHz / 115200 baud
localparam integer UART_FIFO_DEPTH   = 1024;

// Free-running cycle counter used by the CPU's memory-mapped timer register.
// Keeping it inside this wrapper avoids exporting simulation-only MMIO ports.
reg [31:0] system_timer;

always @(posedge clk or negedge rst_n) begin
    if (!rst_n)
        system_timer <= 32'b0;
    else
        system_timer <= system_timer + 32'd1;
end

// These signals are intentionally internal for the placement/routing build.
// They can later be connected to UART/status logic in a board-level wrapper.
(* KEEP = "TRUE" *) wire [7:0] cpu_mmio_char;
(* KEEP = "TRUE" *) wire       cpu_mmio_char_valid;
(* KEEP = "TRUE" *) wire       cpu_mmio_exit_valid;

// CoreMark emits its report much faster than a physical UART can transmit it.
// This FIFO captures the complete report while the 8-N-1 transmitter drains it.
(* ram_style = "distributed" *) reg [7:0] uart_fifo [0:UART_FIFO_DEPTH-1];
reg [9:0]  uart_wr_ptr;
reg [9:0]  uart_rd_ptr;
reg [10:0] uart_fifo_count;
reg        uart_fifo_overflow;

reg        uart_busy;
reg [8:0]  uart_baud_count;
reg [3:0]  uart_bit_index;
reg [9:0]  uart_shift;

wire uart_fifo_full = (uart_fifo_count == UART_FIFO_DEPTH);
wire uart_enqueue = cpu_mmio_char_valid && !uart_fifo_full;
wire uart_dequeue = !uart_busy && (uart_fifo_count != 0);

always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
        uart_wr_ptr        <= 10'b0;
        uart_rd_ptr        <= 10'b0;
        uart_fifo_count    <= 11'b0;
        uart_fifo_overflow <= 1'b0;
    end else begin
        if (uart_enqueue)
            uart_wr_ptr <= uart_wr_ptr + 10'd1;

        if (uart_dequeue)
            uart_rd_ptr <= uart_rd_ptr + 10'd1;

        case ({uart_enqueue, uart_dequeue})
            2'b10: uart_fifo_count <= uart_fifo_count + 11'd1;
            2'b01: uart_fifo_count <= uart_fifo_count - 11'd1;
            default: uart_fifo_count <= uart_fifo_count;
        endcase

        if (cpu_mmio_char_valid && uart_fifo_full)
            uart_fifo_overflow <= 1'b1;
    end
end

// Keep the FIFO payload write in a reset-free process so Vivado can infer RAM.
always @(posedge clk) begin
    if (uart_enqueue)
        uart_fifo[uart_wr_ptr] <= cpu_mmio_char;
end

always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
        uart_tx         <= 1'b1;
        uart_busy       <= 1'b0;
        uart_baud_count <= 9'b0;
        uart_bit_index  <= 4'b0;
        uart_shift      <= 10'h3ff;
    end else if (!uart_busy) begin
        uart_tx         <= 1'b1;
        uart_baud_count <= 9'b0;
        uart_bit_index  <= 4'b0;
        if (uart_fifo_count != 0) begin
            uart_shift <= {1'b1, uart_fifo[uart_rd_ptr], 1'b0};
            uart_tx    <= 1'b0;
            uart_busy  <= 1'b1;
        end
    end else if (uart_baud_count == UART_CLKS_PER_BIT - 1) begin
        uart_baud_count <= 9'b0;
        if (uart_bit_index == 4'd9) begin
            uart_tx   <= 1'b1;
            uart_busy <= 1'b0;
        end else begin
            uart_bit_index <= uart_bit_index + 4'd1;
            uart_shift     <= {1'b1, uart_shift[9:1]};
            uart_tx        <= uart_shift[1];
        end
    end else begin
        uart_baud_count <= uart_baud_count + 9'd1;
    end
end

// Preserve the processor hierarchy for readable utilization/timing reports.
(* DONT_TOUCH = "TRUE", KEEP_HIERARCHY = "TRUE" *)
rv32i_cpu_top cpu_inst_0
(
    .clk             (clk),
    .rst_n           (rst_n),
    .mmio_timer      (system_timer),
    .irq_software    (1'b0),
    .irq_timer       (1'b0),
    .irq_external    (1'b0),
    .mmio_char       (cpu_mmio_char),
    .mmio_char_valid (cpu_mmio_char_valid),
    .mmio_exit_valid (cpu_mmio_exit_valid)
);

endmodule
