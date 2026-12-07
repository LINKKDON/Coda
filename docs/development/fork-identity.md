# LINKKDON 分支身份

## 当前约定

个人开发分支：`linkkdon-independent`。品牌与正式版显示名称保持 **Coda**，开发版显示 **Coda Dev**，维护者 **LINKKDON**；技术项目、Swift 类型/模块名及发行附件前缀也保持 `Coda`。个人应用身份、安装文件名和同步目录独立于上游，不做额外的全工程重命名。

| 用途 | 本分支值 |
| --- | --- |
| 发布与反馈仓库 | `LINKKDON/Coda` |
| 正式版 Bundle ID | `io.github.linkkdon.coda` |
| Mac / 模拟器开发版 | `io.github.linkkdon.coda.dev` |
| 真机开发版 | `io.github.linkkdon.coda.dev2` |
| 正式版 / 开发版显示名称 | `Coda` / `Coda Dev` |
| Mac 打包产物 | `.build/app/Coda.app`，可执行文件为 `Coda` |
| Mac 开发安装 | `/Applications/Coda LINKKDON Dev.app`，独立于显示名称 `Coda Dev` |
| 默认同步文件夹 | `Coda LINKKDON` / `Coda LINKKDON Dev` |
| 同步仓库 application 字段 | `io.github.linkkdon.coda` |
| 登录导入导出格式（内部兼容值，非品牌名） | `coda-link-login`，版本 1 |

共享构建配置位于 [AppIdentity.xcconfig](../../Config/AppIdentity.xcconfig)。裸 SwiftPM 测试不带 Info.plist，[CodaIdentity.swift](../../Sources/Coda/Core/CodaIdentity.swift) 保留对应的运行时回退值；修改身份时应同时维护两处，执行 `python3 Scripts/check-product-identity.py` 检查。CI 与 Release 在构建前执行同一检查。

## 隔离边界

- 数据目录、缓存、钥匙串服务及后台会话跟随本分支命名空间；`.dev2` 不再被折叠到正式版命名空间。
- 不自动读取或迁移上游登录资料，不覆盖上游安装。Mac 开发脚本只替换 `Coda LINKKDON Dev.app`；手动安装正式版时先将应用文件改名为 `Coda LINKKDON.app` 再放入「应用程序」，保留已有上游应用。首次使用应重新登录；上游 `coda-login` 导出与 `application: Coda` 同步仓库不被自动接纳。
- 默认同步目录使用独立的 `Coda LINKKDON` / `Coda LINKKDON Dev` 文件夹；明确选到上游仓库时会验证失败，保留原文件。请为本分支单独选择同步位置。已有数据不迁移、不清理。
- 开发版与正式版都使用本分支自己的更新仓库。iOS 更新检查和 AltStore 清单来源于 `LINKKDON/Coda`；仓库或 Release 不存在时显示暂无可用发布。
- Mac Sparkle 仍默认关闭；只在维护者配置自己的公钥及私钥后启用。没有沿用上游更新密钥。
- iOS 工程与 XcodeGen 清除了已提交的上游 Development Team；通过本地环境和构建参数指定自己的证书团队。未创建证书、描述文件或 App Store 条目。
- 关于页不再显示上游社群入口；站点及 README 移除其社群二维码、收款二维码和捐赠链接。

## 保留的来源记录

版权、许可证、第三方声明、Git 历史、历史变更与验证记录按原貌保留。`Archive/` 是未接入的历史实验，不属于当前发布产品，保留原路径说明。现有功能截图与图标保持原样；品牌继续使用 `Coda`，不表示继续使用上游账号、更新源或签名身份。

历史文档中的上游构建/安装成功记录不等于本分支已经构建或安装成功。本轮在 Linux 环境仅做离线检查；Mac、iPhone、iPad 和模拟器部署需在具备 Xcode 与本分支签名配置的 Apple 开发环境中另行验证。

红心跨平台同步源码已增量实现，默认关闭；已做离线静态检查，未向真实平台账号发出测试收藏请求，详见[功能说明](cross-platform-likes.md)。用户已要求提交推送个人分支，并使用独立 iOS Actions 构建 Release IPA；该流程不编译 Mac、不创建版本标签或公开 Release，产物与日志从 Actions 运行页面获取，详见[iOS 构建说明](../release/README.md)。编译及运行验证状态以具体工作流结果为准。
