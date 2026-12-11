# 虚拟屏

工作台 → 虚拟屏 里那块屏，不是这个 App 画的，也不是这台 iPhone 的屏幕。

它是**另一台安卓手机的屏幕**：那台手机上跑着 [Agent-VScreen](https://github.com/kilolonion/agent-vscreen)，由它建一块隐藏的副屏，应用开在副屏里、点按打在副屏上，这台 iPhone 只是客户端——把一条命令行发过去，把画面和元素取回来。所以智能体在虚拟屏里开应用，用户手里这台手机不受影响，可以继续干别的。

iOS 没有 Android 的 `VirtualDisplay`，第三方 App 也无法在自己的进程里渲染别人的应用界面，所以"不占用本机屏幕又能开各种应用"只有这一条路：屏幕在别处，画面流进来。

## 用起来

1. 在备用的那台安卓手机上装 Agent-VScreen（Android 11 以上；免 root 走无线调试或 Shizuku，也可以 root），打开它的服务，让它建好那块副屏。
2. 宿主界面上拿一个**令牌**，或者点「配对」拿一串 `avc_…` 开头的**配对码**（10 分钟内有效）。
3. 这个 App：工作台 → 虚拟屏 → 右上角的齿轮 → 填宿主地址（同一局域网填 IP，例如 `192.168.1.20:18765`；用宿主内置的 Tailscale 就填 `100.x.x.x:18765`），粘令牌或配对码 →「测试连接」→ 保存。
4. 之后对模型说「在这台手机的虚拟屏里打开设置，把蓝牙关掉」——它会 `vscreen launch 设置`、看画面、`act "tap …"`，需要本人操作时 `handoff out` 把这台应用连同当前页面搬回用户的主屏。

宿主没配好时，每个动作都会直接这么回答，不会假装做了什么。

## 为什么是客户端

| 做法 | 结果 |
| --- | --- |
| 自己起模拟器 / 云手机（redroid + adb + MJPEG） | 能跑，但要一台带 KVM 的 Linux 服务器，且画面与控制都是自己拼的；App 里还得再写一遍推流、点击、键值映射 |
| 本机 `WKWebView` 画一块布（HTML 画布） | 不是手机、跑不了应用，也就不是用户说的虚拟屏 |
| **Agent-VScreen 的客户端（现在这条路）** | 副屏、应用、无障碍树、OCR、主屏↔副屏搬运、鉴权与 Tailscale 都是宿主的事；这边只发命令、显示画面、转发手指 |

## 形状

```
iPhone（这个 App）                         安卓手机（宿主）
  WorkbenchVScreen   画面 + 手指   ──▶   Agent-VScreen
  AgentScreen        轮询 look            ├─ 隐藏副屏 / VirtualDisplay
  VScreenAgent       vscreen 工具         ├─ 应用、无障碍树、OCR
  VScreenLink        HTTP v2 + 签名       ├─ /v2/run /v2/shot /v2/ping /v2/pair/exchange
  VScreenActions     动作 → 命令行         └─ 悬浮窗：用户随时接管
```

文件（`app/DshIOS/VScreen/`）：

| 文件 | 做什么 |
| --- | --- |
| `VScreenHost.swift` | 宿主地址与令牌（令牌在钥匙串），`needsSignature` 决定走 Bearer 还是签名 |
| `VScreenSign.swift` | 签名请求：`K = sha256(密钥部分)`，签名覆盖时间、nonce、方法、路径、body |
| `VScreenLink.swift` | `POST /v2/run`、`GET /v2/shot/<名字>`、`GET /v2/ping`、`POST /v2/pair/exchange` |
| `VScreenActions.swift` | 九个动作和它们变成的那一行命令（`launch "设置"`、`act "tap #3"`、`handoff out`） |
| `VScreenCatalog.swift` | 唯一一份目录：引擎据此建 `vscreen` 命令，分发器据此放行动作，参数在这里检查 |
| `VScreenAgent.swift` | `DshVScreenProviding` 的实现；把宿主的回包整理成模型读到的东西（含图片附件） |
| `AgentScreen.swift` | 一块屏的状态：最新画面、尺寸、当前应用，1.2 秒轮询；点按/滑动/按键/打字 |
| `VScreenView.swift` | 工作台那一页：画面按比例铺开，手指位置换算成宿主的像素 |
| `VScreenHostEditor.swift` | 地址、令牌、配对码、测试连接 |

原生缝在 `native/ios-native/DshVScreenBridge.h` + `caps_vscreen.m`，能力表里是
`{"vscreen", dsh_native_vscreen, {NULL}, NULL, {NULL}, false, DshVScreenCatalog}`（无系统权限、
无写策略、动作名来自 catalog）。引擎侧是 `engine/plugins/vscreen/index.mjs` 与
`engine/runtime/vscreen-cli.mjs`。

## 协议（客户端只用到这些）

- `POST /v2/run`，`{"cmd": "act \"tap 搜索; type 蓝牙\"", "session": "…", "request_id": "…"}`。
  **HTTP 总是 200，结果看 `ok`**；`code`/`next` 说明停在哪、下一步该干什么。
- 回包里用得上的：`ok`、`text`、`code`、`next`、`notes[]`、
  `screen{app,width,height,image,elements[]}`。`image` 是宿主上的一个名字，用 `GET /v2/shot/<名字>` 取。
- `GET /v2/ping` 不需要令牌（设置页的「测试连接」用它）；`POST /v2/pair/exchange` 把 `avc_…` 换成 `avs_…`。
- 鉴权：本机与内置 Tailscale（`100.` 开头）只收 `Authorization: Bearer <令牌>`；公网地址改成签名——
  `X-VScreen-Key`/`X-VScreen-Time`/`X-VScreen-Nonce`/`X-VScreen-Sign`，令牌本身不上网。

## 边角

- 画面是轮询来的（约 1.2 秒一帧），不是 30fps 的推流；要连续看，宿主那边有自己的界面。手指操作不必等画面，发出去就行。
- 宿主一次 `look` 的图片按 `region` 或缩放看细节；模型收到的元素列表最多 40 条（`n/text/desc/x/y/clickable`）。
- 用户接管后，下一次调用会得到 `CONTROL_CHANGED`；按了宿主上的「停止 AI」则是 `USER_STOPPED`——这时该停下来，问清楚再继续。
- 一台宿主、一个会话一块屏；工作台最多同时保留两块（`AgentScreenStore`），切走就停轮询。

## 旧的那块画布

`VScreenPage.swift`（HTML 画布）已经删掉：用户说的虚拟屏不是一块布。想快速画个表格式的东西，用 Mini App 或者工作台的浏览器页。