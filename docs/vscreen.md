# 虚拟屏

工作台 → 虚拟屏 里那块屏。它不是这台 iPhone 的屏幕，也不抢用户的屏幕，有两种：

| 模式 | 是什么 | 要准备什么 |
| --- | --- | --- |
| **本机屏幕**（默认） | App 自己的一块 **393 × 852** 的手机尺寸网页屏。智能体在里面开网页、开网页版应用（小红书、知乎、淘宝、B 站…），读元素、点、打字、滚动、截图；用户在同一条屏上也能点，随时接手。 | 什么都不用。装上就有。 |
| **另一台手机**（可选） | 备用的那台安卓手机的**真屏幕**：上面跑 [Agent-VScreen](https://github.com/kilolonion/agent-vscreen)，它建一块隐藏副屏，原生 App 开在里面。这台 iPhone 只当客户端，发命令、收画面、转发手指。 | 一台 Android 11+ 手机，装上 Agent-VScreen，拿到地址与令牌。 |

为什么本机屏幕只能开网页：iOS 不给第三方 App 第二块显示面，也不给进别的 App 窗口的任何入口（没有 Android 的 `VirtualDisplay` 与无障碍注入）。所以「不占用本机屏幕又能开原生应用」只有「屏幕在别处」这一条路 —— 那就是第二种模式。零准备能给的，是第一种。

## 本机屏幕怎么用

打开 工作台 → 虚拟屏，默认就是它。地址栏可以自己填网址；也可以直接对模型说：

> 在虚拟屏里打开小红书，搜「露营」，把前五条的标题念给我。

模型会 `vscreen open --app 小红书` → `vscreen read`（拿到标题、正文和带编号的元素）→ `vscreen tap --index 12` → `vscreen type "露营"` → `vscreen keys --key enter` → `vscreen read` 再读一遍。

- 元素编号只对**最近一次 `read`** 有效，页面一变就重读，别复用旧编号。
- 需要登录的站：让用户在屏幕上自己登（他可以随时直接点这块屏），登完 cookie 会留着。
- 它和工作台的浏览器**共用 cookie 存储**，所以用户平时登录过的站，这里往往已经是登录状态。
- 手指直接点屏幕上就行；用户点了不会打断智能体，只是下一次 `read` 会看到变化。

## 另一台手机怎么用

1. 备用安卓手机上装 Agent-VScreen（Android 11+；免 root 走无线调试或 Shizuku，也可以 root），让它建好副屏。
2. 宿主界面拿一个**令牌**，或点「配对」拿一串 `avc_…` 的**配对码**（10 分钟内有效）。
3. 这个 App：工作台 → 虚拟屏 →「另一台手机」→ 齿轮 → 填地址（同局域网填 `192.168.1.20:18765`；宿主内置 Tailscale 填 `100.x.x.x:18765`），粘令牌或配对码 →「测试连接」→ 保存。
4. 之后对模型说「在那台手机的虚拟屏里打开设置，把蓝牙关掉」——它 `vscreen launch 设置`、看画面、`act "tap …"`；需要本人操作时 `handoff out` 把应用连同当前页面搬回用户主屏。

宿主没配好时，动作会直接说「这是另一台手机的模式，还没配宿主」，不会假装做了什么。

## 三条路都试过，为什么留这两条

| 做法 | 结果 |
| --- | --- |
| 自己起模拟器 / 云手机（redroid + adb + MJPEG） | 能跑，但要一台带 KVM 的 Linux 服务器，推流、点击、键值全自己拼；用户还得先有服务器 —— 不是「装上就能用」 |
| 本机 `WKWebView` 画一块布（HTML 画布） | 不是手机、跑不了应用，也不是用户要的东西 |
| 用本机 iCTRL 操控这台 iPhone | 是**共屏**：`The screen is shared. While you act, the user cannot use the phone.` 且要 SideStore/开发者镜像、7 天重签 |
| **App 内的手机尺寸网页屏（现在的默认）** | 零准备，装上就有；网页与网页版应用都能开、能操作、能截图；用户可旁观、可接手 |
| **Agent-VScreen 的客户端（可选）** | 真正跑原生应用的那条路：副屏、无障碍树、OCR、主屏↔副屏搬运、鉴权、Tailscale 都是宿主的事 |

## 形状

```
iPhone（这个 App）                              另一台安卓手机（可选）
  WorkbenchVScreen
   ├─ PhoneScreenPane ── VScreenScreen ── WKWebView（393×852，PageController.js）
   │                        └─ VScreenApps（名字 → 网址）
   └─ AgentPhonePane ── AgentScreen ──┐
  VScreenAgent（vscreen 工具）         │        Agent-VScreen
  VScreenCatalog（唯一一份动作表）      ├──▶   ├─ 隐藏副屏 / VirtualDisplay
  VScreenActions（两半动作）            │        ├─ 应用、无障碍树、OCR
  VScreenLink（HTTP v2 + 签名）────────┘        └─ /v2/run /v2/shot /v2/ping /v2/pair/exchange
```

文件（`app/DshIOS/VScreen/`）：

| 文件 | 做什么 |
| --- | --- |
| `VScreenScreen.swift` | **本机屏幕**：那个 WKWebView。`open/read/tap/type/scroll/keys/back/home/screenshot`，往返用 `PageController.js` 的 `__dshBrowser`，页面离屏也照样布局跑脚本 |
| `VScreenApps.swift` | 名字到网址（小红书、知乎、淘宝…）；不认识的当搜索 |
| `VScreenHost.swift` | 宿主地址与令牌（令牌在钥匙串），`needsSignature` 决定 Bearer 还是签名 |
| `VScreenSign.swift` | 签名请求：`K = sha256(密钥部分)`，签名覆盖时间、nonce、方法、路径、body |
| `VScreenLink.swift` | `POST /v2/run`、`GET /v2/shot/<名字>`、`GET /v2/ping`、`POST /v2/pair/exchange` |
| `VScreenActions.swift` | 两半动作：本机屏幕九个、另一台手机九个；后半还有「动作 → 那一行命令」 |
| `VScreenCatalog.swift` | 唯一一份目录：引擎据此建 `vscreen` 命令，分发器据此放行动作，参数在这里检查 |
| `VScreenAgent.swift` | `DshVScreenProviding` 的实现：`perform` 先分派到本机屏幕或另一台手机，把结果整理成模型读到的东西（含图片附件） |
| `AgentScreen.swift` | 另一台手机那块屏的状态：最新画面、尺寸、当前应用，1.2 秒轮询；点按/滑动/按键/打字 |
| `VScreenView.swift` | 工作台那一页：模式选择器；本机屏幕按比例铺开、手指直达页面；另一台手机按比例铺开、手指换算成宿主像素 |
| `VScreenHostEditor.swift` | 地址、令牌、配对码、测试连接（只对另一台手机模式有意义） |

原生缝在 `native/ios-native/DshVScreenBridge.h` + `caps_vscreen.m`，能力表里是
`{"vscreen", dsh_native_vscreen, {NULL}, NULL, {NULL}, false, DshVScreenCatalog}`（无系统权限、
无写策略、动作名来自 catalog）。引擎侧是 `engine/plugins/vscreen/index.mjs` 与
`engine/runtime/vscreen-cli.mjs`。

## 授权

- **本机屏幕**不碰用户数据：它是 App 自己的 web view，和工作台浏览器共用 cookie 存储（所以登录态可复用），除此之外不读剪贴板、不读相册、不录音，也没有系统权限可申请。
- **另一台手机**只连用户显式填的地址；令牌存钥匙串（`kSecAttrAccessibleAfterFirstUnlock`），不写 UserDefaults，不进日志。本机与 `100.` 开头的 Tailscale 地址走 `Authorization: Bearer`；公网地址走签名（`X-VScreen-Key`/`X-VScreen-Time`/`X-VScreen-Nonce`/`X-VScreen-Sign`），令牌本身不上网。

## 协议（客户端只用到这些）

- `POST /v2/run`，`{"cmd": "act \"tap 搜索; type 蓝牙\"", "session": "…", "request_id": "…"}`。
  **HTTP 总是 200，结果看 `ok`**；`code`/`next` 说明停在哪、下一步该干什么。
- 回包里用得上的：`ok`、`text`、`code`、`next`、`notes[]`、
  `screen{app,width,height,image,elements[]}`。`image` 是宿主上的一个名字，用 `GET /v2/shot/<名字>` 取。
- `GET /v2/ping` 不需要令牌（设置页的「测试连接」用它）；`POST /v2/pair/exchange` 把 `avc_…` 换成 `avs_…`。

## 边角

- 本机屏幕最多同时留三块（`VScreenStore.limit = 3`，按会话分），切走的那块重新挂到窗口上继续跑，再回来就能看。
- 另一台手机的画面是轮询来的（约 1.2 秒一帧），不是 30fps 推流；手指操作不必等画面。模型收到的元素列表最多 40 条（`n/text/desc/x/y/clickable`）。
- 另一台手机上用户接管后，下一次调用得到 `CONTROL_CHANGED`；按了宿主上的「停止 AI」则是 `USER_STOPPED`。
- 本机屏幕只放行 `http/https/about/data/blob`，`target=_blank` 在当前屏打开，别的 scheme 一律拦掉。

## 旧的那块画布

`VScreenPage.swift`（HTML 画布）已经删掉：用户说的虚拟屏不是一块布。想快速画个表格式的东西，用 Mini App 或者工作台的浏览器页。
