# -*- coding: utf-8 -*-
# Patch Verilog sources while preserving gb2312 encoding.
import sys

def read_gb(path):
    with open(path, 'rb') as f:
        return f.read().decode('gb2312')

def write_gb(path, text):
    with open(path, 'wb') as f:
        f.write(text.encode('gb2312'))

def patch(path, pairs):
    s = read_gb(path)
    for old, new in pairs:
        if old not in s:
            print('WARNING: anchor not found in %s: %r' % (path, old[:70]))
        else:
            s = s.replace(old, new, 1)
    write_gb(path, s)
    print('patched', path)

SRC = 'project_1.srcs/sources_1/new/'
SIM = 'project_1.srcs/sim_1/new/'

# --- if_stage.v : instruction memory 4KB -> 128KB ---
patch(SRC + 'if_stage.v', [
    ('reg [31:0] instr_mem [0:1023];//4kb\nassign instruction = instr_mem[pc_reg[11:2]];',
     'reg [31:0] instr_mem [0:32767];//128KB\nassign instruction = instr_mem[pc_reg[16:2]];'),
])

# --- rv32i_cpu_top.v : add MMIO ports to module header ---
patch(SRC + 'rv32i_cpu_top.v', [
    ('module rv32i_cpu_top\n(\n input   clk,\n input   rst_n\n );',
     'module rv32i_cpu_top\n(\n input   clk,\n input   rst_n,\n input   [31:0] mmio_timer,\n output  [7:0]  mmio_char,\n output         mmio_char_valid,\n output         mmio_exit_valid\n );'),
    ('    .store_data(StoreData_ex_mem),\n\n    .mem_data(mem_data)\n);',
     '    .store_data(StoreData_ex_mem),\n    .mmio_timer(mmio_timer),\n\n    .mem_data(mem_data),\n    .mmio_char(mmio_char),\n    .mmio_char_valid(mmio_char_valid),\n    .mmio_exit_valid(mmio_exit_valid)\n);'),
])

# --- cpu_tb.v : add MMIO signal declarations + DUT wiring + larger clear_mem ---
patch(SIM + 'cpu_tb.v', [
    ('reg clk;\nreg rst_n;',
     'reg clk;\nreg rst_n;\nreg [31:0] mmio_timer = 32\'d0;\nwire [7:0] mmio_char;\nwire       mmio_char_valid;\nwire       mmio_exit_valid;'),
    ('rv32i_cpu_top rv32i_cpu_top_inst_0(\n    .clk  (clk),\n    .rst_n(rst_n)\n);',
     'rv32i_cpu_top rv32i_cpu_top_inst_0(\n    .clk  (clk),\n    .rst_n(rst_n),\n    .mmio_timer     (mmio_timer),\n    .mmio_char      (mmio_char),\n    .mmio_char_valid(mmio_char_valid),\n    .mmio_exit_valid(mmio_exit_valid)\n);'),
    ('for (i = 0; i < 1024; i = i + 1)',
     'for (i = 0; i < 32768; i = i + 1)'),
    ('for (i = 0; i < 4096; i = i + 1)',
     'for (i = 0; i < 65536; i = i + 1)'),
])

print('done')
