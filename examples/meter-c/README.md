# MeterSim · 万用表端 C 示例

用于 iPhone 万用表 0.2.0、0.3.0 和 [BLE v1](../../BLE-v1.md) 的联调。Windows 电脑充当低功耗蓝牙外设，iPhone 是中心设备。无需开发板、万用表或表笔。程序仅生成模拟读数，不能用于判断电路是否安全。

0.3.0 的「四表演示」可直接在手机使用。Windows 程序每个实例模拟一台表，单个蓝牙适配器上多开程序不能保证提供四个独立的 BLE 外设标识。真机四路联调需准备四个不同的外设。

## 第一次连接

1. 在 Windows 10/11 x64 电脑上[下载 MeterSim.exe](https://github.com/wangnanot/bluetooth-multimeter-ios/releases/download/metersim-v0.1.0/MeterSim.exe)，打开蓝牙，双击运行。无需安装编译器。建议使用 Windows 10 22H2 或 Windows 11。这个测试程序没有代码签名，也可以审阅源码后自行编译。
2. 输入 **1** 并回车。程序检查默认适配器，看到 `BLE YES    Peripheral YES` 和「广播已启动」后保持窗口打开。想一直看稳定的 12.500 V 可以改选 **4**。需要单独检查适配器可选 **3**。
3. 在 iPhone 上打开万用表 App，点测量页左上角的「演示」或「连接」，再点「搜索附近的万用表」。允许蓝牙权限，点电脑名称或「蓝牙万用表」。直接在 App 内搜索即可。请将 App 保持在前台。
4. 订阅成功后电脑显示订阅设备数和 `TX`。iPhone 应显示 **12.500 V、直流、自动 20 V、电量 86%**。选项 1 的前 4 帧保持稳定，此后读数会在 12.440 到 12.560 V 之间变化。选项 4 保持固定读数，仍每秒发送 2 帧。
5. 在 iPhone 上选择直流电压 2 V 手动量程测试 OL，再切回自动。切换到「电流」后确认切换，直流自动档应显示约 150 mA。电脑会打印收到的 `RX` 和确认设置的下一帧 `TX`。结束时在电脑上按 Ctrl+C。

**注意**  这个示例的设置特征允许附近设备写入模拟档位。请在受控环境使用。App 会把通过蓝牙收到的模拟值当成已连接设备的数据，测试记录应另作识别。不要将写入处理直接接到实物继电器或插孔切换电路。

## 联调清单

| iPhone 操作 | 电脑收到的原始字节 | 手机应显示 |
|---|---|---|
| 首次订阅 | 无需写入 | 12.500 V，自动 20 V |
| 手动 20 V | `01 01 02` | 12.500 V，手动 20 V |
| 手动 2 V | `01 01 01` | OL，超出量程 |
| 恢复自动 | `01 01 FF` | 12.500 V，自动 20 V |
| 直流电流，手动 200 mA | `01 03 02` | 150.00 mA |
| 通断，自动 | `01 06 FF` | 选项 1 每 4 秒轮换 12 Ω、47 Ω、开路 |
| 切换电容，自动 | `01 07 FF` | 10.000 μF |
| 关闭模拟器 | 无 | 断开连接，读数清空 |

表中是切换后的首个读数。电流以 A 传输，电脑显示 0.15，手机按量程换算成 150.00 mA。通断档阈值为 30 Ω。连接期间可测试保持、相对值、曲线和记录。记录时先结束记录再切档。断线重连保留最近一次生效的档位，重新启动程序可恢复默认值。

## 电脑上离线试跑

双击选择 **2**，自动发送 8 帧至控制台，不开启蓝牙。也可在 EXE 所在目录打开 PowerShell 执行以下命令。

```powershell
.\MeterSim.exe --offline --count 6
.\MeterSim.exe --offline --write "01 03 02" --count 1
.\MeterSim.exe --offline --write "01 01 01" --count 1
.\MeterSim.exe --check
.\MeterSim.exe --ble --fixed
.\MeterSim.exe --ble --readonly
```

`--readonly` 只注册读数特征，用来验证没有写入功能的机械旋钮表。每次蓝牙通知只含一帧 9 字节原始数据。下例依次是首次订阅、手动 2 V 超量程、手动 200 mA。

```text
TX  01 01 02 01 00 00 48 41 56
RX  01 01 01
TX  01 01 01 02 00 00 00 00 56
RX  01 03 02
TX  01 03 02 00 9A 99 19 3E 56
```

## 搜不到或连不上

- **Peripheral NO** 表示 Windows 默认适配器或驱动不支持 BLE 外设角色。更新厂商驱动，或使用支持 Windows BLE Peripheral / GATT Server 的适配器。可先用选项 2。
- **广播内容不完整** 时，Windows 可能省略 UUID。App 按服务 UUID 扫描。关闭其他 BLE 广播程序和重复运行的模拟器，重启模拟器，再在 App 中重搜。
- **一直没有 TX** 时，确认电脑和 iPhone 距离较近，蓝牙开关和 App 权限已开，手机已点选设备。订阅前不产生通知。手机连续超过 4 秒收不到合法数据会断开。
- **不能切档** 时，检查是否启用了只读模式、记录是否已结束。切换只读和可写模式后，系统可能缓存旧服务，先断开再在系统设置中关闭并重新打开蓝牙。写响应成功后仍需下一帧确认真实档位，App 等待约 3 秒。
- 出错时保留控制台的步骤名称、`HRESULT` 或 `BluetoothError` 数值。Windows 可能受驱动、权限或组织策略限制。选项 3 只检查适配器能力，选项 1 和 4 才启动实际服务。

## 代码和构建

| 文件 | 用途 |
|---|---|
| `meter.h`、`meter.c` | 可移植 C11 编解码、量程表、模拟采样及订阅状态，无操作系统依赖 |
| `main.c`、`console.h` | 菜单、离线命令和十六进制收发日志 |
| `windows/ble_windows.c`、`windows/ble_abi.h` | 以 C 调用 Windows Runtime，创建 GATT 服务、通知和带响应写入 |
| `tests/test_meter.c` | 已知报文、非法输入、量程、固定值、订阅与断开测试 |
| `tests/main.swift` | 通过内存回环将四个独立的 C 模拟器实例与 iOS 的 MeterHub 和 MeterStore 连接 |

**Windows 编译**  在安装了 Windows 10/11 SDK 和 C++ 桌面开发工具的 VS 2022 x64 Native Tools 命令提示符进入本目录，运行 `build.cmd`。脚本以 C11 编译测试和 `build\MeterSim.exe`，链接系统的 runtimeobject 和 ole32 库。

**Linux 或 macOS**  在本目录运行以下命令。普通 C 离线程序只需 C11 编译器和 make。Swift 回环测试需要相对路径 `../../Multimeter` 的 `MeterCore.swift`、`MeterStore.swift` 和 `MeterHub.swift`，也可用 `make interop IOS_DIR=目录` 指定路径。交叉编译 Windows x64 版使用 Zig 0.14.1。

```sh
make test
make run
make interop
make windows
```

**移植到开发板**  保留 `meter.h`、`meter.c`。在 BLE 协议栈中广播 `METER_SERVICE_UUID`，按 `METER_NOTIFY_UUID` 创建带 CCCD 的 Notify 特征。订阅时调用 `meter_subscribe`，立即调用一次 `meter_next` 并通知，此后每 500 ms 重复，到取消订阅或断开为止。代码只从单一事件循环调用。若换成实际采样，用 `meter_pack` 按基本单位封帧，量程和 OL 判断需适配实物。

可选的 `METER_WRITE_UUID` 使用 Write with response。示例验证长度、偏移、版本、档位和量程，成功才更新模拟状态和通知。真实设备应先验证输入保护、插孔、带电状态和操作授权，再按硬件实际状态回报。无法保证安全时只提供读数通知。
