`timescale 1ns / 1ps

// Whole-cache-line adapter backed by a line-addressed synchronous RAM.
//
// The memory is physically described as LINE_WORDS*32 bits wide rather than
// as a 32-bit word RAM with LINE_WORDS parallel accesses. This is a supported
// single-port block-RAM pattern in Vivado and avoids dissolving a large memory
// into individual flip-flops/LUTs.
module cache_mem_adapter #(
    parameter LINE_WORDS = 4,
    parameter OFFSET_W   = 2,
    parameter MEM_WORDS  = 16384,
    parameter ADDR_W     = 14,
    parameter INIT_FILE  = ""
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
    localparam LINE_BITS   = LINE_WORDS * 32;
    localparam LINE_COUNT  = MEM_WORDS / LINE_WORDS;
    localparam LINE_ADDR_W = ADDR_W - OFFSET_W;

    (* ram_style = "block" *)
    reg [LINE_BITS-1:0] mem [0:LINE_COUNT-1];

    // Vivado maps this initialization into the BRAM INIT attributes used by
    // the generated bitstream. Each file entry is one complete cache line.
    initial begin
        if (INIT_FILE != "")
            $readmemh(INIT_FILE, mem);
    end

    wire [LINE_ADDR_W-1:0] line_addr =
        req_addr[ADDR_W+1:OFFSET_W+2];

    assign req_ready = 1'b1;

    always @(posedge clk) begin
        if (!rst_n) begin
            rsp_valid <= 1'b0;
            rsp_rline <= {LINE_BITS{1'b0}};
        end else begin
            rsp_valid <= 1'b0;
            if (req_valid) begin
                if (req_write)
                    mem[line_addr] <= req_wline;
                else begin
                    rsp_rline <= mem[line_addr];
                    rsp_valid <= 1'b1;
                end
            end
        end
    end
endmodule
