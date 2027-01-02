# 蓝牙万用表的 iPhone 界面

## 测量

打开 App 直接显示仪表。数字使用系统等宽数字，数值变化时小数点位置保持稳定。左上角标明数据来源，演示、连接中和真机读数有不同文字。进入设备页后，只有主动搜索才会请求蓝牙权限。

- 轻点档位或量程切换测量方式。只读设备仅显示表端设置。实物写入需要先确认安全操作，界面以设备回报为准。
- 轻点读数放大，长按复制。横屏可以同时看数值与曲线。
- 底部可以保持读数、记录或切换相对测量。保持后再保存即可记录单个读数。
- 选择观察时间范围，按住曲线查看读数。曲线不跨越开路和超量程采样点。长记录分段保留峰值，统计和 CSV 使用原始采样序列。
- 历史记录可按日期查找，支持搜索、单次与连续记录、CSV 分享及左滑删除。

## 多表总览

连接一台表时继续显示完整测量页。两到四台表使用原生列表，点入详情后可使用系统返回手势。工具栏提供趋势对比、全部记录和全屏监测。全屏显示按方向和字体大小调整列数，四台时优先使用四宫格。

四表演示和实物连接分开显示。扫描不会重置正在测量的设备，首台实物订阅成功后才会退出演示。每台设备使用独立的接收、写入、超时和记录状态。时间轴按 iPhone 的接收时间对齐，合并导出不填补缺失读数。

## Apple 设计依据

| 设计决定 | Apple 指南 |
| --- | --- |
| 测量优先，常用操作靠近拇指，次级内容逐步展开 | [Designing for iOS](https://developer.apple.com/design/human-interface-guidelines/designing-for-ios)、[Layout](https://developer.apple.com/design/human-interface-guidelines/layout) |
| 由 SwiftUI 系统工具栏和设备表单处理材质、边界与过渡 | [Adopting Liquid Glass](https://developer.apple.com/documentation/technologyoverviews/adopting-liquid-glass)、[Toolbars](https://developer.apple.com/design/human-interface-guidelines/toolbars)、[Sheets](https://developer.apple.com/design/human-interface-guidelines/sheets) |
| 数字与曲线保持高对比度，档位、状态和单位都有文字说明 | [Typography](https://developer.apple.com/design/human-interface-guidelines/typography)、[Accessibility](https://developer.apple.com/design/human-interface-guidelines/accessibility) |
| 用 Swift Charts 呈现带时间轴的折线和范围统计 | [Charts](https://developer.apple.com/design/human-interface-guidelines/charts) |
| 触发搜索时请求蓝牙权限，记录保存在设备上 | [Privacy](https://developer.apple.com/design/human-interface-guidelines/privacy) |

## 验证

用 Xcode 打开 `Multimeter.xcodeproj`，选择 Multimeter 和 iPhone 模拟器，按 ⌘U 运行界面测试。测试以演示模式启动。截图附在 XCTest 结果中。GitHub Actions 的 **Native iPhone preview** 也可启动模拟器测试。

真机蓝牙联调时先使用已知的低压信号，确认断连清屏、只读设备限制、写入回执和记录保存。更换测量方式前断开表笔。不要仅根据手机读数判断电路是否带电。
