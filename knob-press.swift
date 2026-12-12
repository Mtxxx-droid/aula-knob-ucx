// 狼蛛 F3298 旋钮短按监听：短按发 Consumer Page usage 387 (0x183)，
// macOS 不映射成系统键，Hammerspoon 事件看不到，故用 IOHIDManager 直读接收器。
// 抓到短按就往触发文件追加一行，knob.lua 用 pathwatcher 收到后动作（现行：Mic2 增益 0/30dB 切换）。
import IOKit.hid
import Foundation

let triggerPath = NSHomeDirectory() + "/muse-exec/out/knob-press-trigger.txt"
var lastFire = Date.distantPast

let mgr = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
IOHIDManagerSetDeviceMatching(mgr, [kIOHIDVendorIDKey: 19530, kIOHIDProductIDKey: 36866] as CFDictionary)
let cb: IOHIDValueCallback = { _, _, _, value in
    let el = IOHIDValueGetElement(value)
    guard IOHIDElementGetUsagePage(el) == 12,
          IOHIDElementGetUsage(el) == 387,
          IOHIDValueGetIntegerValue(value) == 1 else { return }
    let now = Date()
    guard now.timeIntervalSince(lastFire) > 0.35 else { return }
    lastFire = now
    if !FileManager.default.fileExists(atPath: triggerPath) {
        FileManager.default.createFile(atPath: triggerPath, contents: nil)
    }
    if let fh = FileHandle(forWritingAtPath: triggerPath) {
        fh.seekToEndOfFile()
        fh.write("press \(now.timeIntervalSince1970)\n".data(using: .utf8)!)
        fh.closeFile()
    }
}
IOHIDManagerRegisterInputValueCallback(mgr, cb, nil)
IOHIDManagerScheduleWithRunLoop(mgr, CFRunLoopGetCurrent(), CFRunLoopMode.defaultMode.rawValue)
IOHIDManagerOpen(mgr, IOOptionBits(kIOHIDOptionsTypeNone))
CFRunLoopRun()
