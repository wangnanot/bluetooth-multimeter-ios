# 用 GitHub Actions 构建 iPhone 测试版

本仓库将普通编译和签名上传分开。可以先验证 iOS 工程，再配置 Apple 账号。项目使用 iOS 17 及以上版本，支持原生 Core Bluetooth。

## 1. 检查云端编译

将仓库推送到 GitHub 的 `main` 分支，打开 **Actions → iOS → Compile for iPhone**。macOS 运行器会检查签名配置逻辑、执行 Swift 核心测试，再使用 Xcode 编译 iPhone Release 目标。此阶段不使用 Apple 账号，不产生可安装包。

## 2. 配置受保护的签名环境

1. 在自己控制的 GitHub 仓库中打开 **Settings → Environments**，创建 `testflight`。在 **Deployment branches and tags** 选择 **Selected branches and tags**，只添加类型为 Branch 的 `main` 规则。建议启用受信任的审核人，限制主分支写入，并检查每次发布的提交。公开仓库的日志可被他人读取。请勿把密钥写进工作流、仓库、聊天、Issue 或日志。
2. 在 [App Store Connect → 用户和访问 → 集成](https://appstoreconnect.apple.com/access/integrations/api) 确认团队，使用团队 API 密钥。按需授予注册标识符、读取 App、管理分发证书和描述文件、上传构建的权限。首次启用 API 可能需要账号持有人操作。保管好只可下载一次的 .p8 文件。
3. 在该仓库的 `testflight` 环境中，使用 **Environment secrets → Add environment secret** 分别保存三个 `APP_STORE_CONNECT_` 开头的密钥。请在保存前核对仓库所有者和环境名。

| 类型 | 名称 | 值 |
| --- | --- | --- |
| Environment variable（可选） | `BUNDLE_ID` | 默认使用 `io.github.wangnanot.multimeter`。若设置此变量，须与 Xcode 中所有配置的标识符完全一致 |
| Environment secret | `APP_STORE_CONNECT_ISSUER_ID` | 团队密钥页面上的 Issuer ID |
| Environment secret | `APP_STORE_CONNECT_KEY_IDENTIFIER` | 团队密钥的 Key ID |
| Environment secret | `APP_STORE_CONNECT_PRIVATE_KEY` | .p8 原文，包括首尾行与真实换行 |
| Environment secret（手动签名可选） | `CERTIFICATE_PRIVATE_KEY` | 已配置时使用对应的 Apple Distribution 证书 RSA 私钥，PEM 原文。留空时请求 Xcode 云签名 |

## 3. 注册 App ID 并建立 App 记录

1. 在 **Actions → iOS → Run workflow** 选择 `main`，只勾选 **Register the iOS App ID only**。这个选项在 GitHub 托管的 Linux 运行器上测试脚本、检查 `testflight` 环境是否存在且仅允许 `main` 分支部署。验证通过后，查询精确匹配的标识符，已存在则复用，缺失时注册并回读确认。最后查询 App Store Connect 是否已有对应记录。本步骤不会创建证书或上传构建。iPhone 编译、签名和上传仍使用 macOS。也可在 [Apple Developer → Identifiers](https://developer.apple.com/account/resources/identifiers/list) 手动注册 Explicit App ID，选择 App。前台 BLE 无需开启后台蓝牙。
2. 确认注册成功后，进入同一团队的 [App Store Connect → 我的 App](https://appstoreconnect.apple.com/apps)，若没有对应记录，点击「+ → 新建 App」。选择 iOS、简体中文、刚注册的 Bundle ID。名称可填「蓝牙万用表」，SKU 可填 `meter-ios-001`。名称须可用，SKU 须在团队内唯一。App Store Connect 的首次建档需要在网页完成。
3. 对于使用默认 App ID 前缀的新标识符，可选择 **Export and check an internal IPA only** 和 **Allow creating a missing distribution certificate and provisioning profile**，允许 Xcode 在导出时管理签名。此操作可在建立 App 记录前进行，可能产生证书或描述文件。它会检查代码签名、描述文件、团队、标识符和构建号，随后清除临时文件。不会上传或保存 IPA。需要团队具备[云签名权限](https://developer.apple.com/help/account/certificates/cloud-managed-certificates/)。旧版自定义 App ID 前缀可能与团队 ID 不同，建议使用手动签名。
4. 如果团队无法使用云签名，可配置 `CERTIFICATE_PRIVATE_KEY` 切换至手动签名。此私钥独立于 .p8。若已有对应分发证书的私钥，可以复用。首次创建可在可信电脑的全新目录中运行下列命令，使用 Windows 时可在 Git Bash 中运行。请保留安全备份，并在后续构建复用同一把私钥。

```sh
umask 077
openssl genrsa -out meter-distribution.pem 2048
```

仅将文件内容填入指定的环境密钥。仓库不依赖个人 Mac，无需把手机 UDID 写入工程。

## 4. 内部测试

1. 在 **Actions → iOS → Run workflow** 选择 `main`，关闭注册和仅检查签名两个选项，勾选 **Upload this build for internal TestFlight testing**。使用云签名或允许创建缺失的手动签名材料时，额外勾选 **Allow creating a missing distribution certificate and provisioning profile**。创建证书会占用团队配额。流程不撤销现有证书。如已达到上限，请联系团队管理员。
2. 工作流通过开源 Codemagic CLI 调用 Apple API，确认 App 记录与 Bundle ID 匹配，获取签名材料并检查描述文件。Xcode 归档后将仅限内部测试的构建上传至 App Store Connect。构建号为工作流运行序号加重试序号。请使用最新一次运行，避免重跑过旧的版本。
3. 等待 Apple 处理构建。要查询进度，在 **Run workflow** 取消全部勾选，仅在 **Check a TestFlight build number only** 填写上传日志中的构建号，例如 `12.1`。工作流只读取对应 iOS 构建的处理状态和内部测试状态，最多等候约 12 分钟。可重复查询，不会重新上传。若出现 `MISSING_EXPORT_COMPLIANCE`，请在 App Store Connect 根据实际 App 功能如实回答。显示 `READY_FOR_BETA_TESTING` 后，在「TestFlight → 内部测试」创建组，添加有权访问该 App 的团队账号和相应构建。此流程不发起外部测试审核，也不提交 App Store 上架。
4. 在 iPhone 安装 [TestFlight](https://apps.apple.com/app/testflight/id899247664)，使用受邀账号接受邀请并安装。打开后默认显示演示数据。点击「连接万用表」搜索使用本项目 BLE 协议的外设。确认已显示实际设备名并收到数据后再测试。

### 为指定构建准备内部测试组

仅在开发者已确认该构建不使用非豁免加密时，在手动工作流中只填写 **Confirm NO non-exempt encryption** 的版本和构建号，格式为 `0.1.0/12.2`。此操作会向 Apple 提交当前构建的出口合规声明。它会先核实 App、iOS 版本、构建号和仅限内部测试的分发范围，保留已提交的声明，随后回读确认。其他构建不受影响。

确认可测试后，工作流准备仅含此构建的私有内部测试组，停用自动分发，不发送邀请。进入 App Store Connect 的「TestFlight → 内部测试」，选择对应的 iPhone 测试组并添加本人账号。若只需查询状态，请仅使用 **Check a TestFlight build number only**。

### 仅邀请账户持有人

确认要向账户持有人发送 TestFlight 邀请后，可在手动工作流中只填写 **Invite ONLY the account holder** 的版本和构建号，例如 `0.1.0/12.2`。这个操作只使用已建立的私有组并核实构建，要求 Apple 团队中只有一个账户持有人。工作流不会在日志中显示邮箱或账户资料，已获邀的成员无需再次邀请。使用受邀账号在 iPhone 打开 Apple 的邀请，进入 TestFlight 安装即可。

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
| Code signature / Signed profile | 导出包的代码签名、描述文件、Bundle ID、团队和构建号是否一致 |
| TestFlight upload | 检查上传权限、协议是否待接受、构建号是否重复，并在 App Store Connect 查看处理结果 |
