# NUKE BOY 1.0 (73) · 源码和分发核查

该快照供独立构建及源码审查。尚未通过 TestFlight 分发核查。请勿将游戏、ROM、BIOS、存档或签名材料加入仓库。

## 街机子集

使用 [BUILD.md](BUILD.md) 的街机构建步骤。构建后执行的 [打包脚本](Arcade/pack-source.py) 从 131 个 arm64 目标文件的依赖表收集源文件和头文件，检查驱动表和自定义 Makefile。上游版本为 [libretro/FBNeo 0f5d20d](https://github.com/libretro/FBNeo/tree/0f5d20dc8d202b508f188aeb3a84da2467d95ac8)。历史版本字符串 0db1ffd 来自宿主仓库，现已固定以免受本地 Git 状态影响。

在应用的「隐私与开源声明」页导出 FBNeo-source.zip，或从 IPA 的 Payload/FJTX4Launcher.app/Web/legal 取出。在空目录解压，进入 Arcade，在装有 Xcode 的 Mac 上执行 `bash build-core.sh iphoneos`。输出为 iphoneos.a。不同的工具链可能改变结果。原始 FBNeo 许可按字节保留，阅读器支持其旧式编码。

此压缩包只覆盖街机核心。原生宿主见 NukeBoyRelease。Godot 等另行获取的依赖和重建步骤见 [DEVICE.md](DEVICE.md)。[FBNeo 许可](Arcade/reference/src/license.txt) 引用的旧 MAME 条款还有完整源码随附要求，尚未确认单独交付街机子集和链接宿主仓库足以覆盖静态链接产物。

## Wine 客户环境

1. 运行 `python3 Wine/fetch-inputs.py inputs` 后执行 `python3 Wine/fetch-inputs.py inputs --check`。116 项输入含 XZ 5.2.5、5.4.5 与 Zstandard 1.5.0、1.5.5。后两种库均存在两个版本。15.x 构建命令见 compile_tc15_x86。
2. 执行 `python3 Wine/fetch-inputs.py --graphics graphics-src`。按 [固定清单](Wine/graphics.json) 分别下载 Boxedwine、CNC-DDraw 和 psVoodoo。分别解压到独立目录，去掉顶层目录名。Boxedwine 的 tools/buildWine/filesystem_wine11.json 指定了源代码修订版、编译器和 tools/third_party 下的补丁。核对后再使用补丁，不要重复应用。WebGL 的八个 DLL 可用 tools/buildWine/webgl_filesystems.json 核对。
3. 对照 [Wine 清单](Wine/public-base.json) 核对 v59 上游归档和组装结果。辅助资料见 [重新链接记录](RELINK.md)。Tiny Core 的包字节匹配只能证明二进制出处，不能排除未记录的下游修改。特别注意 gst-libav 元数据与二进制版本冲突。历史复核不能替代对实际分发版本的核查。

## 尚未放行

[Apple 测试条款](https://www.apple.com/legal/internet-services/itunes/testflight/sren/terms.html) 对测试应用的复制、修改、反向工程和转交有限制。仍需解决这些条件与 [GPLv2 第 6、7 条](https://spdx.org/licenses/GPL-2.0-only.html)、[LGPLv2.1 第 6 条](https://spdx.org/licenses/LGPL-2.1-only.html) 的适用问题。自有代码例外只适用于列明的原生代码。不得把技术验证视为第三方授权。
