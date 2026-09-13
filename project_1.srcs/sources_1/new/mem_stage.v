module mem_stage
(
    input wire clk,
    input wire rst_n,
    input wire pipeline_advance,
    input wire memread,
    input wire memwrite,
    input wire [2:0] loadtype,
    input wire [1:0] storetype,
    input wire [31:0] alu_result,
    input wire [31:0] store_data,
    input wire [31:0] mmio_timer,

    output wire cache_req_valid,
    output wire cache_req_write,
    output wire [31:0] cache_req_addr,
    output reg  [31:0] cache_req_wdata,
    output reg  [3:0] cache_req_wstrb,
    input wire cache_rsp_valid,
    input wire [31:0] cache_rsp_rdata,
    output wire cache_stall,

    output reg [31:0] mem_data,
    output reg [7:0] mmio_char,
    output reg mmio_char_valid,
    output reg mmio_exit_valid
);
    localparam [2:0] load_none=3'b000, load_lb=3'b001,
                     load_lh=3'b010, load_lw=3'b011,
                     load_lbu=3'b100, load_lhu=3'b101;
    localparam [1:0] store_none=2'b00, store_sb=2'b01,
                     store_sh=2'b10, store_sw=2'b11;

    wire [1:0] byte_lane = alu_result[1:0];
    wire is_mmio = (alu_result[31:4] == 28'h0100_0000);
    wire mmio_timer_r = is_mmio && (alu_result[3:0] == 4'd0);
    wire mmio_uart_w  = is_mmio && (alu_result[3:0] == 4'd4);
    wire mmio_exit_w  = is_mmio && (alu_result[3:0] == 4'd8);

    assign cache_req_valid = (memread || memwrite) && !is_mmio;
    assign cache_req_write = memwrite;
    assign cache_req_addr  = alu_result;
    assign cache_stall = cache_req_valid && !cache_rsp_valid;

    always @(*) begin
        cache_req_wdata = store_data;
        cache_req_wstrb = 4'b0000;
        case(storetype)
            store_sb: begin
                cache_req_wdata = {4{store_data[7:0]}};
                cache_req_wstrb = 4'b0001 << byte_lane;
            end
            store_sh: begin
                cache_req_wdata = {2{store_data[15:0]}};
                cache_req_wstrb = byte_lane[1] ? 4'b1100 : 4'b0011;
            end
            store_sw: begin
                cache_req_wdata = store_data;
                cache_req_wstrb = 4'b1111;
            end
            default: begin
                cache_req_wdata = store_data;
                cache_req_wstrb = 4'b0000;
            end
        endcase
    end

    wire [7:0] sel_byte = byte_lane[1] ?
        (byte_lane[0] ? cache_rsp_rdata[31:24] : cache_rsp_rdata[23:16]) :
        (byte_lane[0] ? cache_rsp_rdata[15:8] : cache_rsp_rdata[7:0]);
    wire [15:0] sel_half = byte_lane[1] ? cache_rsp_rdata[31:16] :
                                                cache_rsp_rdata[15:0];

    always @(*) begin
        mem_data = 32'b0;
        if (memread && is_mmio && mmio_timer_r)
            mem_data = mmio_timer;
        else if (memread && cache_rsp_valid) begin
            case(loadtype)
                load_lb : mem_data = {{24{sel_byte[7]}}, sel_byte};
                load_lh : mem_data = {{16{sel_half[15]}}, sel_half};
                load_lw : mem_data = cache_rsp_rdata;
                load_lbu: mem_data = {24'b0, sel_byte};
                load_lhu: mem_data = {16'b0, sel_half};
                default : mem_data = 32'b0;
            endcase
        end
    end

    always @(posedge clk or negedge rst_n) begin
        if(!rst_n) begin
            mmio_char <= 8'b0;
            mmio_char_valid <= 1'b0;
            mmio_exit_valid <= 1'b0;
        end else begin
            mmio_char_valid <= 1'b0;
            mmio_exit_valid <= 1'b0;
            if(pipeline_advance && memwrite && is_mmio) begin
                if(mmio_uart_w) begin
                    mmio_char <= store_data[7:0];
                    mmio_char_valid <= 1'b1;
                end else if(mmio_exit_w) begin
                    mmio_exit_valid <= 1'b1;
                end
            end
        end
    end
endmodule
