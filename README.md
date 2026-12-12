# RV32IM 五级流水线 CPU

本工程面向全国大学生嵌入式芯片与系统设计竞赛 2026 紫光同创方向。当前使用
Vivado 2023.1 和 XC7Z015 进行开发验证，综合顶层为 `cpu_sys_top`。处理器实现
RV32I 基础整数指令集，并加入整数乘法子集、动态分支预测、机器模式异常/中断、
两路组相联指令/数据 Cache，以及可直接在 FPGA 上展示的 CoreMark 固件和 UART 输出。

## 总体架构

```text
                                    +-----------------------+
                                    | 128-entry BTB         |
                                    | 2-bit dynamic counter |
                                    +-----------+-----------+
                                                |
                                                v
+----------+    +----+    +----+    +----+    +-----+    +----+
| I-Cache  |--->| IF |--->| ID |--->| EX |--->| MEM |--->| WB |
| 2-way    |    +----+    +----+    +----+    +-----+    +----+
+----+-----+                            |          |
     |                                  |          v
     v                                  |     +----------+
+----------+                            |     | D-Cache  |
| 64 KiB   |                            |     | 2-way    |
| I-BRAM   |                            |     +----+-----+
+----------+                            |          |
                                        v          v
                                  +----------+ +----------+
                                  | CSR/Trap | | 64 KiB  |
                                  | /IRQ     | | D-BRAM  |
                                  +----------+ +----------+

cpu_sys_top: 50 MHz cycle timer + 1 KiB UART FIFO + 115200-baud TX
```

流水线由 IF、ID、EX、MEM、WB 五级组成：

- **IF**：维护 PC，通过 I-Cache 取指，并使用 BTB 预测下一条 PC。
- **ID**：完成指令译码、立即数生成和寄存器堆读取。
- **EX**：执行整数/乘法运算、地址计算、分支比较和跳转目标计算。
- **MEM**：通过 D-Cache 完成加载和存储；MMIO访问旁路Cache。
- **WB**：将 ALU、Load、CSR 或 `PC+4` 结果写回寄存器堆。

## 指令集与流水线控制

- 支持 RV32I 基础整数指令。
- 支持 `MUL`、`MULH`、`MULHSU`、`MULHU`；不生成硬件除法指令。
- EX/MEM、MEM/WB 到 EX 的数据前递，以及 WB 到 ID 的寄存器旁路。
- 对真实使用源寄存器的 load-use 相关插入气泡。
- Cache miss、脏行回写和整行填充期间冻结流水线。
- 分支预测错误、异常和 `MRET` 重定向PC并清除错误路径指令。
- `x0`始终保持为零。

## 动态分支预测

`branch_0.v`实现：

- 128项直接映射BTB。
- 每项保存Tag、目标地址和2位饱和方向计数器。
- JAL/JALR按强跳转状态训练。
- 未命中且实际不跳转的条件分支不分配表项。
- 分支在EX级解析，仅在预测错误时冲刷流水线。

## Cache与片内存储

| 项目 | I-Cache | D-Cache |
|---|---:|---:|
| 容量 | 1 KiB | 512 B |
| 组数 | 32 | 16 |
| 相联度 | 2路 | 2路 |
| Cache line | 16 B | 16 B |
| 写策略 | 只读 | Write-back、write-allocate |
| 替换策略 | LRU | LRU |
| 后端BRAM | 64 KiB | 64 KiB |

`cache_mem_adapter.v`使用128位宽同步BRAM，一次访问完整Cache line。综合时通过
`imem.hex`和`dmem.hex`生成BRAM INIT属性，因此上电后不需要JTAG下载程序。
后续可将该后端替换为AXI/AHB burst主机，连接DDR控制器。

## CSR、异常与中断

`csr_file_0.v`实现以下机器模式功能：

- `mstatus`、`mie`、`mtvec`、`mscratch`、`mepc`、`mcause`、`mtval`、`mip`
- `mcycle`、`minstret`
- 控制流、预测失败和load-use stall性能计数器
- CSR读改写、`ECALL`、`EBREAK`、`MRET`
- 非法指令、取指/Load/Store地址未对齐异常
- 机器软件、定时器和外部中断

## MMIO映射

| 地址 | 操作 | 功能 |
|---|---|---|
| `0x1000_0000` | 读 | 读取32位周期计数器 |
| `0x1000_0004` | 写 | 输出一个UART字符 |
| `0x1000_0008` | 写 | 表示程序运行结束 |

这些地址均绕过D-Cache。

## FPGA展示顶层

`cpu_sys_top.v`对外只有以下端口：

