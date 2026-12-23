#!/usr/bin/env python3
"""生成纯 plist 设置面板（无任何二进制）。

为什么这么做：设置面板的二进制由 Linux 工具链编译，真机上 Arch/指针认证对不上，
点开就是「未能载入软件包 / 一闪退」。这里彻底不放可执行文件，改用系统的
PSListController 渲染声明式 plist——代码全是 Apple 自己的，不可能崩。

面板文件放在 /Library/PreferenceLoader/Preferences/Root.plist：
PreferenceLoader 对「没有 bundle 键的入口」会创建 PLCustomListController，
并从入口所在目录加载 Root.plist。

写入域与通知：
  defaults         = com.muzikeji.splitfloat.prefs
  PostNotification = com.muzikeji.splitfloat.prefschanged
"""
import os, plistlib

ROOT = "/home/user/Doubao/chats/38461168474921986/SplitFloat"
OUT = os.path.join(ROOT, "layout/Library/PreferenceLoader/Preferences")
DOMAIN = "com.muzikeji.splitfloat.prefs"
NOTIFY = "com.muzikeji.splitfloat.prefschanged"
VER = "5.0.5"

os.makedirs(OUT, exist_ok=True)


def row(label, key, cell, **kw):
    s = {"cell": cell, "label": label, "key": key,
         "defaults": DOMAIN, "PostNotification": NOTIFY}
    s.update(kw)
    return s


def group(title=None, footer=None):
    s = {"cell": "PSGroupSpecifier"}
    if title:
        s["label"] = title
    if footer:
        s["footerText"] = footer
    return s


def sw(label, key, default):
    return row(label, key, "PSSwitchCell", default=default)


def sl(label, key, default, lo, hi):
    return row(label, key, "PSSliderCell", default=default, min=lo, max=hi, showValue=True)


def multi(label, key, titles, values, default):
    return row(label, key, "PSMultiValueSpecifier",
               titles=titles, values=values, default=default)


GESTURE = (
    "点右缘把手 → App 面板；长按把手 → 直接进设置。\n"
    "桌面多指双击 → App 面板；桌面长按任意图标 → 「悬浮启动」。\n\n"
    "小窗上：顶部细条轻点切回全屏 · 拖动移动 · 右上角 × 缩成图标 · "
    "卡片任意位置按下置顶 · 底部上划超过一半关闭 · 右下角斜箭头等比缩放 · 双指长按关闭。\n\n"
    "缩小的图标：上下拖动挪位置 · 轻点还原 · 长按关闭。"
)

items = []

items.append(group("唤出方式",
                   "把手和手势至少留一个：把手全关时会退成几乎看不见的小点，仍可点开。改动即时生效。"))
items.append(sw("🔘  右缘把手", "SFEnableEdgeHandle", True))
items.append(sl("🎚  把手透明度", "SFEdgeHandleAlpha", 0.35, 0.05, 1.0))
items.append(multi("🎨  把手颜色", "SFEdgeHandleColor",
                   ["白", "灰", "蓝", "绿", "黄"],
                   ["#FFFFFF", "#C8C8C8", "#3C9DFF", "#38D39F", "#FFCC33"],
                   "#FFFFFF"))
items.append(sw("✋  桌面多指双击唤起", "SFEnableSummonGesture", True))
items.append(multi("☝️  手指数", "SFSummonTouchCount",
                   ["两指", "三指", "四指"], [2, 3, 4], 3))
items.append(sw("📱  图标长按「悬浮启动」", "SFEnableIconMenu", True))
items.append(sw("🔗  URL Schemes 唤起也走浮窗", "SFURLSchemeFloating", True))
items.append(sw("⌨️  搜索框点不动时自动回桌面调键盘", "SFPickerAutoHomeForKeyboard", True))

items.append(group("小窗",
                   "只影响之后新开的小窗；已有小窗拖右下角即可等比例缩放。"))
items.append(sl("↔️  宽度占屏比", "SFWindowWidthRatio", 0.62, 0.3, 0.95))
items.append(sw("🪟  键盘 / 相机独立图层", "SFEnableExternalLayerWindow", True))
items.append(sw("⬆️  小窗压过一切（会挡住授权弹窗）", "SFHighWindowLevel", False))
items.append(sw("❌  关闭小窗时结束 App", "SFKillAppOnClose", False))
items.append(multi("🗂  最多同时小窗", "SFMaxWindows", ["3 个", "4 个", "5 个"], [3, 4, 5], 5))
items.append(multi("📍  缩小时的图标位置", "SFMinimizeTopRight",
                   ["右上角", "左上角"], [1, 0], 1))

items.append(group("缩小图标",
                   "收纳后图标从屏幕上消失，不再挡着别的 App；点把手打开面板，被收起的 App 排在最上面一条。"))
items.append(sl("🔍  图标大小", "SFMinimizedIconSize", 52, 36, 84))
items.append(multi("⏱  无操作自动收纳", "SFMinimizedIconAutoHideDelay",
                   ["关", "1 秒", "5 秒", "10 秒", "30 秒", "60 秒", "自定义"],
                   [0, 1, 5, 10, 30, 60, -1], 10))
items.append(sl("⌛  自定义收纳秒数", "SFMinimizedIconAutoHideCustom", 15, 1, 300))

items.append(group("玩法与手势", GESTURE))

items.append(group("关于 MuziSplit",
                   "版本 %s · 面板为系统原生声明式布局（无自定义代码）\n"
                   "设置文件：/var/mobile/Library/Preferences/%s.plist\n"
                   "日志：/var/mobile/Library/Caches/SplitFloat.log" % (VER, DOMAIN)))

root = {"title": "MuziSplit", "items": items}
with open(os.path.join(OUT, "Root.plist"), "wb") as f:
    plistlib.dump(root, f, sort_keys=False)

entry = {"entry": {"cell": "PSLinkCell",
                   "label": "MuziSplit",
                   "icon": "/Library/PreferenceLoader/Preferences/MuziSplit.png"}}
with open(os.path.join(OUT, "SplitFloat.plist"), "wb") as f:
    plistlib.dump(entry, f, sort_keys=False)

print("rows:", len([i for i in items if i.get("key")]))
print("out:", OUT)
