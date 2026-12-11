---
name: vscreen
description: Use the virtual screen — a phone-sized screen the app owns, where you open pages and web apps, read the elements with their numbers, tap, type, scroll and screenshot, without touching what the user is looking at — with the `vscreen` command. Load this skill before running `vscreen`.
---

`vscreen` 是一个 shell 命令（经 `bash` 调用），驱动这个会话的**虚拟屏**：App 自己的一块
393 × 852 的手机尺寸网页屏。智能体在里面开网页和网页版应用，用户的屏幕不受影响；用户在
工作台 → 虚拟屏 里能看着同一块屏，也能直接点它。

如果用户配了另一台安卓手机当宿主（Agent-VScreen），同一套动作里还有九个是给那台**真手机**的
（`launch`/`act`/`look`/`collect`/`handoff`/`ask`/`tasks`/`status`/`codes`）—— 那边能开原生
应用。宿主没配时这九个会直说，不要用它们。

`vscreen --help` 列出全部动作；`vscreen help ACTION` 给一个动作的参数。必填参数按位置传，
其余用 `--名字 值`。

## 先读，再点

- `vscreen read` 是第一个该调的，也是每次页面变化后该再调的：它返回网页的标题、正文，和
  每一个能操作的元素，**每个都带编号**。
- `vscreen tap --index 12` 用 `read` 给的编号，比按坐标可靠；确实没有编号时才用 `--x 120 --y 640`。
- 编号只对最近一次 `read` 有效。页面一动（点了、滚了、跳转了）就重读，不要复用旧编号。

## 本机屏幕的九个动作

- `vscreen open --app 小红书`：按名字开一个站/网页版应用（小红书、知乎、淘宝、B 站、微博、
  豆瓣、京东、大众点评、高德、网易云、github…）。不认识的词当搜索。
- `vscreen open --url https://example.com`：直接开地址。
- `vscreen read`：标题 + 正文 + 带编号的元素。
- `vscreen tap --index 12`、`vscreen tap --x 90 --y 300`。
- `vscreen type 蓝牙耳机`：打进当前焦点；`vscreen type x --index 3` 指定某个输入框。
- `vscreen scroll --way down --pages 2`；`vscreen keys --key enter`（还有 tab/escape/delete/up/down）。
- `vscreen back`、`vscreen home`（清成空白页）。
- `vscreen screenshot --out screen.jpg`：存一张图看一下，适合核对布局或给用户看。

登录、验证码、扫码这类要本人的事：请用户直接在屏幕上操作（他可以随时点），不要硬猜密码。
它和工作台的浏览器共用 cookie，用户平时登录过的站这里往往已经是登录状态。

## 另一台手机的九个动作（宿主配了才有意义）

- `vscreen launch 设置` 按名字或包名（`com.android.settings`）开应用；`--reuse` 复用已有任务。
  回包就是一张图 + 元素，不必再 `look`。
- `vscreen act 'tap 搜索; type 蓝牙; key enter'` 一次跑多步；`--stop 'text:到货'` 盯到出现为止，
  `--keep notify|wake` 说出现后怎么办。
- `vscreen look`、`vscreen look --region 0,0,540,1200`。
- `vscreen collect --pages 5` 翻页收整份列表（订单、聊天记录、搜索结果），去重。
- `vscreen tasks`、`vscreen handoff out|in|park|unpark`（搬回用户主屏 / 搬回副屏）、
  `vscreen ask '点哪一个'`、`vscreen status`、`vscreen codes`。
- 元素回来是 `n/text/desc/x/y/clickable`；`n` 是宿主的节点号，`act "tap #n"` 用它；`x y` 是宿主像素。

## 停下来时看 `next`，别盲目重试

另一台手机的每次回答都带 `ok`；`ok` 为假时还带 `code` 和 `next`：

- `look` —— 再看一眼（页面动了、出现了意外的东西）。
- `fix_command` —— 命令写错了，`text` 说哪一步。
- `ask_user` —— 屏幕上有歧义，问用户指的是哪个。
- `user_on_phone` —— 只能本人做（密码、验证码、人脸），`handoff out` 并告诉用户。
- `retry_later` —— 宿主忙或还在动画，等一下再 `look`。

## 用户在看着

同一块屏就在 工作台 → 虚拟屏。本机屏幕他可以直接点；另一台手机他能在宿主悬浮窗里接管——
接管之后你的下一次调用会得到 `CONTROL_CHANGED`，他按了「停止 AI」则是 `USER_STOPPED`，这时
停下来说清楚你在做什么，别继续硬推。
