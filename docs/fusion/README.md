# Minis × deepseek-harness 融合

本目录是融合项目的文档。目标：Minis 保留现有界面和内置 iSH Linux 能力，同时获得 deepseek-harness（下称 dsh）的“一切皆插件”架构，并吃到 DeepSeek 的前缀缓存。

本文档面向**任何接手写代码的人或模型**。每份手册自成一体。按步骤做，每一步都有检查。

## 规则

1. **不把密钥或敏感信息放进仓库。** 提交前检查新增的行。令牌、密码、证书、配对文件、账号名都不进仓库。文档只写环境变量的名字，不写值。
2. **结构变了，行为不变。** 重构不改用户能看到的行为。发现要改行为，停下来，先问用户。
3. **一步一检查。** 每一步结束时跑它指定的检查。检查不过就停，不要进入下一步。
4. **一次提交只做一件事。** 提交说明写清改了什么和为什么。
5. **只动 iOS。** 不改 `src/android`。

## 从哪里开始

按顺序读：

1. [STATE.md](STATE.md)：现状。有哪些文件、调用怎么走、怎么验证基线。
2. [how-to/01-verify-and-commit.md](how-to/01-verify-and-commit.md)：每次改动都要走的验证与提交流程。
3. 之后按下面的路线表，做还没完成的阶段。

## 路线

| 手册 | 阶段 | 内容 | 状态 |
|---|---|---|---|
| [01-verify-and-commit](how-to/01-verify-and-commit.md) | — | 验证基线并提交 | 可用 |
| [02-async-waterfall](how-to/02-async-waterfall.md) | P3-b | 内核事件支持异步监听者 | 已执行 |
| [03-approval-queue](how-to/03-approval-queue.md) | P4-b（第一步） | 权限请求从单槽改成队列 | 已执行 |
| [04-permission-policy-seam](how-to/04-permission-policy-seam.md) | P4-b（第二步） | 工具策略可注入（默认=权限管理器） | 已执行 |
| [05-system-prompt-composer](how-to/05-system-prompt-composer.md) | P4-c | 系统提示词一处组装 | 已执行 |
| [06-tool-web](how-to/06-tool-web.md) | P5 | 第一个外部插件，适配手机（四阶段，阶段 1 已证明） | 可用 |
| [07-install-ci-build](how-to/07-install-ci-build.md) | — | 把 CI 产物签名装到手机 | 可用 |
| [08-ci-with-prebuilt-deps](how-to/08-ci-with-prebuilt-deps.md) | — | 把手机编好的原生依赖交给 CI，绕开 brew 限速 | 可用 |

已完成的设计和证据在仓库之外的项目文档里：`PLAN.md`、`CONTRACT.md`、`AUDIT.md`、`TRANSFORM-PLAN.md`。

## 背景一句话

dsh 的可移植部分是契约，不是运行时。Cordis 运行时、npm 加载器、React 界面都不移植。`Agent/Tools/` 下的六个文件是这些契约的 Swift 实现。
