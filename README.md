# 万用表 · iPhone

原生 SwiftUI 工程，使用 Core Bluetooth 接收万用表读数。界面采用简体中文，面向 iOS 17 及以上的竖屏 iPhone。工程没有第三方依赖，演示和测量均可离线使用。

## 云端构建和真机测试

推送到 GitHub 主分支后，通过 Actions 在 macOS 上测试和编译。已加入 Apple Developer Program 的团队可按 [TestFlight 指南](TESTFLIGHT.md) 配置内部试用。

## 在 Mac 上运行

1. 用 Xcode 16 或更高版本打开 `Multimeter.xcodeproj`，选择 `Multimeter` 方案。
2. 预览界面时选择 iPhone 模拟器，按 ⌘R。首次启动使用演示设备，读数旁显示「演示数据」，仅真表上报电量时显示电池。
3. 做蓝牙联调时连接真实 iPhone，在目标的 Signing & Capabilities 中选择自己的 Team。项目使用 `io.github.wangnanot.multimeter`。自行分发的开发者请将 Debug 和 Release 的 Bundle Identifier 改为自己的唯一标识符。选择该 iPhone 后运行，按系统提示完成信任与开发者模式设置。
4. 点右上角的「连接万用表」，选择「搜索蓝牙万用表」，允许访问蓝牙，选择附近的兼容外设。搜索仅匹配广播中含约定服务 UUID 的设备。

## 操作

- 在测量页直接选择电压、电流、电阻，点「更多」选择通断、电容、二极管、频率或温度。仅支持读取的万用表请直接在表上切换档位和量程。电压、电流可切换直流和交流。点读数下方的量程选择自动或手动档。
- 点「保持」冻结读数，再点「保存读数」可保存单次快照。点「继续」恢复更新。点「相对值」将当前读数设为零基准，屏幕用 Δ 标注差值，读数下显示基准。点「退出相对值」恢复实际读数。表盘刻度随读数正负变化，差值超过当前量程时隐藏弧线指针。
- 在「曲线与统计」右上角选择最近 20 秒、60 秒、3 分钟或 5 分钟。放大前后统计均基于同一段有效读数，保持时范围也冻结。拖动查看某一时刻的数值。使用 VoiceOver 时聚焦曲线，上下轻扫可逐点查看。
- 点「开始记录」，再点红色「停止」按钮结束记录。记录期间保持、相对值和切档按钮会暂时停用。打开「历史记录」查看详情并用系统分享菜单导出 CSV。模拟记录带有演示标识。时间戳使用手机接收时间，CSV 采用 UTC。
- 「设置」可选 0.5、1、2 秒记录间隔、温度单位和浅色或深色外观。记录采样受表端上报频率限制。单条记录最多 7,200 个读数，按需分段保存。请保持应用在前台，当前版本未启用后台蓝牙模式。
- 退出演示后不会在断连时自动补入模拟数据，可在未连接页选择「使用演示」。

## 固件联调

在 Windows 10/11 x64 上可用 [MeterSim 模拟器](examples/meter-c/) 与 iPhone 联调，无需开发板。[下载 MeterSim.exe](https://github.com/wangnanot/bluetooth-multimeter-ios/releases/download/metersim-v0.1.0/MeterSim.exe) 后，双击运行，输入 `1` 开始蓝牙广播，或输入 `2` 离线查看模拟报文。蓝牙联调需要电脑支持 BLE 外设模式。

协议定义见 [BLE-v1.md](BLE-v1.md)，另附 PDF。当前 UUID、量程表、显示位数及通断阈值是首版约定，需与具体表款校对。已有品牌设备需根据其实际协议适配。

| 文件 | 维护内容 |
|---|---|
| Multimeter/MeterCore.swift | 档位、量程、协议编解码、模拟数据、本地归档与 CSV |
| Multimeter/BluetoothMeter.swift | Core Bluetooth 扫描、连接、特征发现、订阅和写入 |
| Multimeter/MeterStore.swift | 设备状态、超时、相对值、保持和记录 |
| Multimeter/MultimeterApp.swift | 入口、标签页、设备选择和设置 |
| Multimeter/MeasureView.swift、Instruments.swift | 仪表、操作、统计与趋势 |
| Multimeter/HistoryView.swift | 历史记录与分享 |

实测前请核对万用表额定值、输入保护、表笔插孔和实际档位。请勿根据手机端的读数判断电路是否安全。切换电流档前先断开表笔。机械旋钮表可只实现通知，最终档位以表端回报为准。

## 验证

在工程根目录运行 `./Tests/run.sh` 可检查 Swift 语法，并用模拟蓝牙接口运行协议、状态、归档及 CSV 测试。在 Mac 上运行完整的模拟器编译检查可使用以下命令。

```sh
xcodebuild -project Multimeter.xcodeproj -scheme Multimeter -destination 'generic/platform=iOS Simulator' -configuration Debug CODE_SIGNING_ALLOWED=NO build
```

在 iPhone 上验证蓝牙权限、通知、写入拒绝、断连与导出。演示读数仅用于体验。设备固件需兼容本仓库的 BLE 协议。

## 许可证

[MIT License](LICENSE)
