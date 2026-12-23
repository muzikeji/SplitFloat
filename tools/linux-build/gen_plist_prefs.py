#!/usr/bin/env python3
# 生成 plist-only 设置面板：Root.plist + Info.plist + 图标
# 为什么走声明式：bundle 内不再有可执行文件，Settings 用系统自带的 PSListController
# 读 Root.plist，完全绕开 Linux 编译 arm64e ObjC 二进制的签名问题（点开必崩的根因）。
import os, plistlib
from PIL import Image, ImageDraw

OUT = "/home/user/Doubao/chats/38461168474921986/SplitFloat/prefs/Resources"
os.makedirs(OUT, exist_ok=True)

DOMAIN = "com.muzikeji.splitfloat.prefs"
NOTIFY = "com.muzikeji.splitfloat.prefschanged"
VER = "4.0.0"

# ---------- 图标 ----------
def icon(name, color, kind):
    S = 116
    img = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)
    d.rounded_rectangle([2, 2, S - 3, S - 3], radius=26, fill=color)
    w = 7
    W = (255, 255, 255, 255)
    if kind == "handle":          # 屏幕 + 右缘把手
        d.rounded_rectangle([26, 22, 74, 94], radius=8, outline=W, width=w)
        d.rounded_rectangle([78, 44, 92, 72], radius=6, fill=W)
    elif kind == "hand":          # 三点（多指）
        for cx in (34, 58, 82):
            d.ellipse([cx - 9, 49, cx + 9, 67], fill=W)
    elif kind == "window":        # 两个叠放小窗
        d.rounded_rectangle([22, 30, 70, 82], radius=8, outline=W, width=w)
        d.rounded_rectangle([46, 46, 94, 92], radius=8, fill=color, outline=W, width=w)
    elif kind == "mini":          # 缩成小方块 + 箭头
        d.rounded_rectangle([26, 26, 60, 60], radius=8, outline=W, width=w)
        d.line([60, 82, 86, 56], fill=W, width=w)
        d.polygon([(92, 50), (92, 66), (76, 62)], fill=W)
    elif kind == "link":          # 链环
        d.arc([24, 44, 66, 86], 40, 320, fill=W, width=w)
        d.arc([50, 30, 92, 72], 130, 400, fill=W, width=w)
    elif kind == "info":          # i
        d.ellipse([22, 22, 94, 94], outline=W, width=w)
        d.ellipse([54, 40, 62, 48], fill=W)
        d.rounded_rectangle([54, 56, 62, 82], radius=4, fill=W)
    elif kind == "reset":
        d.arc([24, 24, 92, 92], 30, 330, fill=W, width=w)
        d.polygon([(92, 30), (92, 54), (70, 46)], fill=W)
    img = img.resize((58, 58), Image.LANCZOS)
    p = os.path.join(OUT, name + ".png")
    img.save(p)
    return name + ".png"

ICONS = {
    "handle": icon("sf_handle", (60, 157, 255, 255), "handle"),
    "hand":   icon("sf_hand", (56, 211, 159, 255), "hand"),
    "window": icon("sf_window", (91, 141, 232, 255), "window"),
    "mini":   icon("sf_mini", (255, 159, 10, 255), "mini"),
    "link":   icon("sf_link", (140, 124, 255, 255), "link"),
    "info":   icon("sf_info", (142, 142, 147, 255), "info"),
}

def base(label, key=None, cell="PSSwitchCell", icon_name=None, **kw):
    s = {"cell": cell, "label": label, "defaults": DOMAIN}
    if key:
        s["key"] = key
        s["PostNotification"] = NOTIFY
    if icon_name:
        s["icon"] = ICONS[icon_name]
    s.update(kw)
    return s

def group(title=None, footer=None):
    s = {"cell": "PSGroupSpecifier"}
    if title:
        s["label"] = title
    if footer:
        s["footerText"] = footer
    return s

def switch(label, key, default, icon_name=None):
    return base(label, key, "PSSwitchCell", icon_name, default=default)

def slider(label, key, default, lo, hi, icon_name=None):
    return base(label, key, "PSSliderCell", icon_name,
                default=default, min=lo, max=hi, showValue=True)

def multi(label, key, titles, values, default, icon_name=None):
    return base(label, key, "PSMultiValueSpecifier", icon_name,
                titles=titles, values=values, default=default)

GESTURE = (
    "唤出\n"
    "· 点屏幕右缘把手 → App 面板（长按把手直达设置）\n"
    "· 桌面多指双击 → App 面板\n"
    "· 桌面长按任意 App 图标 → 「悬浮启动」\n\n"
    "小窗上\n"
    "· 顶部细条轻点 → 切回原生全屏；拖动 → 移动\n"
    "· 右上角 × → 缩成图标\n"
    "· 卡片任意位置按下 → 立刻置顶\n"
    "· 底部上划超过一半 → 关闭（跟手，不用松手）\n"
    "· 右下角斜箭头拖动 → 等比例缩放\n"
    "· 双指长按 → 直接关闭\n\n"
    "缩小后的图标\n"
    "· 上下拖动 → 挪位置；轻点 → 还原；长按 → 关闭"
)

