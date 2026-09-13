`timescale 1ns / 1ps

// Whole-cache-line adapter backed by a word-addressed RAM.
// A line write is accepted in one cycle. A line read returns on the cycle
// following the request. The interface matches cache_0 and can later be
// replaced by an AXI burst master without changing the cache controller.
module cache_mem_adapter #(
    parameter LINE_WORDS = 4,
    parameter OFFSET_W   = 2,
    parameter MEM_WORDS  = 16384,
    parameter ADDR_W     = 14
) (
    input  wire clk,
    input  wire rst_n,
    input  wire req_valid,
    output wire req_ready,
    input  wire req_write,
    input  wire [31:0] req_addr,
    input  wire [LINE_WORDS*32-1:0] req_wline,
    output reg  rsp_valid,
    output reg  [LINE_WORDS*32-1:0] rsp_rline
);
    (* ram_style = "block" *)
    reg [31:0] mem [0:MEM_WORDS-1];
    integer i;
    wire [ADDR_W-1:0] base_word = req_addr[ADDR_W+1:2];

    assign req_ready = 1'b1;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            rsp_valid <= 1'b0;
            rsp_rline <= {(LINE_WORDS*32){1'b0}};
        end else begin
            rsp_valid <= 1'b0;
            if (req_valid && req_ready) begin
                if (req_write) begin
                    for (i = 0; i < LINE_WORDS; i = i + 1)
                        mem[base_word+i] <= req_wline[i*32 +: 32];
                end else begin
                    for (i = 0; i < LINE_WORDS; i = i + 1)
                        rsp_rline[i*32 +: 32] <= mem[base_word+i];
                    rsp_valid <= 1'b1;
                end
            end
        end
    end
endmodule
