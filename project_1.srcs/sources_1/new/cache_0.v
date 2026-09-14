// Blocking, write-back, write-allocate, two-way set-associative cache.
// Cache hits complete combinationally so a hit does not insert a pipeline
// bubble. A miss holds one request while a whole line is written back/refilled.
module cache_0 #(
    parameter SETS = 64,
    parameter INDEX_W = 6,
    parameter LINE_WORDS = 4,
    parameter OFFSET_W = 2
) (
    input wire clk, input wire rst_n,
    input wire req_valid, output wire req_ready,
    input wire req_write, input wire [31:0] req_addr,
    input wire [31:0] req_wdata, input wire [3:0] req_wstrb,
    output reg rsp_valid, output reg [31:0] rsp_rdata,
    output reg mem_req_valid, input wire mem_req_ready,
    output reg mem_req_write, output reg [31:0] mem_req_addr,
    output reg [LINE_WORDS*32-1:0] mem_req_wline,
    input wire mem_rsp_valid,
    input wire [LINE_WORDS*32-1:0] mem_rsp_rline
);
    localparam TAG_W = 32 - INDEX_W - OFFSET_W - 2;
    localparam S_IDLE=3'd0, S_WB=3'd1, S_REFILL=3'd2, S_REPLAY=3'd3;

    reg [2:0] state;
    reg valid0[0:SETS-1], valid1[0:SETS-1];
    reg dirty0[0:SETS-1], dirty1[0:SETS-1];
    reg lru[0:SETS-1];
    // Payload arrays deliberately have no reset and are written in a separate
    // clocked process. Their contents are ignored while valid=0, allowing
    // Vivado to implement them as compact distributed RAM instead of a large
    // bank of resettable registers and read multiplexers.
    (* ram_style = "distributed" *)
    reg [TAG_W-1:0] tag0[0:SETS-1], tag1[0:SETS-1];
    (* ram_style = "distributed" *)
    reg [LINE_WORDS*32-1:0] data0[0:SETS-1], data1[0:SETS-1];
    reg r_write;
    reg [31:0] r_addr, r_wdata;
    reg [3:0] r_wstrb;
    reg victim;
    integer i;

    wire [INDEX_W-1:0] live_index = req_addr[INDEX_W+OFFSET_W+1:OFFSET_W+2];
    wire [OFFSET_W-1:0] live_word_off = req_addr[OFFSET_W+1:2];
    wire [TAG_W-1:0] live_tag = req_addr[31:INDEX_W+OFFSET_W+2];
    wire live_hit0 = valid0[live_index] && tag0[live_index] == live_tag;
    wire live_hit1 = valid1[live_index] && tag1[live_index] == live_tag;
    wire live_hit = live_hit0 || live_hit1;
    wire [INDEX_W-1:0] saved_index = r_addr[INDEX_W+OFFSET_W+1:OFFSET_W+2];
    wire [INDEX_W-1:0] array_read_index =
        (state == S_IDLE) ? live_index : saved_index;
    wire [LINE_WORDS*32-1:0] way0_line = data0[array_read_index];
    wire [LINE_WORDS*32-1:0] way1_line = data1[array_read_index];
    wire [LINE_WORDS*32-1:0] live_line = live_hit1 ? way1_line : way0_line;
    wire [31:0] live_word = live_line[live_word_off*32 +: 32];
    wire live_victim = !valid0[live_index] ? 1'b0 :
                       (!valid1[live_index] ? 1'b1 : lru[live_index]);
    wire live_victim_dirty = live_victim ? dirty1[live_index] : dirty0[live_index];
    wire [TAG_W-1:0] live_victim_tag = live_victim ? tag1[live_index] : tag0[live_index];
    wire [LINE_WORDS*32-1:0] live_victim_line =
        live_victim ? way1_line : way0_line;

    wire [OFFSET_W-1:0] saved_word_off = r_addr[OFFSET_W+1:2];
    wire [TAG_W-1:0] saved_tag = r_addr[31:INDEX_W+OFFSET_W+2];
    wire [LINE_WORDS*32-1:0] saved_line =
        victim ? way1_line : way0_line;
    wire [31:0] saved_word = saved_line[saved_word_off*32 +: 32];

    assign req_ready = (state == S_IDLE);

    always @(*) begin
        rsp_valid = 1'b0;
        rsp_rdata = 32'b0;
        if (state == S_IDLE && req_valid && live_hit) begin
            rsp_valid = 1'b1;
            rsp_rdata = live_word;
        end else if (state == S_REPLAY) begin
            rsp_valid = 1'b1;
            rsp_rdata = saved_word;
        end
    end

    function [LINE_WORDS*32-1:0] merge_line;
        input [LINE_WORDS*32-1:0] old_line;
        input [OFFSET_W-1:0] off;
        input [31:0] wd;
        input [3:0] st;
        reg [LINE_WORDS*32-1:0] result;
        begin
            result = old_line;
            if(st[0]) result[off*32 + 0 +: 8] = wd[7:0];
            if(st[1]) result[off*32 + 8 +: 8] = wd[15:8];
            if(st[2]) result[off*32 +16 +: 8] = wd[23:16];
            if(st[3]) result[off*32 +24 +: 8] = wd[31:24];
            merge_line = result;
        end
    endfunction

    // Cache payload write port. All cases are mutually exclusive because they
    // are selected by the controller state, so each array has one write port.
    always @(posedge clk) begin
        if (state == S_IDLE && req_valid && live_hit && req_write) begin
            if (live_hit1)
                data1[live_index] <= merge_line(way1_line,
                                                live_word_off,
                                                req_wdata, req_wstrb);
            else
                data0[live_index] <= merge_line(way0_line,
                                                live_word_off,
                                                req_wdata, req_wstrb);
        end else if (state == S_REFILL && mem_rsp_valid) begin
            if (victim) begin
                data1[saved_index] <= mem_rsp_rline;
                tag1[saved_index] <= saved_tag;
            end else begin
                data0[saved_index] <= mem_rsp_rline;
                tag0[saved_index] <= saved_tag;
            end
        end else if (state == S_REPLAY && r_write) begin
            if (victim)
                data1[saved_index] <= merge_line(way1_line,
                                                 saved_word_off,
                                                 r_wdata, r_wstrb);
            else
                data0[saved_index] <= merge_line(way0_line,
                                                 saved_word_off,
                                                 r_wdata, r_wstrb);
        end
    end

    always @(posedge clk or negedge rst_n) begin
        if(!rst_n) begin
            state <= S_IDLE;
            mem_req_valid <= 1'b0;
            mem_req_write <= 1'b0;
            mem_req_addr <= 32'b0;
            mem_req_wline <= {(LINE_WORDS*32){1'b0}};
            r_write <= 1'b0;
            r_addr <= 32'b0;
            r_wdata <= 32'b0;
            r_wstrb <= 4'b0;
            victim <= 1'b0;
            for(i=0;i<SETS;i=i+1) begin
                valid0[i] <= 1'b0;
                valid1[i] <= 1'b0;
                dirty0[i] <= 1'b0;
                dirty1[i] <= 1'b0;
                lru[i] <= 1'b0;
            end
        end else begin
            case(state)
                S_IDLE: begin
                    mem_req_valid <= 1'b0;
                    if(req_valid) begin
                        if(live_hit) begin
                            if(req_write) begin
                                if(live_hit1)
                                    dirty1[live_index] <= 1'b1;
                                else
                                    dirty0[live_index] <= 1'b1;
                            end
                            lru[live_index] <= live_hit0;
                        end else begin
                            r_write <= req_write;
                            r_addr <= req_addr;
                            r_wdata <= req_wdata;
                            r_wstrb <= req_wstrb;
                            victim <= live_victim;
                            mem_req_valid <= 1'b1;
                            mem_req_write <= live_victim_dirty;
                            mem_req_addr <= live_victim_dirty ?
                                {live_victim_tag, live_index, {(OFFSET_W+2){1'b0}}} :
                                {req_addr[31:OFFSET_W+2], {(OFFSET_W+2){1'b0}}};
                            mem_req_wline <= live_victim_line;
                            state <= live_victim_dirty ? S_WB : S_REFILL;
                        end
                    end
                end
                S_WB: begin
                    if(mem_req_valid && mem_req_ready) begin
                        mem_req_addr <= {r_addr[31:OFFSET_W+2], {(OFFSET_W+2){1'b0}}};
                        mem_req_write <= 1'b0;
                        state <= S_REFILL;
                    end
                end
                S_REFILL: begin
                    if(mem_req_valid && mem_req_ready)
                        mem_req_valid <= 1'b0;
                    if(mem_rsp_valid) begin
                        if(!victim) begin
                            valid0[saved_index] <= 1'b1;
                            dirty0[saved_index] <= 1'b0;
                        end else begin
                            valid1[saved_index] <= 1'b1;
                            dirty1[saved_index] <= 1'b0;
                        end
                        state <= S_REPLAY;
                    end
                end
                S_REPLAY: begin
                    if(r_write) begin
                        if(victim)
                            dirty1[saved_index] <= 1'b1;
                        else
                            dirty0[saved_index] <= 1'b1;
                    end
                    lru[saved_index] <= !victim;
                    state <= S_IDLE;
                end
                default: state <= S_IDLE;
            endcase
        end
    end
endmodule
