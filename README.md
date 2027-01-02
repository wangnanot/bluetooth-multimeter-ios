# 万用表 · iPhone

0.3.0 版使用 SwiftUI 和 Core Bluetooth，支持 iOS 17 或更新版本的 iPhone。最多同时连接 4 台兼容 BLE v1 的万用表。所有读数和记录保存在本机。

## 体验四表演示

打开测量页，点左上角「演示」或「连接」，选择「四表演示」。手机会模拟输入电压、输出电压、输入电流、输出电流。无需蓝牙权限或外设。演示电量和波形均为模拟数据。

- **总览**　轻点一行查看详情，长按可重命名、保持、复制读数或记录。各表的档位、量程、相对值和记录互相独立。
- **全屏**　四台时按 2×2 放大显示，轻点任意一台可进入详情。大号辅助字体下可纵向滚动。
- **对比**　按手机收到读数的时间叠加趋势。为同时查看不同物理量，每条线按自己的最小值和最大值缩放，实际量程和数值见各表。这不提供硬件同步采样。
- **全部记录**　各表都在更新时可一起开始。选择「全部停止」并保存，在任一同组记录的详情页分享合并 CSV。数据按接收时间排列，保留设备名称、标识和单位。某台表断开会保存该表的记录，其他表继续采样。

## 云端构建和真机测试

推送到 GitHub 主分支后，通过 Actions 在 macOS 上测试和编译。已加入 Apple Developer Program 的团队可按 [TestFlight 指南](TESTFLIGHT.md) 配置内部试用。

## 在 Mac 上运行

1. 用 Xcode 16 或更高版本打开 `Multimeter.xcodeproj`，选择 `Multimeter` 方案。
2. 预览界面时选择 iPhone 模拟器，按 ⌘R。首次启动使用单表演示。可在设备面板切换单表和四表演示。
3. 做蓝牙联调时连接真实 iPhone，在目标的 Signing & Capabilities 中选择自己的 Team。项目使用 `io.github.wangnanot.multimeter`。自行分发的开发者请将 Debug 和 Release 的 Bundle Identifier 改为自己的唯一标识符。选择该 iPhone 后运行，按系统提示完成信任与开发者模式设置。
4. 点左上角设备按钮，选择「搜索附近的万用表」，允许访问蓝牙后点选设备。连接成功后会退出演示。重复搜索可继续添加设备，最多 4 台。已连接的设备不重复列出。可在设备面板的更多菜单重命名或断开指定设备。

## 单表操作

- 点档位名称选择测量方式，点读数下方的量程选择自动或手动档。真实设备的设置需先确认，切换以表端回报为准。只读设备请直接在表上操作。
- 点「保持」冻结读数，再点「保存」保存单次读数。点「继续」恢复更新。「相对」将当前读数设为零基准，「还原」恢复实际读数。
- 轻点读数放大，长按可复制。趋势可选 15 秒、1 分钟或 5 分钟。按住曲线可查看具体数值。保持时趋势和统计也会暂停。
- 点「记录」连续采样，点「停止」结束。历史记录支持搜索、删除和 CSV 分享。单条记录最多 7,200 个读数，时间戳采用 UTC 导出。请保持应用在前台。
- 「设置」中可更改记录间隔、温度单位、外观和常亮选项。记录间隔和温度单位对所有表生效，记录期间不可更改。

## 固件联调

在 Windows 10/11 x64 上可用 [MeterSim 模拟器](examples/meter-c/) 与 iPhone 联调，无需开发板。[下载 MeterSim.exe](https://github.com/wangnanot/bluetooth-multimeter-ios/releases/download/metersim-v0.1.0/MeterSim.exe) 后，双击运行，输入 `1` 开始蓝牙广播，或输入 `2` 离线查看模拟报文。蓝牙联调需要电脑支持 BLE 外设模式。

协议定义见 [BLE-v1.md](BLE-v1.md)，另附 PDF。当前 UUID、量程表、显示位数及通断阈值是首版约定，需与具体表款校对。已有品牌设备需根据其实际协议适配。

| 文件 | 维护内容 |
|---|---|
| Multimeter/MeterCore.swift | 档位、量程、协议编解码、模拟数据、本地归档与 CSV |
| Multimeter/BluetoothMeter.swift | Core Bluetooth 扫描、连接、特征发现、订阅和写入 |
| Multimeter/MeterStore.swift | 设备状态、超时、相对值、保持和记录 |
| Multimeter/MultimeterApp.swift、DeviceView.swift | 导航、设备选择和设置 |
| Multimeter/MeterHub.swift | 多表连接、演示模式与成组记录 |
| Multimeter/Overview.swift、Comparison.swift | 多表总览、全屏监测及趋势对比 |
| Multimeter/MeasureView.swift、Instruments.swift | 仪表、操作、统计与趋势 |
| Multimeter/HistoryView.swift | 历史记录与分享 |

实测前请核对万用表额定值、输入保护、表笔插孔和实际档位。请勿根据手机端的读数判断电路是否安全。切换电流档前先断开表笔。机械旋钮表可只实现通知，最终档位以表端回报为准。

## 验证

在工程根目录运行 `./Tests/run.sh` 可检查 Swift 语法，并用模拟蓝牙接口运行协议、状态、归档及 CSV 测试。在 Mac 上运行完整的模拟器编译检查可使用以下命令。

```sh
xcodebuild -project Multimeter.xcodeproj -scheme Multimeter -destination 'generic/platform=iOS Simulator' -configuration Debug CODE_SIGNING_ALLOWED=NO build
```

在工程根目录运行 `make -C examples/meter-c test interop` 验证 C 协议和四路内存回环。实机测试须使用四个独立的 BLE 外设标识。请在 iPhone 上验证蓝牙权限、通知、写入拒绝、断连与导出。演示读数仅用于体验。设备固件需兼容本仓库的 BLE 协议。

## 许可证

[MIT License](LICENSE)
