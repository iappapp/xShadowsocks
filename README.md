# xShadowsocks

一个基于 SwiftUI 的 iOS 代理客户端。Mihomo 内核以 `MihomoCore.xcframework` 动态库形式嵌入，
在 App 进程内运行并监听本机 mixed/SOCKS 端口；指向该端口的客户端（含内置浏览器）流量会被
代理。当前构建不包含 Network Extension，也不接管其他 App 的系统流量。

## 架构

```
┌── xShadowsocks.app ────────────────────────────────────┐
│  SwiftUI 界面 / ViewModels                             │
│  LocalProxyHost ──▶ MihomoCoreHost ──▶ MihomoCore      │
│                     （同进程，监听 127.0.0.1）          │
└────────────────────────────────────────────────────────┘
```

`MihomoCoreHost` 负责生成运行配置、启停内核、轮询流量和切换节点。内核通过
`MihomoCoreBridge` 暴露的 4 个 C 入口调用：
`mihomo_start_with_config` / `mihomo_reload_config` / `mihomo_stop` /
`mihomo_is_running`。

### 运行配置

导入的 YAML 就是内核启动文件。启动或热重载前，`MihomoRuntimeConfigBuilder` 会在同一份
`<配置名>.yaml` 上覆盖 App 必须控制的顶层键：

| 覆盖的键 | 原因 |
|---|---|
| `tun` | 本地端口模式固定为 `enable: false` |
| `mixed-port` / `socks-port` | 来自设置，`socks-port = mixed-port + 1` |
| `bind-address` / `allow-lan` | 未开启局域网访问时只绑 `127.0.0.1`；开启时绑 `*` |
| `mode` / `log-level` / `ipv6` | 来自全局路由与网络设置 |
| `external-controller` / `secret` | 只绑 `127.0.0.1:9090`，密钥为进程内随机 UUID |

其余内容（`proxies` / `proxy-groups` / `rules` / DNS / sniffer 等）原样保留。

## 订阅导入

```
输入链接 + 配置名
  └─ SubscriptionImporter.importSubscription
       ├─ 请求 1：ClashX User-Agent → 完整 mihomo/Clash YAML
       ├─ 请求 2：通用 User-Agent → 节点列表（明文或 Base64 URI）
       │    └─ 失败时回退用请求 1 的 YAML 节点
       └─ ConfigViewModel：保存为 <配置名>.yaml
```

| 类型 | 职责 |
|---|---|
| `SubscriptionPayloadDecoder` | 判别载荷是明文 YAML 还是 Base64 编码 YAML |
| `ProxyURIParser` | 解析 `vless://` 与 `anytls://` 节点 URI |
| `MihomoProxyListParser` | 扫描 YAML `proxies:`，为首页提供节点元数据 |
| `MihomoProxyListInjector` | 将节点列表请求中缺失的节点合并进 YAML `proxies:`，保证分组引用可解析 |

## 代码地图

- `Shared/` — `MihomoCoreHost`（启停/流量/节点切换）、`MihomoCoreBridge`（C 入口包装）、
  `MihomoRuntimeConfigBuilder`、`MihomoAPIClient`、`GeoDataStore`、`AppGroupStore`
- `xShadowsocks/Views/` — 首页、配置、数据、设置四个 Tab 与内置浏览器
- `xShadowsocks/ViewModels/` — 状态与业务逻辑
- `xShadowsocks/Services/` — 订阅下载、解析、本地宿主、节点测速
- `xShadowsocksTests/` — Swift Testing 单元测试

## 编译与测试

```bash
xcodebuild -project xShadowsocks.xcodeproj -scheme xShadowsocks \
  -destination 'platform=iOS Simulator,name=iPhone 17' \
  -derivedDataPath build/DerivedData build

xcodebuild -project xShadowsocks.xcodeproj -scheme xShadowsocks \
  -destination 'platform=iOS Simulator,name=iPhone 17' \
  -derivedDataPath build/DerivedData \
  -only-testing:xShadowsocksTests test
```

真机安装请直接使用 Xcode 的 `xShadowsocks` scheme 运行。

## 已知限制

- 只代理主动指向本机端口的客户端；系统流量不会被接管。
- 内置浏览器仅在真机可用，模拟器显示占位提示。
- 订阅自动更新尚未接入后台任务，设置页仅保留手动导入流程。
- 节点测速是 TCP 握手 RTT，不代表代理链路的完整 HTTP 延迟。
