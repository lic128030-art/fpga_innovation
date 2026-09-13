# RV32 RISC-V CPU

本工程面向全国大学生嵌入式芯片与系统设计竞赛 2026 紫光同创方向，当前在
Vivado/XC7Z015 环境中进行功能验证。处理器采用五级流水线，支持 RV32I 基础整数
指令集，并在此基础上加入乘法指令子集、动态分支预测、机器模式异常/中断以及两路
组相联指令和数据缓存。

## 总体架构

```text
                         +----------------------+
                         | 128-entry BTB + 2-bit|
                         | direction predictor  |
                         +----------+-----------+
                                    |
                                    v
+-----------+    +----+    +----+    +----+    +-----+    +----+
| I-Cache   |--->| IF |--->| ID |--->| EX |--->| MEM |--->| WB |
| 2-way/2KB |    +----+    +----+    +----+    +-----+    +----+
+-----+-----+                         |           |
      |                               |           v
      v                               |     +-----------+
+-----------+                         |     | D-Cache   |
| I-memory  |                         |     | 2-way/2KB |
| adapter   |                         |     +-----+-----+
+-----------+                         |           |
                                      v           v
                              +-----------+ +-----------+
                              | CSR/Trap  | | D-memory  |
                              | controller| | adapter   |
                              +-----------+ +-----------+
```

流水线由 IF、ID、EX、MEM、WB 五级组成：

- **IF（取指）**：维护 PC，通过 I-Cache 取得指令，并根据 BTB 预测结果选择下一 PC。
- **ID（译码）**：完成指令译码、立即数生成和寄存器堆读取。
- **EX（执行）**：执行整数运算、乘法、地址计算、分支比较和跳转目标计算。
- **MEM（访存）**：通过 D-Cache 完成加载和存储；MMIO 地址直接旁路缓存。
- **WB（写回）**：把 ALU、Load、CSR 或 `PC+4` 结果写回寄存器堆。

## 流水线冲突处理

- EX/MEM 和 MEM/WB 到 EX 的数据前递。
- WB 到 ID 的寄存器堆旁路。
- 对真实使用源寄存器的 load-use 相关插入一个气泡。
- Cache miss、脏行回写和整行填充期间冻结流水线。
- 分支预测错误、异常和 `MRET` 会重定向 PC，并清除错误路径指令。
- `x0` 始终保持为零。

## 分支预测

当前分支预测器位于 `branch_0.v`：

- 128 项直接映射 BTB。
- 每项包含目标地址、Tag 和 2 位饱和方向计数器。
- JAL/JALR 按强跳转状态训练。
- 未命中且实际不跳转的条件分支不分配 BTB 表项，以降低表项污染。
- 分支在 EX 级解析，只有预测错误时才冲刷流水线。

## Cache 与存储系统

顶层 `rv32i_cpu_top.v` 已实际例化独立的 I-Cache 和 D-Cache：

| 项目 | I-Cache | D-Cache |
|---|---:|---:|
| 容量 | 2 KB | 2 KB |
| 组数 | 64 | 64 |
| 相联度 | 2 路 | 2 路 |
| Cache line | 16 B | 16 B |
| 写策略 | 只读 | Write-back、write-allocate |
| 替换策略 | LRU | LRU |

Cache 命中采用无额外停顿的数据通路；未命中时通过 128 位整行接口完成填充，D-Cache
在替换脏行前先执行整行写回。`cache_mem_adapter.v` 当前提供仿真和片内存储后端，后续
可替换为连接紫光同创 FPGA 外部存储控制器的 AXI/AHB burst 适配器。

## CSR、异常与中断

`csr_file_0.v` 实现机器模式控制与状态寄存器，包括：

- `mstatus`、`mie`、`mtvec`、`mscratch`
- `mepc`、`mcause`、`mtval`、`mip`
- `mcycle`、`minstret`
- 分支、预测失败和 load-use stall 性能计数器

当前支持 CSR 读改写指令、`ECALL`、`EBREAK`、`MRET`，以及非法指令、取指地址未
对齐、Load/Store 地址未对齐异常。顶层提供机器软件、机器定时器和机器外部中断输入。

