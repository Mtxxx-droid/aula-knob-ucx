#!/bin/zsh
# 安装：守护进程与状态文件沿用 ~/muse-exec 布局，knob.lua 进 Hammerspoon。
set -e
cd "$(dirname "$0")"
mkdir -p ~/muse-exec/out ~/.hammerspoon
cp osc-state.py knob-press.swift ~/muse-exec/
cp knob.lua ~/.hammerspoon/knob.lua
/usr/bin/swiftc -O -o ~/muse-exec/knob-press ~/muse-exec/knob-press.swift
echo '装好了。还差一步：在 ~/.hammerspoon/init.lua 里加一行 pcall(require, "knob")，然后重载 Hammerspoon。'
echo '前提：TotalMix 已开 Enable OSC Control / Remote 1（7001 收、9001 发、127.0.0.1），旋钮停在音量模式（Fn+短按切换，滚轮灯常亮）。'
