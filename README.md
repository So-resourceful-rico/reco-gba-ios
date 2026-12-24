# Reco GBA — iOS 移植源码

本仓库是 App Store 应用「Reco GBA」（Bundle ID `com.recobox.gba`）的**完整对应源代码（Corresponding Source）**，依 **GNU General Public License v2** 发布，可自由获取、修改、编译与再分发，无需额外付费。许可证全文见 [LICENSE.txt](LICENSE.txt)。

本应用不内置、不分发、不提供下载任何游戏 ROM、BIOS、固件或游戏素材；GBA BIOS 采用 HLE 高级模拟实现。请仅导入您依法拥有或已获授权的游戏文件。

## 与上游的关系

| 项目 | 地址 |
|---|---|
| 上游项目 | https://github.com/visualboyadvance-m/visualboyadvance-m |
| 构建所用上游 commit | `7977d155e3c394fae248f426afe04e06cf66c3ff` |
| 上游许可 | GPLv2-or-later（本移植以 GPLv2 分发） |

## 仓库结构

- `ios/`：完整 iOS 工程源码（SwiftUI + Metal + Objective-C++ 桥接、工程生成脚本、图标生成脚本、Info.plist、资源与 GPL 全文）
- `core-changes/`：为支持 iOS 构建而对上游核心所做的全部改动，按上游相对路径摆放
  - `CMakeLists.txt`：Apple Metal 检查仅在 ENABLE_WX / ENABLE_QT 时执行
  - `src/core/CMakeLists.txt`、`src/core/base/CMakeLists.txt`：iOS 跳过 fex、bzip2/lzma，仅依赖 zlib
  - `src/core/base/file_util_ios.cpp`：iOS 文件工具实现

## 从源码重建

```bash
# 1. 检出上游对应版本
git clone https://github.com/visualboyadvance-m/visualboyadvance-m.git upstream
cd upstream
git checkout 7977d155e3c394fae248f426afe04e06cf66c3ff

# 2. 应用本仓库的核心改动与 iOS 工程
cp -r ../core-changes/. .
cp -r ../ios ./ios

# 3. 构建 libvbam-core.a（设备 arm64 与模拟器 arm64）
cmake -S . -B build-ios -DCMAKE_SYSTEM_NAME=iOS \
  -DCMAKE_OSX_SYSROOT=iphoneos -DCMAKE_OSX_ARCHITECTURES=arm64 \
  -DCMAKE_BUILD_TYPE=Release -DENABLE_QT=OFF -DENABLE_SDL=OFF -DENABLE_WX=OFF
cmake --build build-ios --target vbam-core -j

cmake -S . -B build-ios-sim -DCMAKE_SYSTEM_NAME=iOS \
  -DCMAKE_OSX_SYSROOT=iphonesimulator -DCMAKE_OSX_ARCHITECTURES=arm64 \
  -DCMAKE_BUILD_TYPE=Release -DENABLE_QT=OFF -DENABLE_SDL=OFF -DENABLE_WX=OFF
cmake --build build-ios-sim --target vbam-core -j

# 4. 生成并打开 Xcode 工程
python3 ios/generate_project.py
open ios/VBAmiOS.xcodeproj
```

签名与上架需在 Xcode 中使用你自己的 Apple Developer 账号和 provisioning profile。本仓库不包含任何签名凭据、provisioning profile 或用户存档。
