# 把手机编好的原生依赖交给 CI

## 为什么需要这一步

两条路各自卡在一个硬墙上：

- **手机上编不了整个 App。** 手机的 Swift 工具链没有 Xcode 自带的 SwiftUI 宏插件（`SwiftUIMacros`、`SwiftMacros`）。`@Observable`、`@State` 这类宏展开不了，App 的 Swift 代码整模块编译失败。纯 Swift 的融合文件（`Agent/Tools/` 下六个文件）不受影响，它们本来就能在手机上编和测。
- **CI 的 brew 下载被限速。** macOS runner 到 ghcr.io 只有几十 KB/s。`libarchive`（几 MB）要 6 分钟，`llvm`（约 1 GB）要几小时，作业 180 分钟超时必死。`pip3 install meson` 同样挂死。

手机已经编好了除 FFmpeg 以外的全部原生依赖。把它们交给 runner，runner 只需要做它擅长的事：跑 Xcode。

## 手机上已编好的东西

| 产物 | 位置 | 对应的上游脚本 |
|---|---|---|
| iSH 四件套 `libish.a` `libish_emu.a` `libfakefs.a` `libish_aot.a` | `deps/libs/` | `build_ish.sh`（要 meson、llvm） |
| iSH 头文件 | `deps/include/` | 同上 |
| `alpine-rootfs.zip`、`libvdso.so.elf`、`RootfsPatch.bundle/` | `deps/resources/` | `prepare_alpine_rootfs.sh`（要 libarchive）、`build_ish.sh` 的 VDSO 段 |
| `librclone.a` + `librclone.h` | `deps/build/rclone/device/` | `build_rclone_ios.sh`（要 go） |

LAME 不在此列：手机交叉编出来的 `libmp3lame.a` 在 runner 上过不了 FFmpeg 的链接检查（`libmp3lame >= 3.98.3 not found`），runner 自己编只要两分钟。

FFmpeg 不在此列：runner 自己能编（源码站不限速，约 7 分钟）。

## 步骤 1：在手机上打包产物

在仓库根目录运行：

```sh
tar -czhf /tmp/fusion-prebuilt.tgz \
  --exclude='deps/resources/alpine-rootfs' \
  deps/libs deps/include deps/resources deps/build/rclone/device
```

你看到一个约 20 MB 的 tgz（`librclone.a` 占大头，压缩后约十几 MB）。

## 步骤 2：把产物放进仓库的一个专用分支

产物是二进制，不放主分支。建一个只放产物的分支：

```sh
git checkout --orphan fusion-prebuilt
git rm -rq --cached . 2>/dev/null || true
mkdir -p prebuilt && mv /tmp/fusion-prebuilt.tgz prebuilt/
git add prebuilt/fusion-prebuilt.tgz
git commit -m "prebuilt: native deps built on the phone (iSH, LAME, rootfs, rclone)"
git push fork fusion-prebuilt
git checkout plugin-fusion/p1-tool-registry
```

单个文件必须小于 100 MB（GitHub 硬限制）。超过就把 `librclone.a` 单独拆一个 tgz。

## 步骤 3：改工作流

打开 `.github/workflows/ios-fusion-build.yml`。找到这一步：

```yaml
      - name: Native dependencies (upstream scripts, dependency order)
        run: |
          set -euo pipefail
          ./deps/build_lame.sh
          ./deps/build_ffmpeg.sh
          ./deps/build_ish.sh
          ./deps/prepare_alpine_rootfs.sh
          ./deps/build_rclone_ios.sh
```

换成：

```yaml
      - name: Restore phone-built native deps
        run: |
          set -euo pipefail
          git fetch --depth 1 fork fusion-prebuilt || git fetch --depth 1 origin fusion-prebuilt || true
          BRANCH_REF=$(git rev-parse --verify --quiet fusion-prebuilt || git rev-parse --verify FETCH_HEAD)
          git show "$BRANCH_REF:prebuilt/fusion-prebuilt.tgz" > /tmp/fusion-prebuilt.tgz
          tar -xzf /tmp/fusion-prebuilt.tgz -d . || tar -xzf /tmp/fusion-prebuilt.tgz
          ls deps/libs deps/resources deps/build/rclone/device
      - name: Package rclone as an XCFramework
        run: |
          set -euo pipefail
          mkdir -p deps/build/rclone/device/include
          mv deps/build/rclone/device/librclone.h deps/build/rclone/device/include/
          rm -rf deps/frameworks/Rclone.xcframework
          xcodebuild -create-xcframework \
            -library deps/build/rclone/device/librclone.a \
            -headers deps/build/rclone/device/include \
            -output deps/frameworks/Rclone.xcframework
      - name: Build FFmpeg (runner can build it itself)
        run: |
          set -euo pipefail
          ./deps/build_ffmpeg.sh
```

同时删掉工作流里所有 brew 安装步骤（`Brew libarchive`、`Brew go`、`Brew meson`、`Brew llvm`、`Brew dependencies (small first)`）。runner 不再需要它们：iSH、LAME、rootfs、rclone 都是现成的，FFmpeg 只用预装的 clang。

`checkout` 步骤不需要子模块了（iSH 源码不再在 runner 上编），把 `submodules: recursive` 改成 `submodules: false`，省下克隆时间。

## 步骤 4：验证

1. 推送分支（手册 01 步骤 9）。CI 启动。
2. 你在作业的步骤列表里看到：`Restore phone-built native deps` 几秒完成，`Package rclone as an XCFramework` 几秒完成，`Build FFmpeg` 约 7 分钟，`Build the app (unsigned)` 开始。
3. `Build the app` 是第一次真正编译 App 的 Swift 代码。它可能报编译错误——那是融合改动与 Xcode 工程之间的真实问题（例如新文件没进 target、SDK 版本不够）。读日志，按错误修，再推。
4. 构建成功后，产物 `minis-unsigned-<sha>` 出现在作业页面底部。继续[把 CI 产物签名装到手机](07-install-ci-build.md)。

## 注意

- 产物分支只放二进制。不要把密钥、描述文件、配对文件放进去（手册 01 的密钥扫描会拦）。
- 产物与源码分支要配套：`deps/ish` 子模块的提交变了（iSH 内核升级），就要在手机上重编 iSH 四件套并更新产物分支。
- 这条路绕开了 brew 限速，但没有绕开 Xcode 本身。如果 runner 上的 Xcode 版本编不了这个工程（例如 iOS 26.2 的 SDK 不在），那是另一个问题，日志会明说。
