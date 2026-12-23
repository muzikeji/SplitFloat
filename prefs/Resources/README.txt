4.0.0 起设置面板改为 plist-only（无二进制）。
Root.plist 由 tools/linux-build/gen_plist_prefs.py 生成；bundle 内不含可执行文件，
Settings 用系统 PSListController 直接读 Root.plist，彻底避开 Linux 编译 arm64e
ObjC 二进制缺少 ptrauth 签名导致「点开即闪退」的问题。
prefs/SFRootListController.m 仍保留，供以后在 macOS + Apple 工具链下恢复自定义 UI。
