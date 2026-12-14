# 许可、来源和发布边界

本项目公开提供源代码和个人设备开发指南。当前没有 TestFlight、App Store 或 GitHub IPA 发行版供下载。仓库中的 GPL 只覆盖按该许可发布的代码，不能据此推断其他组件、字体或美术资源都按 GPL 授权。

## 组件索引

| 模块 | 本项目采用的许可和核对入口 |
|---|---|
| 启动器自有代码 | [GPL-2.0-or-later](LICENSE)。仅标注的自有原生文件适用 [FBNeo 链接例外](Arcade/EXCEPTION.txt)，不改变第三方权利 |
| FBNeo | [原文](Arcade/reference/src/license.txt) 和 [依赖声明](NukeBoyRelease/FJTX4Launcher/Web/legal/Arcade-Dependencies.txt)。包括非商业、不得为使用本核心的项目募捐、公开修改、保留声明和历史 MAME 源码交付要求 |
| PC | [Boxedwine](Boxedwine/LICENSE)、[Wine](NukeBoyRelease/FJTX4Launcher/Web/legal/Wine-LGPL-2.1.txt) 及 [运行库许可索引](NukeBoyRelease/FJTX4Launcher/Web/legal/Runtime-Licenses.txt)。注意独立媒体组件及图形适配库有各自条款 |
| FC | [JSNES 的 Apache-2.0 许可](NukeBoyRelease/FJTX4Launcher/Web/legal/JSNES-Apache-2.0.txt)。本地快照包含 Mapper 74 变更 |
| GBA | [GBA.js 的 BSD 两条款许可](NukeBoyRelease/FJTX4Launcher/Web/gba/COPYING)。运行时由用户提供合法 BIOS |
| 原生引擎 | [Godot 许可](NukeBoyRelease/FJTX4Launcher/Web/legal/Godot-LICENSE.txt)、[第三方版权](NukeBoyRelease/FJTX4Launcher/Web/legal/Godot-COPYRIGHT.txt)、[MoltenVK](NukeBoyRelease/FJTX4Launcher/Web/legal/MoltenVK-Apache-2.0.txt) |
| 声音、字体及其他依赖 | [汇总说明](NukeBoyRelease/FJTX4Launcher/Web/legal/Third-Party-Notices.txt) 和 [各项原文](NukeBoyRelease/FJTX4Launcher/Web/legal) |

## 如何核对自己的构建

从仓库根目录操作。以下命令会下载额外的历史资料，正常个人安装无需全部执行。校验的是文件内容和固定来源。编译输出与上游源码之间的对应关系仍需独立验证。

```bash
python3 Wine/fetch-inputs.py inputs
python3 Wine/fetch-inputs.py inputs --check
python3 Wine/fetch-inputs.py graphics-src --graphics
python3 Wine/fetch-inputs.py graphics-src --graphics --check
python3 Wine/notices.py inputs "$BASE/runtime-notices.txt"
cmp "$BASE/runtime-notices.txt" NukeBoyRelease/FJTX4Launcher/Web/legal/Runtime-Licenses.txt
```

BASE 取自[安装教程](INSTALL.zh-CN.md)，应是自己的工作目录。核对 WMA 库和 Wine 客体库的替换、链接及验证步骤见 [RELINK.md](RELINK.md)。

在应用的「隐私与开源声明」中可以导出 FBNeo-source.zip。可把它送到自己的 Mac，在全新目录解压，进入 Arcade 执行 `bash build-core.sh iphoneos`。子集构建使用包内已有的 iphoneos 源码目录，无需另取上游归档。归档所附 dependencies.json 列出各目标文件所用的非系统源码及头文件。这个压缩包仅覆盖街机子集。

## 对外发布前

- 记录具体 Git 提交、上游版本、补丁、构建参数、源码交付方式及核验结果。清单和脚本不能代替许可证要求的完整对应源码。
- 若修改源码，保留原作者通知，记录变更，并重新检查许可、源码及替换库的可用性。不得发布个人密钥、描述文件、设备标识、游戏、ROM、BIOS 或存档。
- [第 73 版复核](SOURCE73.md) 记录了尚未解决的 Wine 历史组件和 FBNeo 组合程序问题。即使是免费或未签名的二进制也必须另行检查分发权限。
- 根据 [Apple 开发者协议第 7.6 节](https://developer.apple.com/support/terms/apple-developer-program-license-agreement/)，没有适用授权时，不能把公开提供未签名 IPA 当成默认允许的分发方式。此项目不通过工作流自动上传安装包。
