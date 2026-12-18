# 验证基线并提交

每次改代码都走这份流程。全程在仓库根目录运行命令。任何一步的检查不过，就停下，不要进入下一步。

## 步骤

1. 确认你在融合分支上。

   ```sh
   git branch --show-current
   ```

   你看到 `plugin-fusion/p1-tool-registry`。

2. 改代码。

3. 跑单元测试。

   ```sh
   bash scripts/fusion/run-standalone-tests.sh
   ```

   你看到每个套件一行 `ALL PASS`，最后一行是 `ALL SUITES PASS`。看到 `FAILED` 或 `COMPILE FAILED` 就停下，修到通过为止。

4. 如果你改了 `src/ios/Agent/Chat/AIChatViewModel+ConcurrentTools.swift`，跑等价性检查。

   ```sh
   python3 scripts/fusion/equiv-check.py
   ```

   你看到 `TOTAL DIFF LINES: 0`。

5. 如果你在 `src/ios/Agent/Tools/` 下加了 Swift 文件，把它登记进 Xcode 工程。做法见下面一节。登记后运行：

   ```sh
   python3 scripts/fusion/pbx-sources.py
   ```

   你看到 `OK   Agent/Tools/<你的文件>.swift`。看不到就说明登记有漏。

6. 如果你改的 Swift 文件没有被单元测试覆盖，检查它的语法。在手机的 Linux 容器里：

   ```sh
   cd src/ios && /usr/local/swift/bin/swift-frontend -parse <你改的文件，用空格分开> && cd ../..
   ```

   在 Mac 上把 `/usr/local/swift/bin/swift-frontend` 换成 `xcrun swift-frontend`。没有输出就是通过。

7. 提交。

   ```sh
   git add <你改的文件，用空格分开>
   git commit -m "<类型>(<范围>): <一句话说清改了什么>"
   ```

   类型用 `fix`、`refactor`、`kernel`、`tools`、`docs`、`ci` 之一。范围用 `tools`、`kernel`、`agent`、`offload` 之一。

8. 扫描密钥。提交之后、推送之前必须运行。

   ```sh
   bash scripts/fusion/secret-scan.sh
   ```

   你看到 `secret-scan: 0 hit(s)`。看到 `HIT` 就停下。脚本会给出文件和行号，不显示命中的内容。打开那个位置，删掉敏感信息，用 `git commit --amend` 重做提交，再扫一次。

9. 推送。

   ```sh
   git push fork plugin-fusion/p1-tool-registry
   ```

   推送会触发 CI 构建。

## 把文件登记进 Xcode 工程

`src/ios/Agent/` 不是同步根组。在这个目录下加的 Swift 文件，必须在 `src/ios/Minis.xcodeproj/project.pbxproj` 里加四处。下面用 `<File>` 表示文件名，用 `<B>` 和 `<R>` 表示两个新的标识符。

1. 选标识符。两个都形如 `F17NNNNN`，每一位是十六进制。先确认它们没被用过：

   ```sh
   rg -c 'F17NNNNN' src/ios/Minis.xcodeproj/project.pbxproj
   ```

   你看到 `rg` 报找不到。两个标识符不能相同。

2. 找到这一行（它在 `PBXBuildFile` 段）：

   ```
   F170000A /* FusionPlugins.swift in Sources */ = {isa = PBXBuildFile; fileRef = F170000B /* FusionPlugins.swift */; };
   ```

   在它下面加一行：

   ```
   <B> /* <File>.swift in Sources */ = {isa = PBXBuildFile; fileRef = <R> /* <File>.swift */; };
   ```

3. 找到这一行（它在 `PBXFileReference` 段）：

   ```
   F170000B /* FusionPlugins.swift */ = {isa = PBXFileReference; lastKnownFileType = sourcecode.swift; path = "FusionPlugins.swift"; sourceTree = "<group>"; };
   ```

   在它下面加一行：

   ```
   <R> /* <File>.swift */ = {isa = PBXFileReference; lastKnownFileType = sourcecode.swift; path = "<File>.swift"; sourceTree = "<group>"; };
   ```

4. 找到 `F1700007 /* Tools */ = {`。它的 `children = (` 列表里有这一行：

   ```
   F170000B /* FusionPlugins.swift */,
   ```

   在它下面加一行：

   ```
   <R> /* <File>.swift */,
   ```

5. 找到 `E51000041 /* Sources */ = {`。它的 `files = (` 列表里有这一行：

   ```
   F170000A /* FusionPlugins.swift in Sources */,
   ```

   在它下面加一行：

   ```
   <B> /* <File>.swift in Sources */,
   ```

6. 每一行开头的制表符数量必须和相邻的行相同。第一、二处是两个制表符。第三、四处是四个制表符。

7. 回到上面步骤 5 的检查。
