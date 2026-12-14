# 在自己的 iPhone 或 iPad 上编译、签名和安装 NUKE BOY

适用于 1.0（73）完整源码。保留 PC、FC、GBA、街机以及 Godot 运行环境。初次构建分为 Mac 准备、Linux 交叉编译、Mac 签名三段。以后只调整 Swift 界面，或为同一设备续签，可以直接看第 6、7 节。

**安装不需要下载任何游戏或 BIOS。** 首次启动看到空游戏库是正常结果。请只导入自己有权使用的内容。仓库不托管 IPA、签名证书或游戏文件。

## 1. 准备工作

| 环境 | 本项目的验证基线 |
|---|---|
| Mac | Apple Silicon、完整 Xcode 27.2 与 iOS 27.2 SDK、Python 3.13、Git、curl、make、Perl、Node.js |
| Linux | 独立 Debian 12 arm64 构建环境，有 sudo 权限。仅编译给 Boxedwine 使用的 i686 库 |
| 设备 | 真机 arm64，部署目标 iOS 17.0。Xcode 必须支持设备当前系统 |
| Apple 账号 | 在 Xcode 的 Settings → Apple Accounts 登录个人账号或开发者团队账号 |

在 Xcode 首次启动时完成组件安装。打开 Settings → Locations，选择对应的 Command Line Tools。终端检查环境。

```bash
uname -m
xcodebuild -version
xcrun --sdk iphoneos --show-sdk-version
python3.13 --version
git --version
node --version
df -h "$HOME"
```

以下命令在同一个终端执行。工作路径不要含空格。每个代码块执行成功再继续，出现错误先看第 8 节。首次获取上游和 SDK 会联网。若已有同名工作目录，先换一个新路径。

```bash
export BASE="$HOME/NukeBoy-73"
mkdir -p "$BASE"
git clone https://github.com/kveinjay-google/Nuke-Boy.git "$BASE/source"
cd "$BASE/source"
export ROOT="$PWD"
git rev-parse HEAD
python3.13 -m venv .venv
source .venv/bin/activate
python3 -m pip install 'scons==4.11.1' 'PySquashfsImage==0.9.0' 'pyelftools==0.33'
python3 Validation71/fetch-device.py
python3 Validation71/fetch-device.py --check
```

最后应有 4 条 Verified，分别对应 FBNeo、FFmpeg 6.1.2、Wine、Godot。下载程序按 SHA-256 验证，不会用新文件覆盖校验失败的旧文件。它只取构建所需的四份输入。完整历史许可核对另见 [SOURCE73.md](SOURCE73.md)。

## 2. Mac 上准备两个 PC 核心和音频组件

下列命令从仓库根目录运行。Emscripten 必须安装在仓库的 emsdk 目录。构建输出放在仓库外的两个新目录，脚本自行创建它们。

```bash
cd "$ROOT"
git clone https://github.com/emscripten-core/emsdk.git emsdk
git -C emsdk checkout --detach a7c808831a666cc903fedb906c171a718cd97341
./emsdk/emsdk install 5.0.7
./emsdk/emsdk activate 5.0.7
source emsdk/emsdk_env.sh
source .venv/bin/activate
emcc --version
git clone https://github.com/danoon2/Boxedwine.git Boxedwine-upstream
git -C Boxedwine-upstream cat-file -t "$(cat Boxedwine/BASE)"
export GENERIC="$BASE/pc-generic"
export SAN11="$BASE/pc-san11"
bash Boxedwine/build.sh Boxedwine-upstream "$GENERIC" generic
bash Boxedwine/build.sh Boxedwine-upstream "$SAN11" san11
tar xf inputs/upstream/ffmpeg-6.1.2.tar.xz -C San9WmaDecoder
bash San9WmaDecoder/build-ffmpeg.sh
bash San9WmaDecoder/build-adapter.sh
python3 Wine/x11/fetch.py
```

cat-file 应显示 commit。两个 PC 构建各生成 boxedwine.js 和 boxedwine.wasm。专用版复制到应用时会加上 -san11。哈希见 [Boxedwine/sha256.json](Boxedwine/sha256.json)。请在独立目录做 [LGPL 替换测试](RELINK.md)，避免覆盖正常构建。

## 3. Linux 上编译 DirectSound 和 X11

可以用已有的 Debian 12 arm64 主机。下例通过 SSH 传输文件，先把 LINUX 的示例换成自己的用户名和主机地址。也可通过共享文件夹传输相同的目录。不要把证书、Apple 账号或密钥传给 Linux。

**在 Mac 上执行**