| 端口 | 方向 | 当前XC7Z015管脚 | 说明 |
|---|---|---|---|
| `clk` | 输入 | L5 | 50 MHz系统时钟 |
| `rst_n` | 输入 | R4 | 低电平复位 |
| `uart_tx` | 输出 | H6 | 115200波特，8N1 |

顶层包含自由运行周期计数器和1 KiB UART发送FIFO。CPU产生报告的速度远高于物理
串口，FIFO用于保存完整报告，避免丢字符。复位释放后CPU自动运行预装的CoreMark：

1. 串口立即打印CPU、频率和迭代次数。
2. CoreMark在计时区间内连续执行2000次标准工作负载。
3. 约13秒后打印周期数、CRC和验证结论。

## CoreMark结果

最终固件使用CoreMark v1.0、2K performance参数、2000次迭代：

| 指标 | 结果 |
|---|---:|
| 时钟频率 | 50 MHz |
| 总周期数 | 667,549,810 |
| 精确运行时间 | 13.3509962 s |
| CoreMark/s | 149.802 |
| CoreMark/MHz | **2.99603** |
| 相对2.61基线提升 | **14.79%** |
| `crclist` | `0xe714` |
| `crcmatrix` | `0x1fd7` |
| `crcstate` | `0x8e3a` |
| `crcfinal` | `0x4983` |
| 正确性 | `Correct operation validated` |

串口标准输出中的`Total time (secs): 13`为整数截断值，因此其
`Iterations/Sec: 153`只是近似值。正式结果按硬件周期数计算：

```text
time = 667549810 / 50000000 = 13.3509962 s
CoreMark/s = 2000 / 13.3509962 = 149.802
CoreMark/MHz = 2000 * 1000000 / 667549810 = 2.99603
```

固定的`ticks / 50000000`已由GCC优化为`MULHU + SRLI`，没有硬件DIV指令。
变量除法由软件例程在CoreMark停止计时后执行，不影响跑分。

## 验证状态

`cpu_tb`的101--131项定向测试已全部通过，覆盖：

- RV32I算术、移位、比较和`x0`
- RAW前递和load-use冲突
- 字节、半字和字Load/Store
- 分支、JAL、JALR、LUI、AUIPC
- CSR、异常、返回和机器定时器中断
- BTB训练及性能计数器
- 两路Cache命中、填充、冲突替换和脏行回写

完整2000次RTL仿真约需要6.7亿CPU周期，适合在板上完成最终验证；进行快速RTL
回归时，可重新生成较小迭代次数的HEX镜像。

## 使用方法

1. 使用Vivado 2023.1打开`project_1.xpr`。
2. 确认Synthesis Top为`cpu_sys_top`，Simulation Top为`cpu_tb`。
3. Reset并重新运行Synthesis和Implementation。
4. 确认WNS不小于0，然后生成bitstream并下载。
5. 串口终端设置为115200、8数据位、1停止位、无校验、无流控。
6. 复位CPU，等待串口输出启动提示和最终CoreMark报告。

## 主要文件

| 文件 | 功能 |
|---|---|
| `cpu_sys_top.v` | FPGA展示顶层、周期计数器、UART FIFO和UART TX |
| `rv32i_cpu_top.v` | CPU顶层、流水线寄存器、冲突控制及Cache例化 |
| `if_stage.v` / `id_stage.v` / `ex_stage.v` | 取指、译码和执行级 |
| `mem_stage.v` / `wb_stage.v` | 访存和写回级 |
| `reg_file.v` / `imm_gen.v` | 寄存器堆和立即数生成 |
| `branch_0.v` | 128项动态BTB |
| `csr_file_0.v` | CSR、异常、中断和性能计数器 |
| `cache_0.v` | 参数化两路组相联Cache |
| `cache_mem_adapter.v` | 128位Cache-line BRAM后端及初始化 |
| `imem.hex` / `dmem.hex` | 2000次CoreMark的BRAM初始化镜像 |
| `cpu_tb.v` | 指令、流水线、CSR、中断、Cache和CoreMark联合测试 |
| `cpu.xdc` | 50 MHz时钟、复位和UART TX管脚约束 |

## 后续方向

- 移植到目标紫光同创FPGA并重新完成时序收敛。
- 用AXI/AHB burst接口连接DDR，释放更多BRAM给AI加速器。
- 集成GPIO、完整UART状态寄存器和应用模式选择按键。
- 使用ILA分析CoreMark热点中的流水线、Cache miss和分支预测行为。
- 完成严格RV32I合规测试，并分别报告基础指令集与乘法扩展配置。

爱发电主页（创作者认证，工具尚未开售）：https://afdian.com/a/fpgahandoff
