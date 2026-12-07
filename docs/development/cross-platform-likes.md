# 播放中红心歌曲 → 跨平台补喜欢

状态：增量实现已落入个人分支，已做身份、配置与 Swift 语法离线静态检查；尚未通过 Swift/Xcode 编译与运行验证，也未向真实账号发出测试收藏请求。目标是把**当前播放且已经喜欢的同一首录音**，补充到其他已登录平台的“我喜欢”，不是全量迁移歌单。

## 已确认的边界

- 品牌名称保持 **Coda**；个人应用标识、发布仓库、数据空间继续与上游隔离。
- 功能默认关闭，首次由用户在设置中手动开启；关闭时不发出同步请求。
- 同步目标与聚合浏览开关独立，默认包含所有已登录平台，可单独排除。
- 每个平台只使用当前生效的一个账号，不轮换历史保存账号。
- 只补充喜欢，不跨平台联动取消喜欢，不批量扫描历史收藏。
- 这只是功能细节补充：不重构现有选源、队列、手动红心与聚合浏览，不改播放器界面布局或横向货架命中逻辑。

## 使用行为

1. 播放时钟真实推进后，检查逻辑原曲所属平台、账号的权威喜欢状态；确认已喜欢才创建同步任务。仅请求播放、缓冲或 seek 不构成触发。
2. 播放中手动点亮红心，只有原有 API 成功后才通知同步，不把乐观 UI 变红当成成功。
3. 喜欢列表晚于播放加载完成时，重新判断当前歌曲。
4. 对其他已登录且未排除的平台，搜索并严格匹配同一录音；目标已喜欢则跳过，否则执行明确的添加喜欢，而不是 toggle。
5. 各平台独立完成。无匹配、候选歧义、登录失效或网络失败只影响相应条目，不阻塞播放或其他平台。
6. 用户取消当前歌曲红心时，撤销相关尚未发出的任务；不撤销其他平台已经完成的喜欢。旧的远端红心缓存不会在本次会话内自动重建被取消的任务。

例：网易云中已红心的歌曲开始播放后，匹配 QQ / 酷狗 / 汽水 / 波点的同一录音；目标已喜欢则跳过，其余只添加喜欢。不切换当前浏览平台，不改变播放队列。

### 自动换源与用户选择

播放器为获取可播音源而自动替换版本时，保留逻辑原曲及其喜欢来源。用户对**正在实际播放的版本**成功点赞时，可以把该版本作为新的来源；取消该版本红心同时撤销它与原逻辑歌曲的待发任务。其他列表行的点赞不启动本功能。

### 结果与重试

- 先读取目标喜欢状态，再进行一次明确添加，再独立回读。
- 只有独立确认后才显示“已同步”；已有红心显示“已喜欢”。
- 回执已受理但回读未确认时显示“待验证”，不把它当作成功，也不盲目再次写入。
- 网络错误按有上限的退避策略处理，重试前再次检查来源喜欢、账号、开关与目标状态。
- 日志持久保存目标平台、UID、原生歌曲标识及结果，用于去重；不保存凭证、签名 URL 或平台歌曲的敏感扩展载荷。
- 会话标识只在本次进程内有效。重启后保留结果与已确认去重记录，旧会话的未发任务不自动重放；重新实际播放时按新会话重新确认。写入结果不明的条目不跨重启盲目补发。

## 新增模块与最小接入点

```text
实际播放推进 / 当前歌曲点赞成功 / 喜欢列表更新
    ↓
FavoriteSyncPlaybackTrigger → FavoriteSyncCoordinator
    ↓
固定平台、账号与凭证代次的 LiveFavoriteSyncEnvironment
    ↓
AccountFavoriteClient：严格同录音匹配 → 读 → 添加 → 回读
    ↓
逐目标结果与持久去重 Journal
```