```bash
cd "$ROOT"
export LINUX='builder@your-debian-host'
ssh "$LINUX" 'mkdir -p nuke73/Loading59 nuke73/Wine'
scp -r Loading59/LinuxBuild "$LINUX:nuke73/Loading59/"
scp -r Wine/x11 "$LINUX:nuke73/Wine/"
ssh "$LINUX"
```

**在 Linux 上执行**

确认 dpkg 显示 arm64。先阅读 compile.sh，它会通过 apt 安装构建依赖并在用户主目录建立临时构建树。不要在生产主机执行。X11 依赖文件名和校验值按 Debian 12 arm64 固定。

```bash
cd "$HOME/nuke73"
dpkg --print-architecture
cat Loading59/LinuxBuild/compile.sh
bash Loading59/LinuxBuild/compile.sh
bash Wine/x11/build.sh
test -s Loading59/LinuxBuild/dsound.dll.so
ls -l Wine/x11/built/*.so*
exit
```

**回到 Mac 后执行**

```bash
cd "$ROOT"
scp "$LINUX:nuke73/Loading59/LinuxBuild/dsound.dll.so" Loading59/LinuxBuild/
scp -r "$LINUX:nuke73/Wine/x11/built" Wine/x11/
ls -l Loading59/LinuxBuild/dsound.dll.so Wine/x11/built/*.so*
```

需要一份 dsound.dll.so 和七份 X11 共享库。缺少任何一份请先解决 Linux 构建错误。

## 4. 获取 Godot 模板

