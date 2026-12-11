# Fish Pocket 本机命令

模型的工具列表在整个会话里固定不变：它在每次请求的最前面，中途变一次，整段对话就要按未命中重读。所以工作台浏览器、虚拟屏和 iOS 设备能力不作为工具出现，而是固定的命令（`device`、`browser`、`vscreen`），经已有的 `bash` 调用。新会话从 Skill 目录看到 `device`、`browser-cli`、`vscreen` 三个 skill 的一句话说明，知道有这几个命令；用之前加载对应的 skill（几千字），不去读两万字的 `ios-environment`。

例外是本地通知 `notify`：它要和 DSH 的 `schedule_create` 并排出现，模型才会把「20 分钟后提醒我」交给它，所以它仍是常驻的工具（`engine/plugins/ios-native/cli.mjs` 的 `LISTED`）。常驻也不会让列表变化。以后只有「模型做决定时必须看得到、否则会被别的工具抢走」的小能力才加进 `LISTED`。

| 命令 | 作用 |
| --- | --- |
| `device --help` | 列出当前调用者可用的设备能力，每项一行，带动作 |
| `device calendar --help`、`device calendar list` | 查看参数、查询日程 |
| `device reminders create --title '交水费'` | 在「提醒事项」App 里加一条 |
| `browser --help`、`browser help upload` | 从已安装的浏览器目录读取动作和参数 |
| `browser screenshot`、`browser pdf --path page.pdf` | 返回图片、保存工作区 PDF |
| `vscreen --help`、`vscreen help tap` | 从 App 读取虚拟屏的动作和参数 |
| `vscreen open --app 小红书`、`vscreen screenshot --out screen.jpg` | 在本机虚拟屏里打开一个网页版应用、把画面存成图片 |
| `vscreen launch 设置` | 有安卓宿主时，在它的屏幕里打开一个原生应用 |

引擎为每次命令临时解析当前调用者的原生定义，经 DSH 的 `tools.resolve` 和 `tools.execute` 执行，结束后释放。原生处理器负责系统授权、写入确认、取消反馈及活动记录。新增的设备定义由同一注册入口提供给 CLI，浏览器和虚拟屏的动作分别以 Swift 的 `BrowserCatalog`、`VScreenCatalog` 为准。
