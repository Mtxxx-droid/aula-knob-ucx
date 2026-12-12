# 狼蛛旋钮控声卡（AULA Knob → RME UCX）

用狼蛛（AULA）F3298 带屏三模键盘右上角的旋钮，在 macOS 上全局控制 RME Fireface UCX 声卡：

- **旋转旋钮**：调 TotalMix FX 硬件输出 AN 1/2 推子（外置音箱音量），每格 1.5 dB，上限钳在 0 dB 防爆音，屏幕弹出 dB 数。
- **短按旋钮**：48V 幻象电源保持常开，切换 Mic 2 增益 0 ↔ 30 dB 实现即时开/关麦（开关 48V 有延迟，不利快速开录），屏幕只显示「Mic 2 开/关」。
- 后备键：Fn+F11/F12 同旋转，Fn+F10 同短按。

> 这是为个人场景打的**底子**（2026-12-12 在 Mac mini 上实测跑通），暂未做通用化优化，后续可在此基础上拓展（换键盘、换声卡通道、换动作映射等）。

## 硬件与前提

- 键盘：狼蛛 AULA F3298（2.4G/蓝牙/有线三模带屏硅胶键盘，F98 Pro 家族），经 2.4G 接收器连接（接收器报 DaKai Dongle，VID 19530 / PID 36866）。注意不是 F99 Pro——F99 的「长按旋钮切办公模式」说明不适用本键盘。
- 旋钮模式切换：**按住 Fn 再短按旋钮**，在调音量/调灯光（屏幕）间切换；滚轮灯常亮 = 音量模式，本项目须停在音量模式。
- 声卡：RME Fireface UCX，TotalMix FX 1.991（legacy/classic OSC）。TotalMix 里开启 Enable OSC Control、Remote 1 In Use，Incoming UDP 7001、Outgoing 9001、主机 127.0.0.1。UCX 不支持 macOS 系统音量键，所以必须走 OSC 翻译路线。
- macOS + Hammerspoon（需辅助功能权限）。

## 原理

三条信号链拼起来的：

1. **旋转**：音量模式下旋钮发标准 Consumer 音量键（usage 233/234），macOS 把它变成系统键事件。`knob.lua` 用 Hammerspoon eventtap 全局拦截 SOUND_UP/DOWN（及 MUTE/PLAY 作后备键），吞掉原信号，按 TotalMix 推子曲线换算 dB 步进，经 OSC（UDP 7001）发 `/1/volume1` 调 AN 1/2 硬件输出推子。
2. **短按**：短按发的是 Consumer Page **usage 387（0x183）**，macOS 不映射成系统键，Hammerspoon 事件层完全看不到（只唤醒键盘小屏幕）。所以用一个 Swift 小进程 `knob-press` 以 IOHIDManager 直读接收器 HID，抓到 usage 387 就往触发文件追加一行，`knob.lua` 用 pathwatcher 收到后执行动作：切输入行、保 48V 常开、发 `/1/micgain2` 切换增益（30 dB = 0.461538 = 30/65）。
3. **状态回送**：Hammerspoon 的 UDP 回调拿不到含 `\0` 的二进制 OSC 包，故用 Python 小进程 `osc-state.py` 监听 UDP 9001 收 TotalMix 回送，把推子/48V/增益真实值写进状态文件，`knob.lua` 每次动作前读它同步，避免与 TotalMix 界面手动调整脱节。

两个实测踩坑（已在代码里守卫）：

- pathwatcher 在 Hammerspoon 加载时可能误触发一次——只认触发**文件大小变大**才动作。
- 状态文件里的旧值会覆盖刚设的新值，导致切换永远朝一个方向（异步回送是过去的快照，迟到的旧回送会在时间守卫过期后把本地新状态盖回去）——gain 状态只在启动同步时采纳一次（gainSetAt==0 才读），之后以本地状态为准、永不被回送覆盖；推子/48V 用 setAt 时间守卫。OSC 切 bus 后延迟 0.15/0.35 秒重发目标值，避免在错误 bus 上下文里被丢弃。代价：手动在 TotalMix 里改 gain 后本地状态会脱节，重启 Hammerspoon 重新同步。

## 场景族

凡是「输入设备的某个动作 macOS 不认识 / 目标设备不支持系统控制」都能套这个骨架：

- 带旋钮/滚轮的键盘、宏键盘、MIDI 控制器 → 声卡推子、增益、静音、幻象电源；
- 任何发 Consumer usage 的设备 → 任何接受 OSC/MIDI/HTTP 的软件或硬件；
- 系统键拦截翻译：把音量/播放键全局改成别的功能（按前台软件分发亦可，本项目前一版就是 Cubase 走时间线、浏览器滚动、修图缩放）。

## 路径变体

- **换动作**：改 `knob.lua` 里 `pressPhantom()` / `turnVolume()` 发的 OSC 地址即可（如换通道、换成推子静音、换成 48V 本身开关——本项目第一版短按就是切 48V）。
- **换键盘**：先用 IOHIDManager 探针确认短按/旋转的 usage 与接收器 VID/PID，再改 `knob-press.swift` 的匹配条件；若键盘短按发的是标准静音/播放键，则连 Swift 进程都不需要，eventtap 直接绑。
- **换声卡/软件**：TotalMix legacy OSC 是 bank/bus 上下文式（动作前先发 `/1/busOutput` 或 `/1/busInput` + `/setBankStart`）；Global OSC 或其他设备的地址体系不同，换发送层即可，拦截与状态同步骨架不变。
- **状态通道**：触发文件 + pathwatcher 是最简跨进程信号；也可换成本地 UDP/Unix socket，代价是处理二进制包与连接管理。

## 失效边界

- 键盘型号/固件批次不同，旋钮模式切换方式与短按 usage 可能不同——先探针实测，不要照抄说明书（本项目最初误认 F99 Pro、长按切换白试一晚）。
- 旋钮不在音量模式时旋转只调灯光/屏幕，电脑收不到信号；有线模式在本机实测键盘不被识别，保持 2.4G。
- TotalMix 版本升级到 Global OSC 后地址体系变化，legacy 地址失效，须重做发送层。
- 状态同步依赖回送端口 9001 独占与状态文件；守护进程被杀后状态会 stale，靠 setAt 守卫只能挡短时覆盖，长时脱节须重启 Hammerspoon 重新同步。
- 增益/推子数值（0 dB = 0.817204、30 dB 增益 = 0.461538）是 UCX + TotalMix 1.991 实测值，换设备须重新标定。

## 文件

| 文件 | 作用 |
| --- | --- |
| `knob.lua` | Hammerspoon 模块：拦截系统键、OSC 发送、状态同步、HUD、拉起两个守护进程 |
| `knob-press.swift` | IOHIDManager 直读旋钮短按（usage 387），写触发文件 |
| `osc-state.py` | 监听 TotalMix OSC 回送（UDP 9001），写状态文件 |
| `install.sh` | 安装到 `~/muse-exec/` + `~/.hammerspoon/` 并编译 knob-press |

## 安装

```sh
./install.sh
```

然后在 `~/.hammerspoon/init.lua` 加一行 `pcall(require, "knob")`，重载 Hammerspoon。路径沿用作者本机布局（`~/muse-exec/` 放守护进程与状态/触发文件，`out/` 子目录放日志与状态），改路径须同步改三个文件里的常量。

## 许可

MIT
