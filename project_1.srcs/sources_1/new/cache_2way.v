// Blocking, write-back, write-allocate, two-way set-associative cache.
// One request may be outstanding. The line-side interface transfers a whole
// line per transaction, which maps directly to an AXI burst adapter.
module cache_2way #(
    parameter SETS = 64,
    parameter INDEX_W = 6,
    parameter LINE_WORDS = 4,
    parameter OFFSET_W = 2
) (
    input  wire clk, input wire rst_n,
    input  wire req_valid, output wire req_ready,
    input  wire req_write, input wire [31:0] req_addr,
    input  wire [31:0] req_wdata, input wire [3:0] req_wstrb,
    output reg  rsp_valid, output reg [31:0] rsp_rdata,
    output reg  mem_req_valid, input wire mem_req_ready,
    output reg  mem_req_write, output reg [31:0] mem_req_addr,
    output reg  [LINE_WORDS*32-1:0] mem_req_wline,
    input  wire mem_rsp_valid,
    input  wire [LINE_WORDS*32-1:0] mem_rsp_rline
);
    localparam TAG_W = 32 - INDEX_W - OFFSET_W - 2;
    localparam S_IDLE=3'd0, S_LOOKUP=3'd1, S_WB=3'd2,
               S_REFILL=3'd3, S_REPLAY=3'd4;
    reg [2:0] state;
    reg valid0[0:SETS-1], valid1[0:SETS-1];
    reg dirty0[0:SETS-1], dirty1[0:SETS-1];
    reg lru[0:SETS-1];
    reg [TAG_W-1:0] tag0[0:SETS-1], tag1[0:SETS-1];
    reg [LINE_WORDS*32-1:0] data0[0:SETS-1], data1[0:SETS-1];
    reg r_write; reg [31:0] r_addr, r_wdata; reg [3:0] r_wstrb;
    reg victim;
    integer i;

    wire [INDEX_W-1:0] index = r_addr[INDEX_W+OFFSET_W+1:OFFSET_W+2];
    wire [OFFSET_W-1:0] word_off = r_addr[OFFSET_W+1:2];
    wire [TAG_W-1:0] addr_tag = r_addr[31:INDEX_W+OFFSET_W+2];
    wire hit0 = valid0[index] && tag0[index] == addr_tag;
    wire hit1 = valid1[index] && tag1[index] == addr_tag;
    wire hit = hit0 || hit1;
    wire [LINE_WORDS*32-1:0] hit_line = hit1 ? data1[index] : data0[index];
    wire [31:0] hit_word = hit_line[word_off*32 +: 32];
    wire choose_victim = !valid0[index] ? 1'b0 : (!valid1[index] ? 1'b1 : lru[index]);
    wire victim_dirty = choose_victim ? dirty1[index] : dirty0[index];
    wire [TAG_W-1:0] victim_tag = choose_victim ? tag1[index] : tag0[index];
    wire [LINE_WORDS*32-1:0] victim_line = choose_victim ? data1[index] : data0[index];
    assign req_ready = (state == S_IDLE);

    task merge_word;
        input way; input [INDEX_W-1:0] setno; input [OFFSET_W-1:0] off;
        input [31:0] wd; input [3:0] st;
        begin
            if (!way) begin
                if(st[0]) data0[setno][off*32 + 0 +: 8] <= wd[7:0];
                if(st[1]) data0[setno][off*32 + 8 +: 8] <= wd[15:8];
                if(st[2]) data0[setno][off*32 +16 +: 8] <= wd[23:16];
                if(st[3]) data0[setno][off*32 +24 +: 8] <= wd[31:24];
                dirty0[setno] <= 1'b1;
            end else begin
                if(st[0]) data1[setno][off*32 + 0 +: 8] <= wd[7:0];
                if(st[1]) data1[setno][off*32 + 8 +: 8] <= wd[15:8];
                if(st[2]) data1[setno][off*32 +16 +: 8] <= wd[23:16];
                if(st[3]) data1[setno][off*32 +24 +: 8] <= wd[31:24];
                dirty1[setno] <= 1'b1;
            end
        end
    endtask

    always @(posedge clk or negedge rst_n) begin
        if(!rst_n) begin
            state<=S_IDLE; rsp_valid<=0; mem_req_valid<=0;
            for(i=0;i<SETS;i=i+1) begin
                valid0[i]<=0; valid1[i]<=0; dirty0[i]<=0; dirty1[i]<=0; lru[i]<=0;
            end
        end else begin
            rsp_valid <= 1'b0;
            case(state)
              S_IDLE: if(req_valid) begin
                  r_write<=req_write; r_addr<=req_addr; r_wdata<=req_wdata;
                  r_wstrb<=req_wstrb; state<=S_LOOKUP;
              end
              S_LOOKUP, S_REPLAY: if(hit) begin
                  if(r_write) merge_word(hit1,index,word_off,r_wdata,r_wstrb);
                  else rsp_rdata <= hit_word;
                  lru[index] <= hit0; rsp_valid<=1'b1; state<=S_IDLE;
              end else begin
                  victim<=choose_victim;
                  mem_req_addr <= victim_dirty ?
                    {victim_tag,index,{(OFFSET_W+2){1'b0}}} :
                    {r_addr[31:OFFSET_W+2],{(OFFSET_W+2){1'b0}}};
                  mem_req_write<=victim_dirty; mem_req_wline<=victim_line;
                  mem_req_valid<=1'b1; state<=victim_dirty ? S_WB : S_REFILL;
              end
              S_WB: if(mem_req_valid && mem_req_ready) begin
                  mem_req_addr<={r_addr[31:OFFSET_W+2],{(OFFSET_W+2){1'b0}}};
                  mem_req_write<=1'b0; state<=S_REFILL;
              end
              S_REFILL: begin
                  if(mem_req_valid && mem_req_ready) mem_req_valid<=1'b0;
                  if(mem_rsp_valid) begin
                      if(!victim) begin data0[index]<=mem_rsp_rline; tag0[index]<=addr_tag;
                        valid0[index]<=1; dirty0[index]<=0; end
                      else begin data1[index]<=mem_rsp_rline; tag1[index]<=addr_tag;
                        valid1[index]<=1; dirty1[index]<=0; end
                      state<=S_REPLAY;
                  end
              end
              default: state<=S_IDLE;
            endcase
        end
    end
endmodule
