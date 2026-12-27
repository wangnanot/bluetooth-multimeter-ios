# 用 GitHub Actions 构建 iPhone 测试版

本仓库将普通编译和签名上传分开。可以先验证 iOS 工程，再配置 Apple 账号。项目使用 iOS 17 及以上版本，支持原生 Core Bluetooth。

## 1. 检查云端编译

将仓库推送到 GitHub 的 `main` 分支，打开 **Actions → iOS → Compile for iPhone**。macOS 运行器会检查签名配置逻辑、执行 Swift 核心测试，再使用 Xcode 编译 iPhone Release 目标。此阶段不使用 Apple 账号，不产生可安装包。

## 2. 在苹果后台创建 App

1. 在 [Apple Developer 的 Identifiers](https://developer.apple.com/account/resources/identifiers/list) 中新建 App ID，选择 App 和 Explicit。用自己控制的唯一 Bundle ID，例如把 `com.example.multimeter` 中的 example 换成自己的标识。不要照抄示例。前台 BLE 通信无需开启后台蓝牙。
2. 在 [App Store Connect](https://appstoreconnect.apple.com/apps) 进入「我的 App」，点击「+」和「新建 App」。选择 iOS，主要语言用简体中文，选择刚注册的 Bundle ID。名称必须可用，SKU 可用团队内唯一的 `meter-ios-001`。
3. 在「用户和访问 → 集成 → App Store Connect API」生成团队密钥。团队密钥需有读取对应 App、管理所需分发证书与描述文件、上传构建的权限。使用能完成这些操作的最低权限。首次启用 API 可能需要账号持有人操作。下载一次性提供的 .p8 文件并妥善保存。

## 3. 保护签名材料

在 GitHub 仓库 **Settings → Environments** 创建 `testflight` 环境。仅允许 `main` 分支部署，建议配置受信任的审核人，限制主分支的写入权限，并检查每次用于发布的提交。公开仓库的构建日志可被他人读取，请勿把密钥写进工作流、仓库、聊天、Issue 或日志。

| 类型 | 名称 | 值 |
| --- | --- | --- |
| Environment variable | `BUNDLE_ID` | 上一步注册的完整 Bundle ID |
| Environment secret | `APP_STORE_CONNECT_ISSUER_ID` | 团队密钥页面上的 Issuer ID |
| Environment secret | `APP_STORE_CONNECT_KEY_IDENTIFIER` | 团队密钥的 Key ID |
| Environment secret | `APP_STORE_CONNECT_PRIVATE_KEY` | .p8 原文，包括首尾行与真实换行 |
| Environment secret | `CERTIFICATE_PRIVATE_KEY` | 用于 Apple Distribution 证书的 RSA 私钥，PEM 原文 |

最后一个私钥独立于 .p8。若已有对应分发证书的私钥，可以复用。首次创建可在可信电脑的独立目录中运行下列命令，使用 Windows 时可在 Git Bash 中运行。请保留安全备份，并在后续构建复用同一把私钥。

```sh
umask 077
openssl genrsa -out meter-distribution.pem 2048
```

仅将文件内容填入指定的环境密钥。仓库不依赖个人 Mac，无需把手机 UDID 写入工程。

## 4. 内部测试

1. 在 **Actions → iOS → Run workflow** 选择 `main`，勾选上传到 TestFlight。仅在缺少证书或描述文件且同意创建时，额外勾选第二项。创建证书会占用团队配额。流程不撤销现有证书。如已达到上限，请联系团队管理员。
2. 工作流通过开源 Codemagic CLI 调用 Apple API，确认 App 记录与 Bundle ID 匹配，获取签名材料并检查描述文件。Xcode 归档后将仅限内部测试的构建上传至 App Store Connect。构建号为工作流运行序号加重试序号。请使用最新一次运行，避免重跑过旧的版本。
3. 等待 Apple 处理构建。如出现出口合规问题，请根据实际 App 功能如实回答。在「TestFlight → 内部测试」创建组，添加有权访问该 App 的团队账号和相应构建。此流程不发起外部测试审核，也不提交 App Store 上架。
4. 在 iPhone 安装 [TestFlight](https://apps.apple.com/app/testflight/id899247664)，使用受邀账号接受邀请并安装。打开后默认显示演示数据。点击「连接万用表」搜索使用本项目 BLE 协议的外设。确认已显示实际设备名并收到数据后再测试。

## 建议的真机检查

- 使用低压、已知读数的来源。核对显示值、单位、正负号、保持和相对基准。
- 确认只读表不显示远程切档按钮。可写表需断开表笔后再验证换档，确认界面等待表端回报。
- 验证记录、CSV 导出和断连清屏。首次联调请勿测量市电，勿以手机读数判断电路安全。

## 上传失败时的检查顺序

签名步骤只在公共日志中显示阶段名，临时文件在任务结束时清理。

| 阶段 | 优先检查 |
| --- | --- |
| Signing files | 团队密钥的证书管理权限、App 记录和 Bundle ID、证书私钥是否匹配、是否允许首次创建 |
| Keychain / Certificate import | 确认使用 GitHub 托管的全新 macOS 运行器，证书和私钥可用 |
| Archive / IPA export | 用于发布的证书及描述文件是否属于同一团队和 App，普通编译是否已通过 |
| TestFlight upload | 检查上传权限、协议是否待接受、构建号是否重复，并在 App Store Connect 查看处理结果 |
