// Direct-mapped BTB with a 2-bit dynamic direction predictor.
// JAL/JALR entries are trained strongly taken; conditional branches use the
// conventional saturating state machine (00 strongly NT .. 11 strongly T).
module branch_0 #(
    parameter ENTRIES = 128,
    parameter INDEX_W = 7
) (
    input  wire        clk,
    input  wire        rst_n,
    input  wire [31:0] fetch_pc,
    output wire        predict_taken,
    output wire [31:0] predict_target,
    input  wire        update_valid,
    input  wire [31:0] update_pc,
    input  wire        update_taken,
    input  wire [31:0] update_target,
    input  wire        update_unconditional
);
    localparam TAG_W = 32 - INDEX_W - 2;
    reg                  valid [0:ENTRIES-1];
    (* ram_style = "distributed" *)
    reg [TAG_W-1:0]      tag   [0:ENTRIES-1];
    (* ram_style = "distributed" *)
    reg [31:0]           target[0:ENTRIES-1];
    (* ram_style = "distributed" *)
    reg [1:0]            counter[0:ENTRIES-1];
    integer i;

    wire [INDEX_W-1:0] fetch_index = fetch_pc[INDEX_W+1:2];
    wire [TAG_W-1:0] fetch_tag = fetch_pc[31:INDEX_W+2];
    wire hit = valid[fetch_index] && (tag[fetch_index] == fetch_tag);
    assign predict_taken  = hit && counter[fetch_index][1];
    assign predict_target = target[fetch_index];

    wire [INDEX_W-1:0] update_index = update_pc[INDEX_W+1:2];
    wire [TAG_W-1:0] update_tag = update_pc[31:INDEX_W+2];
    wire update_hit = valid[update_index] &&
                      (tag[update_index] == update_tag);

    // Only the valid bits require reset. Payload arrays are intentionally
    // written by a reset-free process so they infer distributed RAM.
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            for (i = 0; i < ENTRIES; i = i + 1)
                valid[i] <= 1'b0;
        end else if (update_valid && !update_hit &&
                     (update_taken || update_unconditional)) begin
            valid[update_index] <= 1'b1;
        end
    end

    always @(posedge clk) begin
        if (update_valid) begin
            if (update_hit) begin
                target[update_index] <= update_target;
                if (update_unconditional)
                    counter[update_index] <= 2'b11;
                else if (update_taken) begin
                    if (counter[update_index] != 2'b11)
                        counter[update_index] <= counter[update_index] + 1'b1;
                end else begin
                    if (counter[update_index] != 2'b00)
                        counter[update_index] <= counter[update_index] - 1'b1;
                end
            end else if (update_taken || update_unconditional) begin
                // A branch that missed and resolved not-taken already follows
                // the sequential fetch path, so it need not evict a useful BTB
                // entry. Allocate only targets that have actually been taken.
                tag[update_index]    <= update_tag;
                target[update_index] <= update_target;
                counter[update_index] <= update_unconditional ? 2'b11 : 2'b10;
            end
        end
    end
endmodule
