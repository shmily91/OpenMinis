// FusionPlugins.swift — 融合分支里随 App 打包的静态插件。
// iOS 没有 npm 动态安装：插件 = 代码里的描述符，清单 = 一个数组。
// 纯 Swift 无 import。

/// 内核冒烟插件：不贡献工具，只登记一个标记服务。分发路径读这个标记——
/// 它不在，就说明清单没有装载成功（日志可见）。有状态的插件（tool-web 的
/// 就绪监听）落地后可移除。
enum HelloWorldPlugin {
    static let name = "hello-world"
    static let markerService = "fusion.helloWorld"

    static let descriptor = PluginDescriptor(
        name: name,
        apply: { ctx, _ in ctx.registerService(markerService, name) },
        config: [:]
    )
}
