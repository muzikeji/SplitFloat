#!/usr/bin/env python3
"""生成纯 plist 设置面板（无任何二进制、不 dlopen 任何东西）。

为什么是「入口内联 items」这一种写法：
读 PreferenceLoader 源码（prefs.xm）得到的确切语义——
  * 入口没有 bundle 键 → detailClass = PLCustomListController，PLBundleKey = 入口所在目录；
  * PLCustomListController -specifiers 先看 PLAlternatePlistNameKey（实际拿不到），
    否则走 [super specifiers]；而 PSListController 的 loadSpecifiersFromPlistName:target:
    被 PreferenceLoader 加了钩子（prefs.xm 291 行）：
        result = %orig();  if (result.count == 0)  ->  SpecifiersFromPlist(self.specifier.properties, ...)
    也就是说：**入口 specifier 的 properties 里带 items，就会被当面板行渲染**。
所以把整张面板写进入口 plist 的 items 里，由系统 PSListController 渲染，
既不需要 bundle、也不需要 Root.plist，也就没有「载入软件包失败 / error with these preferences」这条路。

写入域与通知（与 SplitFloat.dylib 一致）：
  defaults         = com.muzikeji.splitfloat.prefs
  PostNotification = com.muzikeji.splitfloat.prefschanged
"""
import os, plistlib

ROOT = "/home/user/Doubao/chats/38461168474921986/SplitFloat"
OUT = os.path.join(ROOT, "layout/Library/PreferenceLoader/Preferences")
DOMAIN = "com.muzikeji.splitfloat.prefs"
NOTIFY = "com.muzikeji.splitfloat.prefschanged"
VER = "5.0.7"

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


items = []

# ── 1. 唤出 ────────────────────────────────────────────────
items.append(group("唤出",
                   "把手和手势至少留一个。关掉把手会退成几乎看不见的小点，仍可点开。改动即时生效。"))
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
items.append(sw("⌨️  搜索框点不动时回桌面调键盘", "SFPickerAutoHomeForKeyboard", True))

# ── 2. 小窗 ────────────────────────────────────────────────
items.append(group("小窗",
                   "宽度只影响之后新开的小窗；已经开着的小窗拖右下角斜箭头即可等比缩放。"))
items.append(sl("↔️  宽度占屏比", "SFWindowWidthRatio", 0.62, 0.3, 0.95))
items.append(sw("🪟  键盘 / 相机独立图层", "SFEnableExternalLayerWindow", True))
items.append(sw("⬆️  小窗压过一切", "SFHighWindowLevel", False))
items.append(sw("❌  关闭小窗时结束 App", "SFKillAppOnClose", False))
items.append(multi("🗂  最多同时小窗", "SFMaxWindows", ["3 个", "4 个", "5 个"], [3, 4, 5], 5))
items.append(multi("📍  收纳图标位置", "SFMinimizeTopRight",
                   ["右上角", "左上角"], [1, 0], 1))

# ── 3. 缩小图标 ────────────────────────────────────────────
items.append(group("缩小图标",
                   "收纳后图标从屏幕上消失，不挡别的 App；点把手打开面板，被收起的 App 排在最上面一条。"))
items.append(sl("🔍  图标大小", "SFMinimizedIconSize", 52, 36, 84))
items.append(multi("⏱  无操作自动收纳", "SFMinimizedIconAutoHideDelay",
                   ["关", "1 秒", "5 秒", "10 秒", "30 秒", "60 秒", "自定义"],
                   [0, 1, 5, 10, 30, 60, -1], 10))
items.append(sl("⌛  自定义收纳秒数", "SFMinimizedIconAutoHideCustom", 15, 1, 300))

# ── 4. 手势说明 ────────────────────────────────────────────
items.append(group("玩法与手势",
                   "把手：点一下打开 App 面板，长按直接进设置。\n"
                   "桌面：多指双击打开 App 面板，长按任意图标选「悬浮启动」。\n\n"
                   "小窗上：顶部细条轻点切回全屏 · 拖动移动 · 右上角 × 收成图标 · "
                   "任意处按下置顶 · 底部上划超过一半关闭 · 右下角斜箭头等比缩放 · 双指长按关闭。\n\n"
                   "收纳图标：上下拖动挪位置 · 轻点还原 · 长按关闭。"))

# ── 5. 关于 ────────────────────────────────────────────────
items.append(group("关于 MuziSplit",
                   "版本 %s   面板由系统原生渲染（无自定义代码，不会崩）\n"
                   "设置文件 /var/mobile/Library/Preferences/%s.plist\n"
                   "日志 /var/mobile/Library/Caches/SplitFloat.log" % (VER, DOMAIN)))

entry = {
    "cell": "PSLinkCell",
    "label": "MuziSplit",
    "icon": "/Library/PreferenceLoader/Preferences/MuziSplit.png",
    "items": items,
}

with open(os.path.join(OUT, "SplitFloat.plist"), "wb") as f:
    plistlib.dump(entry, f, sort_keys=False)

# 入口目录里不能再留 Root.plist：它没有 cell 会被当成条目，且会干扰兜底加载
stale = os.path.join(OUT, "Root.plist")
if os.path.exists(stale):
    os.remove(stale)

print("rows:", len([i for i in items if i.get("key")]), "->", os.path.join(OUT, "SplitFloat.plist"))
