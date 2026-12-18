# 把 CI 产物签名装到手机

前提：CI 构建成功，你拿到 `minis-unsigned-<sha>.ipa`。本手册把它变成手机上一个能启动的 App。

全程在仓库根目录运行。密钥只走环境变量，不写进任何文件。

## 你要知道的事

- 这个 App 用**与官方 Minis 不同的包名**（`com.openminis.app.fusion`）。它和官方 Minis 并存，互不覆盖。
- 免费开发者账号给不了官方 Minis.entitlements 里的大部分能力。签名时只用一个**空的权限文件**。这些功能会失效，App 其余部分照常工作：
  - 失效：iCloud 同步与备份、HealthKit / HomeKit / 通知推送 / NFC / WeatherKit、App Group 数据共享。
  - 照常工作：iSH 内核与 shell、聊天、工具调用、插件内核、记忆。
- 免费账号的描述文件只有 7 天有效。7 天后 App 启动即退出。续期要重签，重签不改代码。

## 步骤 1：下载产物

在仓库根目录运行（令牌只从环境变量取）：

```sh
A="Authorization: Bearer $GITHUB_TOKEN"
FORK="https://api.github.com/repos/<你的 fork>/OpenMinis"
curl -sS -H "$A" "$FORK/actions/artifacts" | python3 -c "
import json,sys
for a in json.load(sys.stdin)['artifacts']:
    if a['expired'] == False:
        print(a['id'], a['name'])" | head -5
```

你看到产物清单。记下名字形如 `minis-unsigned-<sha>` 的那条的 id。然后：

```sh
curl -sSL -H "$A" -o fusion.zip "$FORK/actions/artifacts/<id>/zip"
```

你看到 `fusion.zip` 落盘。

## 步骤 2：解包并剥掉扩展

```sh
rm -rf /tmp/fusion && mkdir -p /tmp/fusion && cd /tmp/fusion && unzip -q /var/minis/workspace/openminis-src/fusion.zip 2>/dev/null || unzip -q "$OLDPWD/fusion.zip"
```

不确定路径时，用你下载文件的位置。解包后你看到 `Payload/Minis.app`。剥掉扩展：

```sh
rm -rf Payload/Minis.app/PlugIns
```

## 步骤 3：生成空权限文件

新建 `fusion.entitlements`：

```xml
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict/>
</plist>
```

## 步骤 4：签名

签名需要三样东西：开发证书（p12）、描述文件、权限文件。它们的获取流程在本机的 ios-dev 技能文档里：`/var/minis/skills/ios-dev/references/signing.md`。要点：

- 证书：`~/.ios-signer/keys/dev.p12`（口令在 `p12.pass`，只走环境变量）。
- 描述文件：用你的免费账号为包名 `com.openminis.app.fusion` 新建一个。App ID 形如 `XTL-<你的团队ID>.com.openminis.app.fusion`。描述文件只有 7 天。
- 用 rcodesign 签：

```sh
rcodesign sign --p12 ~/.ios-signer/keys/dev.p12 --p12-passphrase-env IOSDEV_P12_PASS \
  --entitlements fusion.entitlements --code-signature-flags runtime \
  /tmp/fusion/Payload/Minis.app
```

`IOSDEV_P12_PASS` 从 `p12.pass` 文件读进环境变量，不要打印。

## 步骤 5：打包并安装

```sh
cd /tmp/fusion && zip -qr fusion-signed.ipa Payload
```

安装用本机的 ios-dev 流程（`scripts/install_ipa.py`）。前提：手机连着 Wi-Fi，回环 VPN（Surge ≥5.23 或 LocalDevVPN）在跑，配对文件就绪（`IOSDEV_PAIRING_FILE`）。安装完**必须读回确认**（`get_apps` 里能看到）。

## 步骤 6：验证装好了

1. 启动：`ProcessControl.launch` 后 App 图标能点开。
2. 崩溃日志：`scripts/crashlogs.py --app Minis --print` 里没有新崩溃。
3. iSH 可用：在 App 里让 agent 跑一次 `echo ok` 的 shell 调用，返回成功。
4. 插件内核在工作：日志里没有 `[PluginKernel] manifest load failed`。

## 7 天后

App 启动即退出不是坏了。重签一遍即可：回到步骤 4，用新的描述文件。代码不动。