| 模块 | 职责 |
| --- | --- |
| [FavoriteSyncPreferences.swift](../../Sources/Coda/Core/Favorites/FavoriteSyncPreferences.swift) | 默认关闭的总开关、独立于聚合浏览的目标选择 |
| [FavoriteSyncPlaybackTrigger.swift](../../Sources/Coda/Core/Favorites/FavoriteSyncPlaybackTrigger.swift) | 独立观察播放推进、保留自动换源前的来源，不接管播放传输 |
| [FavoriteSyncCoordinator.swift](../../Sources/Coda/Core/Favorites/FavoriteSyncCoordinator.swift) | 来源授权、会话验证、逐目标去重、取消、有限重试与日志 |
| [AccountFavoriteClient.swift](../../Sources/Coda/Core/Favorites/AccountFavoriteClient.swift) | 复用严格同录音识别，去重候选，提供添加而非 toggle 的语义 |
| [LiveFavoriteSyncEnvironment.swift](../../Sources/Coda/Core/Favorites/LiveFavoriteSyncEnvironment.swift) | 五平台 live 账号快照与隔离客户端；不轮换全局账号，不更改浏览上下文 |
| [FavoriteSyncModels.swift](../../Sources/Coda/Core/Favorites/FavoriteSyncModels.swift) | 明确区分已确认、待验证、无匹配、歧义、需登录等结果；持久化只留元数据 |
| [FavoriteSyncSettingsSection.swift](../../Sources/Coda/Features/Pages/FavoriteSyncSettingsSection.swift) | 总开关、五平台当前账号与目标选择、最近五条结果及适用的单项重试 |

现有播放器仅增加观察通知；[AccountStore.swift](../../Sources/Coda/Core/Storage/AccountStore.swift) 与 [AggregateMode.swift](../../Sources/Coda/Core/Storage/AggregateMode.swift) 保留原有手动操作及回滚，再补充成功/取消通知。[MusicAccountManager.swift](../../Sources/Coda/Core/Storage/MusicAccountManager.swift) 只补充账号变化通知。平台接口的请求保护默认不启用，只有新同步专用实例使用，避免改变旧调用路径。

## 匹配与账号约束

- 复用 [SearchIdentity.swift](../../Sources/Coda/Core/Models/SearchIdentity.swift) 对专辑、主艺人、版本及时间的严格校验；普通录音时长差最多 3 秒，Live 最多 1 秒。
- 缺关键资料、无结果或存在多个不同原生 ID 的可信候选时跳过；不因标题相似就选择第一项。
- 每次请求持有固定账号凭证，并在异步阶段前后核对会话和取消状态。账号切换、退出登录、凭证更新使旧请求链失效。
- 来源校验只依赖总开关，目标匹配/写入同时检查目标开关；排除某平台接收喜欢，不阻断其作为来源。
- 同步不调用现有 `toggleLike`，也不把自己写入的结果作为新的用户点赞再扩散。

## 验证状态与回归清单

已增加纯 fixture / mock 测试，覆盖协调器、播放观察器、严格匹配、账号绑定及各平台收藏请求流程。当前 Linux 环境只执行身份检查、脚本/YAML/Swift 语法静态检查；这些不等价于 Swift 类型检查、Apple 构建或运行通过。

Apple 开发环境仍需验证：

- 功能关闭时，原有播放、选源、队列、手动红心和聚合浏览保持原行为，且无同步请求。
- 已红心播放、播放中成功点赞、延迟喜欢列表加载均触发；缓冲、seek、失败点赞与其他列表行点赞不触发。
- 自动换源前后的来源正确；当前实际版本点赞和取消仍遵守用户意图。
- 重复事件、并发同曲与已有成功日志不重复写；目标红心不会被 toggle 成取消。
- 严格排除不一致录音、歧义与资料不足候选。
- 账号变化、设置关闭、目标排除和来源取消能停止未发请求。
- 响应超时、结果待验证与重启旧会话均不造成盲目重复写入。
- 五平台真实服务回执、分页与登录有效性另行验证；本轮不使用真实账号做测试收藏。