## MMIO 地址

当前仿真环境使用以下地址：

| 地址 | 操作 | 功能 |
|---|---|---|
| `0x1000_0000` | 读 | 读取周期计数器 |
| `0x1000_0004` | 写 | 输出一个字符 |
| `0x1000_0008` | 写 | 通知 testbench 程序结束 |

这些地址绕过 D-Cache。它们是软件验证接口，不等同于最终开发板 UART/GPIO 控制器。

## 主要源文件

| 文件 | 功能 |
|---|---|
| `rv32i_cpu_top.v` | CPU 顶层、流水线寄存器、冲突控制和 Cache 例化 |
| `if_stage.v` | 取指级与 I-Cache 请求接口 |
| `id_stage.v` | 指令译码和控制信号生成 |
| `imm_gen.v` | 立即数生成 |
| `ex_stage.v` | ALU、乘法、分支和跳转执行 |
| `mem_stage.v` | D-Cache 请求、Load 数据扩展和 MMIO |
| `wb_stage.v` | 写回数据选择 |
| `reg_file.v` | 32 个整数寄存器 |
| `branch_0.v` | 动态分支预测器和 BTB |
| `csr_file_0.v` | CSR、异常、中断和性能计数器 |
| `cache_0.v` | 参数化两路组相联 Cache |
| `cache_mem_adapter.v` | 整条 Cache line 存储后端适配器 |
| `cpu_tb.v` | 指令、流水线、CSR、中断、Cache 和 CoreMark 联合测试 |

目录中还保留了一些早期版本文件，例如 `branch_predictor.v`、`csr_file.v` 和
`cache_2way.v`。当前增强设计使用带 `_0` 后缀的对应模块，工程源文件状态可通过
`refresh_sources.tcl` 刷新。

## 验证结果

现有 `cpu_tb` 的 101--131 项定向测试已全部通过，覆盖：

- RV32I 算术、移位、比较和 `x0` 行为
- RAW 前递和 load-use 冲突
- 字节、半字和字的 Load/Store
- 分支、JAL、JALR、LUI 和 AUIPC
- CSR、ECALL、MRET、非法指令和机器定时器中断
- BTB 训练和性能计数器
- Cache 命中、整行填充、两路冲突及脏行写回

CoreMark 快速仿真结果（10 次迭代）：

| 指标 | 结果 |
|---|---:|
| CoreMark 计时周期 | 3,247,881 |
| CoreMark/MHz | **3.078931** |
| 退休指令 | 2,905,553 |
| 分支预测失败 | 48,327 |
| I-Cache stall 周期 | 58,311 |
| D-Cache stall 周期 | 10,567 |

CoreMark 的各项 CRC 均正确。10 次迭代仅用于快速 RTL 验证，尚不满足竞赛要求的
“运行时间不低于 10 秒”。正式成绩应在 FPGA 上使用足够大的迭代次数重新测量。

## Vivado 仿真

1. 打开 `project_1.xpr`。
2. 将 `cpu_tb` 设置为 Simulation Top。
3. 重新启动 Behavioral Simulation。
4. 执行 `Run All`。

成功时控制台末尾应出现：

```text
STRESS TEST PASSED: 0 failures
COREMARK FINISHED
ALL TESTS AND COREMARK COMPLETED: 0 failures
```

## 后续工作

- 使用严格的 `-march=rv32i` 配置运行 RISC-V 合规测试和 CoreMark。
- 接入适用于目标紫光同创 FPGA 平台的时钟、复位和 AXI/AHB burst 总线。
- 综合并记录 LUT、FF、BRAM、DSP、WNS 和最高工作频率。
- 在 FPGA 上运行不少于 10 秒的 CoreMark，计算 CoreMark/MHz 和 CoreMark/LUT。
- 使用 ILA 分析 CoreMark 热点中的流水线效率、Cache miss 和分支预测行为。
- 根据实际资源与命中率调整 I/D Cache 容量和 Cache line 大小。