items = []

items.append(group("唤出方式",
    "把手和手势至少留一个：把手全关时会退成几乎看不见的小点，仍可点开。改动即时生效。"))
items.append(switch("右缘把手", "SFEnableEdgeHandle", True, "handle"))
items.append(slider("把手透明度", "SFEdgeHandleAlpha", 0.35, 0.05, 1.0, "handle"))
items.append(multi("把手颜色", "SFEdgeHandleColor",
                   ["白", "灰", "蓝", "绿", "黄"],
                   ["#FFFFFF", "#C8C8C8", "#3C9DFF", "#38D39F", "#FFCC33"],
                   "#FFFFFF", "handle"))
items.append(switch("桌面多指双击唤起", "SFEnableSummonGesture", True, "hand"))
items.append(multi("手指数", "SFSummonTouchCount",
                   ["两指", "三指", "四指"], [2, 3, 4], 3, "hand"))
items.append(switch("图标长按「悬浮启动」", "SFEnableIconMenu", True, "hand"))
items.append(switch("URL Schemes 唤起也走浮窗", "SFURLSchemeFloating", True, "link"))
items.append(switch("点搜索框自动回桌面调键盘", "SFPickerAutoHomeForKeyboard", True, "link"))

items.append(group("小窗",
    "只影响之后新开的小窗；已有小窗拖右下角即可等比例缩放。"))
items.append(slider("宽度占屏比", "SFWindowWidthRatio", 0.62, 0.3, 0.95, "window"))
items.append(switch("键盘 / 相机独立图层", "SFEnableExternalLayerWindow", True, "window"))
items.append(switch("小窗压过一切（会挡住授权弹窗）", "SFHighWindowLevel", False, "window"))
items.append(switch("关闭小窗时结束 App", "SFKillAppOnClose", False, "window"))
items.append(multi("最多同时小窗", "SFMaxWindows",
                   ["3 个", "4 个", "5 个"], [3, 4, 5], 5, "window"))
items.append(multi("缩小时的图标位置", "SFMinimizeTopRight",
                   ["右上角", "左上角"], [1, 0], 1, "mini"))

items.append(group("缩小图标",
    "收纳后图标从屏幕上消失，不再挡着别的 App；点右缘把手打开面板，被收起的 App 排在最上面一条。"))
items.append(slider("图标大小", "SFMinimizedIconSize", 52, 36, 84, "mini"))
items.append(multi("无操作自动收纳", "SFMinimizedIconAutoHideDelay",
                   ["关", "1 秒", "5 秒", "10 秒", "30 秒", "60 秒", "自定义"],
                   [0, 1, 5, 10, 30, 60, -1], 10, "mini"))
items.append(slider("自定义收纳秒数", "SFMinimizedIconAutoHideCustom", 15, 1, 300, "mini"))

items.append(group("玩法与手势", GESTURE))
items.append(group("关于 MuziSplit",
    "版本 %s\n设置文件：/var/mobile/Library/Preferences/%s.plist\n"
    "日志：/var/mobile/Library/Caches/SplitFloat.log\n\n"
    "面板为系统原生声明式布局（模块化分组卡片，无自定义代码），"
    "升级时会清空旧设置、回到默认值。" % (VER, DOMAIN)))

root = {"title": "MuziSplit", "items": items}
with open(os.path.join(OUT, "Root.plist"), "wb") as f:
    plistlib.dump(root, f, sort_keys=False)

info = {
    "CFBundleDevelopmentRegion": "zh_CN",
    "CFBundleDisplayName": "MuziSplit",
    "CFBundleIdentifier": DOMAIN,
    "CFBundleInfoDictionaryVersion": "6.0",
    "CFBundleName": "MuziSplit",
    "CFBundlePackageType": "BNDL",
    "CFBundleShortVersionString": VER,
    "CFBundleVersion": VER,
}
with open(os.path.join(OUT, "Info.plist"), "wb") as f:
    plistlib.dump(info, f)

# PreferenceLoader 入口：不带 isController，detail=Root → 系统 PSListController 读 Root.plist
entry = {"entry": {"cell": "PSLinkCell", "label": "MuziSplit",
                   "bundle": "SplitFloatPrefs", "detail": "Root"}}
pl_path = "/home/user/Doubao/chats/38461168474921986/SplitFloat/layout/Library/PreferenceLoader/Preferences/SplitFloat.plist"
os.makedirs(os.path.dirname(pl_path), exist_ok=True)
with open(pl_path, "wb") as f:
    plistlib.dump(entry, f)

print("rows:", len(items))
