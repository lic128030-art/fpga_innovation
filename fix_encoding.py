# -*- coding: utf-8 -*-
# Patch Verilog sources while preserving gb2312 encoding.
import sys

def patch(path, pairs):
    with open(path, encoding='gb2312') as f:
        s = f.read()
    for old, new in pairs:
        if old not in s:
            print('WARNING: anchor not found in %s: %r' % (path, old))
        s = s.replace(old, new)
    with open(path, 'w', encoding='gb2312') as f:
        f.write(s)
    print('patched', path)

top = 'project_1.srcs/sources_1/new/rv32i_cpu_top.v'
patch(top, [
    ('.pc_next(pc_current),',
     '.pc_next(pc_next),\n.pc(pc_current),'),
    ('assign alu_rs1_data =',
     'wire [31:0] alu_rs1_data;\nwire [31:0] alu_rs2_data;\n\nassign alu_rs1_data ='),
])

tb = 'project_1.srcs/sim_1/new/cpu_tb.v'
patch(tb, [
    ("check_reg(4, 5'd7, 32'd1);", "check_reg(4, 5'd7, 32'd0);"),
    ('// slti x7,x0,-1 = 1', '// slti x7,x0,-1 = 0'),
])
