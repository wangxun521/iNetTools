# iNetTools

无广告的 iOS 网络诊断工具。当前包含：

- **Ping**：ICMP echo，统计丢包/RTT
- **DNS Lookup**：A / AAAA 记录解析

## 构建（无需本地 Mac）

1. 把整个仓库 push 到 GitHub（**公开仓库免费**）
2. 进入 Actions 标签页，选择 `Build iOS` workflow → 等 5 分钟左右
3. 下载 artifact `iNetTools-unsigned-ipa` 里的 `iNetTools.ipa`

> 这是 **未签名** 的 ipa，不能直接安装到 iPhone，需要下一步用 AltStore/Sideloadly 签名。

## 安装到 iPhone（免开发者账号）

### 方案 A：AltStore（推荐，能后台续签）

1. 在 Mac 或 Windows 装 [AltServer](https://altstore.io/)
2. iPhone 用数据线连电脑，在 AltServer 里点 "Install AltStore" 到 iPhone
3. iPhone 上打开 AltStore，登录 Apple ID（用你自己的就行，不需要 $99 开发者账号）
4. 把 `iNetTools.ipa` 通过 AirDrop / 文件 / iCloud 传到 iPhone
5. 文件 app 长按 ipa → "用 AltStore 打开" → 签名安装
6. **每 7 天**保持 iPhone 和电脑在同一 Wi-Fi 下，AltStore 会自动续签

### 方案 B：Sideloadly（更简单，但需手动续签）

1. 下载 [Sideloadly](https://sideloadly.io/)
2. iPhone 连电脑 → 把 ipa 拖进 Sideloadly → 输入 Apple ID → 点 Start

## 本地开发（有 Mac）

```bash
brew install xcodegen
xcodegen generate
open iNetTools.xcodeproj
```

## 已知限制

- **iOS 模拟器没有真实网络栈**，ping 部分功能在模拟器里可能行为不一致，请用真机测试
- 免费 Apple ID 签名的 app **7 天过期**，AltStore 可续签
- 一个 Apple ID 最多同时安装 3 个免费签名的 app

## 路线图

- [ ] Trace Route
- [ ] Port Scan
- [ ] LAN 设备扫描（Bonjour + ARP）
- [ ] Whois
- [ ] Wi-Fi 信息
- [ ] HTTP Headers