从 [Godot 4.7.2 stable 官方发行页](https://github.com/godotengine/godot-builds/releases/tag/4.7.2-stable) 获取标准版导出模板，使用 Godot 的导出模板管理器安装。也可以从下载的 tpz 中提取 ios.zip。不要解压 ios.zip 本身。按实际位置设置 IOS_ZIP。

```bash
export GODOT_TAR="$ROOT/inputs/godot.tgz"
export IOS_ZIP="$HOME/Library/Application Support/Godot/export_templates/4.7.2.stable/ios.zip"
test -s "$IOS_ZIP" && shasum -a 256 "$IOS_ZIP"
```

目标 SHA-256 为 `fd3280d10dc75356dded006f6f8813f40a5aebd32d128592b781256d8ffbdff4`。如果不一致，检查是否下载了其他版本或 .NET 模板。构建脚本会校验源码和模板，再重新编译七个受修改影响的对象。

## 5. 设置签名和设备

1. 用数据线连接设备，解锁并信任电脑。在 Xcode 的 Window → Devices and Simulators 里选择真机，等配对完成。
2. 设备进入「设置 → 隐私与安全性 → 开发者模式」，开启后按提示重启并再次确认。如没有该入口，请先完成 Xcode 配对。参见 [Apple 开发者模式指南](https://developer.apple.com/documentation/xcode/enabling-developer-mode-on-a-device)。
3. 在 Xcode 的 Apple Accounts 里选中团队，检查 Manage Certificates 中有可用的 Apple Development 证书，必要时创建。证书私钥留在本机钥匙串。付费团队可以在开发者账号的 Membership details 查看 Team ID。个人团队也可在创建开发证书后通过下方命令获取证书的 OU。
4. 为个人副本设置独立的 Bundle ID。请长期保存同一个团队和标识，以便覆盖更新。不同标识会安装为不同应用，不能自动读到原来的本地存档。先备份重要数据。
5. 以下命令列出本机签名身份和设备。证书示例取第一个匹配项，有多个团队时请逐一核对。使用 Xcode 设备页的 Identifier 作为 DEVICE_ID。不要填写手机序列号或 Apple 账号密码。

```bash
security find-identity -v -p codesigning
security find-certificate -c 'Apple Development' -p | openssl x509 -noout -subject
xcrun xctrace list devices
xcrun devicectl list devices
```

**替换以下三个示例值**。如果项目此前由别人的团队签名，请勿使用对方证书。个人账号的设备数和有效期有限制，详见 [Apple 个人团队说明](https://developer.apple.com/help/account/basics/about-your-developer-account)。

```bash
export TEAM='你的十位团队ID'
export QA_ID='com.yourname.nukeboy.personal'
export DEVICE_ID='Xcode中这台真机的Identifier'
export DERIVED="$BASE/Derived"
```

## 6. 构建与本机签名

**第一次完整构建** 使用第 1–5 节准备好的同一个终端。

```bash
cd "$ROOT"
bash Validation71/device-build.sh
```

脚本会准备字体、声音资源和 Wine 文件系统，构建 Godot 与 FBNeo，自动加上街机链接配置并打包 FBNeo 源码。Xcode 使用你的签名团队自动管理开发描述文件，可能需要联网。最后会验证签名并扫描应用及嵌套压缩包。看到 Verified 和应用路径，同时 issues 为空数组才继续。Validation71 是沿用的脚本目录名。

**已有完整构建输入，需要重编译或续签** 时，进入仓库，激活 .venv，重新导出第 5 节的变量。跳过第 2–4 节与首次构建命令，运行下面两条命令。check 会重新生成供应用导出的街机源码压缩包。

```bash
cd "$ROOT"
source .venv/bin/activate
bash Validation71/local-device.sh check
bash Validation71/local-device.sh build
```

成品是 `$DERIVED/Build/Products/Release-iphoneos/FJTX4Launcher.app`。不要在 Finder 中修改已经签名的文件。要改源码，请回到项目修改再构建。

## 7. 安装、启动与验收

```bash
bash Validation71/local-device.sh install
bash Validation71/local-device.sh launch
```

install 会再次验证签名、包标识和扫描结果，通过才安装。launch 单独执行，游戏音量由手机设置决定。也可在 Xcode 的设备管理窗口选择真机，在 Installed Apps 下选择加号，选上述 .app。若设备提示不信任开发者，只在确认是自己的证书后按系统提示完成信任。

- 首页能打开，横竖屏能切换。初次安装不应预置游戏。
- 在设置的帮助页面打开「隐私与开源声明」，检查 FBNeo 许可原文和离线源码导出。
- 先使用自己合法持有的测试内容检查按键、声音和保存。缺少必要的 BIOS 时按应用提示由用户本地提供。
- 免费个人团队描述文件通常在签发 7 天后过期。重新用相同团队、相同标识构建并覆盖安装，不要先卸载。

## 8. 常见故障

| 现象 | 排查步骤 |
|---|---|
| 终端重开后找不到目录 | 重新设置 BASE 和 ROOT，进入源码目录，激活 .venv。若仍在准备依赖，恢复 GENERIC、SAN11、GODOT_TAR、IOS_ZIP，并重新加载 emsdk 环境 |
| 校验失败或上游 404 | 核对下载 URL、固定提交和哈希。不要取消校验或把另一个版本改名顶替 |
| 目标目录已存在 | 部分步骤只接受全新构建目录。确认是哪一步中断，保留已有工作和日志，必要时换新 BASE 重新构建 |
| 找不到 XCFramework、WASM 或 .so | 直接点 Xcode 的 Run 会跳过部分准备步骤。先完成 2–6 节，勿移除缺少的核心 |
| X11 头文件校验失败 | 核对 Debian 架构、发行版、Wine/x11/debs.sha256 中的包版本。镜像升级时需匹配历史包 |
| Signing requires a development team | 重新检查 TEAM、钥匙串证书、Xcode 账号以及是否选中了对应团队 |
| Bundle ID 不可用 | 首次安装时换一个自己拥有的唯一标识。如需保留旧存档，先确认原团队和标识 |
| 真机未注册或无法安装 | 检查连接、信任、开发者模式和系统兼容性。可先在 Xcode 用自己的空白工程为此设备自动签名并运行一次，再回到第 6 节 |
| 设备 ID 不匹配 | 构建时用 Xcode Identifier。若 devicectl 无法识别，安装和启动时改用 devicectl list devices 对应的 Identifier |
| 还想自行修改库 | 参考 [重新链接指南](RELINK.md)。部分验证脚本只接受基准版本。修改时在自己的分支记录新哈希与来源，不要把验证基准当成许可证限制 |

## 9. 本次验证范围

使用新下载的固定 FBNeo 上游压缩包，从新目录构建的 131 个目标文件均与 Build 73 一致。对其余已验证的运行库复用本地缓存后，脚本验证 60 项输入，通过 iOS Release 编译、开发签名及包内容检查。本轮未在空白主机上从头重编全部 Linux、Godot 和 WebAssembly 依赖，也未在其他人的账户下试签。安装和启动是用户明确执行的独立步骤。

## 10. 分发范围

本指南用于个人开发和真机测试。公开源码、开发签名、公开分发二进制是不同事项。仓库不提供公开未签名 IPA 下载。参阅 [Apple 开发者协议第 7.6 节](https://developer.apple.com/support/terms/apple-developer-program-license-agreement/) 和 [项目许可记录](SOURCE73.md)。有独立协议或地区性分发权限时，应按适用条款另外核实。
