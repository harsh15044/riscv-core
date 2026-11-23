`default_nettype none

module soc_top #(
    parameter integer XLEN = 32,
    parameter integer PIPELINED = 0,
    parameter integer M_EXT = 0,
    parameter [XLEN-1:0] IMEM_BASE = 0,
    parameter [XLEN-1:0] DMEM_BASE = 'h10000,
    parameter [XLEN-1:0] MMIO_BASE = 'h10000000,
    parameter [XLEN-1:0] RESET_PC = IMEM_BASE,
    parameter integer IMEM_BYTES = 16384,
    parameter integer DMEM_BYTES = 16384,
    parameter IMEM_INIT = "",
    parameter DMEM_INIT = "",
    parameter integer CLK_FREQ = 50000000,
    parameter integer BAUD = 115200,
    parameter integer LOADER_EN = 0
) (
    input  wire        clk,
    input  wire        rst,
    input  wire [3:0]  switches,
    output wire [3:0]  leds,
    output wire        uart_tx,
    output wire        uart_busy,
    output wire        completed,
    output wire [1:0]  completion_reason,
    output wire [31:0] completion_status,
    output wire        illegal_seen,
    output wire        access_error,
    input  wire        loader_active,
    input  wire        loader_we,
    input  wire [XLEN-1:0] loader_addr,
    input  wire [7:0]  loader_data,
    output wire        loader_accept
);

    localparam integer B = XLEN / 8;
    wire loading = (LOADER_EN != 0) && loader_active;
    wire app_rst = rst || loading;
    localparam [XLEN-1:0] TOHOST_ADDR = MMIO_BASE + 'h10;

    //addresses and sizes use one extra bit so no range check can wrap around.
    localparam [31:0] IMEM_BYTES32 = IMEM_BYTES + 32'd0;
    localparam [31:0] DMEM_BYTES32 = DMEM_BYTES + 32'd0;
    localparam [XLEN:0] IMEM_SIZE = {{(XLEN-31){1'b0}}, IMEM_BYTES32};
    localparam [XLEN:0] DMEM_SIZE = {{(XLEN-31){1'b0}}, DMEM_BYTES32};
    localparam [XLEN:0] MMIO_SIZE = {{(XLEN-6){1'b0}}, 7'd64};
    localparam [XLEN:0] IMEM_START = {1'b0, IMEM_BASE};
    localparam [XLEN:0] DMEM_START = {1'b0, DMEM_BASE};
    localparam [XLEN:0] MMIO_START = {1'b0, MMIO_BASE};
    localparam [XLEN:0] IMEM_END = IMEM_START + IMEM_SIZE;
    localparam [XLEN:0] DMEM_END = DMEM_START + DMEM_SIZE;
    localparam [XLEN:0] MMIO_END = MMIO_START + MMIO_SIZE;
    localparam [XLEN:0] LIMIT = {1'b1, {XLEN{1'b0}}};

    //an invalid memory map stops elaboration: the module named below does not exist.
    localparam BAD_MAP = ((XLEN != 32) && (XLEN != 64)) ||
        ((PIPELINED != 0) && (PIPELINED != 1)) || ((M_EXT != 0) && (M_EXT != 1)) ||
        ((LOADER_EN != 0) && (LOADER_EN != 1)) ||
        (IMEM_BYTES <= 0) || (IMEM_BYTES % 4 != 0) || (DMEM_BYTES <= 0) || (DMEM_BYTES % B != 0) ||
        (IMEM_BASE[1:0] != 2'b00) || (DMEM_BASE[1:0] != 2'b00) ||
        ((XLEN == 64) && DMEM_BASE[2]) || (MMIO_BASE[5:0] != 6'd0) || (RESET_PC[1:0] != 2'b00) ||
        ({1'b0, RESET_PC} < IMEM_START) || ({1'b0, RESET_PC} >= IMEM_END) ||
        (IMEM_END > LIMIT) || (DMEM_END > LIMIT) || (MMIO_END > LIMIT) ||
        ((IMEM_START < DMEM_END) && (DMEM_START < IMEM_END)) ||
        ((IMEM_START < MMIO_END) && (MMIO_START < IMEM_END)) ||
        ((DMEM_START < MMIO_END) && (MMIO_START < DMEM_END));
    generate
        if (BAD_MAP) begin : invalid_memory_map
            soc_top_invalid_memory_map_parameters stop();
        end
    endgenerate

    wire [XLEN-1:0] imem_addr, dmem_addr, dmem_wdata, ram_rdata, mmio_rdata;
    wire [31:0] imem_instr;
    wire dmem_valid, dmem_write, mmio_ok, completion_pending;
    wire [1:0] dmem_size;
    wire [B-1:0] dmem_wmask;
    reg aligned;

    //offset from each region's start; an address below the start wraps to a huge offset.
    wire [XLEN:0] fetch_offset = {1'b0, imem_addr} - IMEM_START;
    wire [XLEN:0] ram_offset = {1'b0, dmem_addr} - DMEM_START;
    wire [XLEN:0] io_offset = {1'b0, dmem_addr} - MMIO_START;

    //data transfers must be naturally aligned and fit in one bus word.
    always @(*) begin
        case (dmem_size)
            2'd0: aligned = 1'b1;
            2'd1: aligned = (dmem_addr[0] == 1'b0);
            2'd2: aligned = (dmem_addr[1:0] == 2'b00);
            default: aligned = (XLEN == 64) && (dmem_addr[2:0] == 3'b000);
        endcase
    end

    //region sizes are whole aligned units, so an aligned access that starts inside ends inside.
    wire imem_access_ok = (fetch_offset < IMEM_SIZE) && (imem_addr[1:0] == 2'b00);
    wire ram_hit = aligned && (ram_offset < DMEM_SIZE);
    wire mmio_hit = (io_offset < MMIO_SIZE);
    wire dmem_access_ok = ram_hit || (mmio_hit && mmio_ok);
    wire [XLEN-1:0] dmem_rdata = ram_hit ? ram_rdata :
                                 (mmio_hit && mmio_ok) ? mmio_rdata : {XLEN{1'b0}};
    wire unused_core = &{1'b0, completion_pending};

    wire [XLEN:0] load_ioffset = {1'b0, loader_addr} - IMEM_START;
    wire [XLEN:0] load_doffset = {1'b0, loader_addr} - DMEM_START;
    wire load_ihit = loading && (load_ioffset < IMEM_SIZE);
    wire load_dhit = loading && (load_doffset < DMEM_SIZE);
    assign loader_accept = loader_we && (load_ihit || load_dhit);
    wire [2:0] load_lane = (XLEN == 64) ? loader_addr[2:0] : {1'b0, loader_addr[1:0]};
    wire [B-1:0] load_mask = {{(B-1){1'b0}}, 1'b1} << load_lane;
    wire [XLEN-1:0] load_word = {{(XLEN-8){1'b0}}, loader_data} << {load_lane, 3'b000};

    /* verilator lint_off PINMISSING */
    //the instruction record is for simulation; testbenches read it inside the core.
    generate
        if (PIPELINED != 0) begin : gen_pipe
            core_pipe #(.XLEN(XLEN), .M_EXT(M_EXT), .RESET_PC(RESET_PC), .TOHOST_ADDR(TOHOST_ADDR)) cpu (
                .clk(clk), .rst(app_rst), .imem_addr(imem_addr), .imem_instr(imem_instr),
                .imem_access_ok(imem_access_ok), .dmem_valid(dmem_valid), .dmem_write(dmem_write),
                .dmem_addr(dmem_addr), .dmem_size(dmem_size), .dmem_wdata(dmem_wdata),
                .dmem_wmask(dmem_wmask), .dmem_rdata(dmem_rdata), .dmem_access_ok(dmem_access_ok),
                .completion_pending(completion_pending), .completed(completed),
                .completion_reason(completion_reason), .completion_status(completion_status),
                .illegal_seen(illegal_seen), .access_error(access_error)
            );
        end else begin : gen_single
            core_single #(.XLEN(XLEN), .M_EXT(M_EXT), .RESET_PC(RESET_PC), .TOHOST_ADDR(TOHOST_ADDR)) cpu (
                .clk(clk), .rst(app_rst), .imem_addr(imem_addr), .imem_instr(imem_instr),
                .imem_access_ok(imem_access_ok), .dmem_valid(dmem_valid), .dmem_write(dmem_write),
                .dmem_addr(dmem_addr), .dmem_size(dmem_size), .dmem_wdata(dmem_wdata),
                .dmem_wmask(dmem_wmask), .dmem_rdata(dmem_rdata), .dmem_access_ok(dmem_access_ok),
                .completion_pending(completion_pending), .completed(completed),
                .completion_reason(completion_reason), .completion_status(completion_status),
                .illegal_seen(illegal_seen), .access_error(access_error)
            );
        end
    endgenerate
    /* verilator lint_on PINMISSING */

    imem #(.XLEN(XLEN), .BASE_ADDR(IMEM_BASE), .DEPTH(IMEM_BYTES / 4), .INIT(IMEM_INIT),
           .LOADER_EN(LOADER_EN)) instruction_mem (
        .addr(imem_addr), .instr(imem_instr), .clk(clk), .loader_we(loader_we && load_ihit),
        .loader_addr(loader_addr), .loader_data(loader_data)
    );

    dmem #(.XLEN(XLEN), .BASE_ADDR(DMEM_BASE), .DEPTH(DMEM_BYTES / B), .INIT(DMEM_INIT)) data_mem (
        .clk(clk), .addr(loading ? loader_addr : dmem_addr),
        .we(loading ? (loader_we && load_dhit) : (dmem_valid && dmem_write && ram_hit)),
        .wdata(loading ? load_word : dmem_wdata), .wmask(loading ? load_mask : dmem_wmask),
        .rdata(ram_rdata)
    );

    //MMIO_BASE is 64-byte aligned, so the low six address bits are the offset in the window.
    mmio #(.XLEN(XLEN), .CLK_FREQ(CLK_FREQ), .BAUD(BAUD)) io (
        .clk(clk), .rst(app_rst), .valid(dmem_valid && mmio_hit && !loading), .write(dmem_write),
        .offset(dmem_addr[5:0]), .size(dmem_size), .wdata(dmem_wdata),
        .access_ok(mmio_ok), .rdata(mmio_rdata), .switches_in(switches), .leds(leds),
        .uart_tx(uart_tx), .uart_busy(uart_busy)
    );

endmodule
