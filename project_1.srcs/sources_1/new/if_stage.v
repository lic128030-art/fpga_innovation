module if_stage
(
    input  wire        clk,
    input  wire        rst_n,
    input  wire        stall,
    input  wire [1:0]  flush,
    input  wire [31:0] pc_next,
    input  wire        cache_rsp_valid,
    input  wire [31:0] cache_rsp_data,
    output wire        cache_req_valid,
    output wire [31:0] cache_req_addr,
    output wire [31:0] pc,
    output wire [31:0] pc_plus4,
    output reg  [31:0] instruction
);

reg [31:0] pc_reg;

assign pc              = pc_reg;
assign pc_plus4        = pc_reg + 32'd4;
assign cache_req_valid = rst_n;
assign cache_req_addr  = pc_reg;

always @(posedge clk or negedge rst_n) begin
    if(!rst_n)
        pc_reg <= 32'd0;
    else if(|flush)
        pc_reg <= pc_next;
    else if(!stall && cache_rsp_valid)
        pc_reg <= pc_next;
end

always @(posedge clk or negedge rst_n) begin
    if(!rst_n)
        instruction <= 32'd0;
    else if(|flush)
        instruction <= 32'd0;
    else if(!stall && cache_rsp_valid)
        instruction <= cache_rsp_data;
end

endmodule
