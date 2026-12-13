# NUKE BOY

iOS 离线游戏启动器 · 源码快照 1.0 (71)

提供游戏库、导入管理、竖屏掌机、虚拟键盘与触摸板，以及 PC、FC 和街机运行环境的集成代码。请仅使用有权使用的本地文件。本仓库不提供游戏、ROM、BIOS、存档或下载入口。

## 源码范围

- [iOS 启动器](NukeBoyRelease/FJTX4Launcher) 包括 Swift、原生桥接及 Web 交互层。Xcode 项目已移除开发团队配置。
- [街机变更](Arcade) 包括 FBNeo 构建规则、再生成的驱动列表和游戏名称索引。名称索引只含元数据。
- [PC 核心](Boxedwine) 提供上游基线、工作区补丁和新增源码。详见 [构建说明](BUILD.md)。
- [Wine](Wine) 记录媒体依赖和校验值。DirectSound 补丁见 Loading59/LinuxBuild。MPEG 与 WMA 适配分别见 MPEG1Fix 和 San9WmaDecoder。

这是开发源码快照。未附运行时二进制、Godot 和 MoltenVK 模板、界面美术或签名材料，克隆后暂不能直接生成完整应用。两套 WASM 已用公开配方独立重建。Tiny Core 基础库及重新链接流程仍在核验。此快照不作为完整对应源码交付声明或 TestFlight 发行公告。

## 授权

项目自有启动器代码采用 [GPL-2.0-or-later](LICENSE)。仅指定原生文件的原创部分适用 [FBNeo 链接例外](Arcade/EXCEPTION.txt)。该例外不覆盖 Web 代码和第三方组件。第三方代码保留各自的版权和条款，详见[组件声明](NukeBoyRelease/FJTX4Launcher/Web/legal)。

FBNeo 原始材料适用[单独许可](Arcade/reference/src/license.txt)。包含该核心的项目不可牟利或为项目募捐，修改须公开。请在分发前独立检查所有依赖的许可条件。

## 组件源码及重新链接

[源码清单与复现步骤](RELINK.md) 提供固定版本的源码获取、哈希检查、WMA 解码器重新链接和 Wine 共享库替换测试。可单独验证这些组件。完整应用仍需补齐其余依赖和构建输入。
