<p align="center">
  <img src="docs/assets/icon.png" width="128" alt="Coda 图标">
</p>

<h1 align="center">Coda</h1>

> LINKKDON 维护的独立开发分支，基于 [Wow-CaiCai/Coda](https://github.com/Wow-CaiCai/Coda)。应用身份与发布源独立，详见 [Fork 身份说明](docs/development/fork-identity.md)。历史截图与变更记录保留上游原貌，不代表本分支已经发布或完成验证。
>
> 增量功能：[播放中红心歌曲跨平台同步](docs/development/cross-platform-likes.md)（源码已实现，默认关闭；已做离线静态检查，待 Apple 环境编译与运行验证）。

<h3 align="center">好的音乐，没有“围墙”</h3>

<p align="center">面向 Mac、iPhone 与 iPad 的原生 SwiftUI 音乐客户端。</p>

<p align="center">
  macOS 15+ · iOS / iPadOS 16+ · 开源免费
</p>


<p align="center">
  <img src="docs/assets/screenshots/mac/player.png" width="88%" alt="Mac 正在播放：同步歌词与流动背景">
</p>

<p align="center">
  <img src="docs/assets/screenshots/ios/bigcover-1.png" width="19%" alt="正在播放：果实">
  <img src="docs/assets/screenshots/ios/bigcover-2.png" width="19%" alt="正在播放：WILDFLOWER">
  <img src="docs/assets/screenshots/ios/bigcover-4.png" width="19%" alt="正在播放：海浪">
  <img src="docs/assets/screenshots/ios/bigcover-6.png" width="19%" alt="正在播放：阿司匹林">
  <img src="docs/assets/screenshots/ios/bigcover-11.png" width="19%" alt="正在播放：Havana">
</p>

---

## 所有曲库，一个入口。

网易云音乐、QQ 音乐、酷狗音乐、汽水音乐、波点音乐，在同一个界面里搜索、收藏、播放，不必在五个 App 之间来回跳转。

扫码或导入凭证即可登录。启用的平台一起工作：首页、探索、搜索与音乐库按账号合并展示，同一首歌只出现一次。登录数据可一键导出到剪贴板，换一台设备再导入，无需重新扫码。

<p align="center">
  <img src="docs/assets/screenshots/ios/home.png" width="23%" alt="聚合首页">
  <img src="docs/assets/screenshots/ios/explore.png" width="23%" alt="聚合探索与排行榜">
  <img src="docs/assets/screenshots/ios/search.png" width="23%" alt="聚合搜索">
  <img src="docs/assets/screenshots/ios/library.png" width="23%" alt="音乐库">
</p>
<p align="center"><sub>首页 · 探索 · 搜索 · 音乐库</sub></p>

## 横过来，翻一翻封面。

iPhone 横屏时，音乐库、歌单与专辑变成带倒影的封面流，滑过每张封面都有轻微的触感反馈。

<p align="center">
  <img src="docs/assets/screenshots/ios/coverflow-library.png" width="48%" alt="封面流：音乐库">
  <img src="docs/assets/screenshots/ios/coverflow-songs.png" width="48%" alt="封面流：歌单中的歌曲">
</p>
<p align="center"><sub>Cover Flow</sub></p>

## 每张封面，都是一种颜色。

正在播放页从专辑封面取色，背景随旋律缓缓流动。冷调的深海、暖调的落日、黑白的森林，每首歌都有自己的房间。

<p align="center">
  <img src="docs/assets/screenshots/ios/bigcover-3.png" width="23%" alt="正在播放：爱人">
  <img src="docs/assets/screenshots/ios/bigcover-5.png" width="23%" alt="正在播放：太聪明">
  <img src="docs/assets/screenshots/ios/bigcover-7.png" width="23%" alt="正在播放：浴室">
  <img src="docs/assets/screenshots/ios/bigcover-8.png" width="23%" alt="正在播放：总有一天你会出现在我身边">
</p>
<p align="center">
  <img src="docs/assets/screenshots/ios/bigcover-9.png" width="23%" alt="正在播放：不称职的天才">
  <img src="docs/assets/screenshots/ios/bigcover-10.png" width="23%" alt="正在播放：暴风雨">
  <img src="docs/assets/screenshots/ios/bigcover-12.png" width="23%" alt="正在播放：Cruel Summer">
  <img src="docs/assets/screenshots/ios/bigcover-13.png" width="23%" alt="正在播放：exile">
</p>
<p align="center">
  <img src="docs/assets/screenshots/ios/player-4.png" width="23%" alt="正在播放：还在流浪">
  <img src="docs/assets/screenshots/ios/player-5.png" width="23%" alt="正在播放：我不难过">
  <img src="docs/assets/screenshots/ios/player-7.png" width="23%" alt="正在播放：スパークル">
  <img src="docs/assets/screenshots/ios/player-14.png" width="23%" alt="正在播放：我想念">
</p>
<p align="center"><sub>封面取色的正在播放页</sub></p>

## 歌词，随音乐一起流动。

逐行同步，也可逐字同步。翻译就在原文下方，日语歌曲附带罗马音与假名注音。歌词来源在多个平台间自动优选，只留下正文，不再被作词、作曲、版权声明打断。

<p align="center">
  <img src="docs/assets/screenshots/ios/lyrics-6.png" width="23%" alt="逐字歌词：我想念">
  <img src="docs/assets/screenshots/ios/lyrics-7.png" width="23%" alt="逐字歌词：绅士">
  <img src="docs/assets/screenshots/ios/lyrics-4.png" width="23%" alt="逐字歌词：季候风">
  <img src="docs/assets/screenshots/ios/comments.png" width="23%" alt="歌曲评论">
</p>
<p align="center"><sub>歌词 · 评论</sub></p>

## 发现，从每天开始。

每日推荐、私人雷达、精选歌单、排行榜。单曲、歌手、专辑、歌单，一次搜索全部呈现。

<p align="center">
  <img src="docs/assets/screenshots/ios/playlist.png" width="23%" alt="歌单页">
  <img src="docs/assets/screenshots/ios/artist.png" width="23%" alt="歌手页">
  <img src="docs/assets/screenshots/ios/artist-3.png" width="23%" alt="歌手页：王菲">
  <img src="docs/assets/screenshots/ios/artist-5.png" width="23%" alt="歌手页：赵雷">
</p>
<p align="center"><sub>歌单 · 歌手</sub></p>

## 专辑与歌单，各有各的样子。

页面底色同样取自封面，深色专辑沉静，浅色专辑明亮。封面、曲目数、时长与发行日期安放在同一处，一键播放或收藏。

<p align="center">
  <img src="docs/assets/screenshots/ios/album-3.png" width="23%" alt="专辑：11月的萧邦">
  <img src="docs/assets/screenshots/ios/album-5.png" width="23%" alt="专辑：魔杰座">
  <img src="docs/assets/screenshots/ios/album-7.png" width="23%" alt="专辑：ヨスガノソラ">
  <img src="docs/assets/screenshots/ios/album-12.png" width="23%" alt="专辑：君の名は。">
</p>
<p align="center">
  <img src="docs/assets/screenshots/ios/album-10.png" width="23%" alt="专辑：未完成">
  <img src="docs/assets/screenshots/ios/album-13.png" width="23%" alt="专辑：初。爱">
  <img src="docs/assets/screenshots/ios/album-16.png" width="23%" alt="专辑：署前街少年">
  <img src="docs/assets/screenshots/ios/album-17.png" width="23%" alt="专辑：绅士">
</p>
<p align="center"><sub>专辑</sub></p>

---

## 每块屏幕，都是原生体验。

一套 SwiftUI 界面，随窗口大小、设备尺寸与横竖屏自然适配。

### iPhone

握在手里刚刚好。喜欢的音乐、创建与收藏的歌单、最近播放、下载与云盘，都在你的资料库里。迷你播放条轻点即放大为正在播放页；横过来，页面一分为二：左边是封面，右边是歌词。

<p align="center">
  <img src="docs/assets/screenshots/ios/lyrics.png" width="18%" alt="正在播放：歌词">
  <img src="docs/assets/screenshots/ios/landscape-player.png" width="64%" alt="横屏正在播放与同步歌词">
</p>
<p align="center"><sub>iOS 26 正在播放</sub></p>

### iPad

侧边栏收纳平台、资料库与歌单，悬浮迷你播放条始终触手可及。横屏时，推荐货架横向舒展，探索页按分类陈列歌单，正在播放与歌词或评论并排而立。

<p align="center">
  <img src="docs/assets/screenshots/ipad/home.png" width="48%" alt="横屏推荐与侧边栏">
  <img src="docs/assets/screenshots/ipad/explore.png" width="48%" alt="探索：搜索与分类歌单">
</p>
<p align="center">
  <img src="docs/assets/screenshots/ipad/player.png" width="48%" alt="横屏正在播放与同步歌词">
  <img src="docs/assets/screenshots/ipad/comments.png" width="48%" alt="横屏正在播放与歌曲评论">
</p>
<p align="center">
  <img src="docs/assets/screenshots/ipad/playlist.png" width="48%" alt="歌单页双列歌曲">
  <img src="docs/assets/screenshots/ipad/artist.png" width="48%" alt="歌手页与热门单曲">
</p>
<p align="center">
  <img src="docs/assets/screenshots/ipad/search.png" width="48%" alt="聚合搜索">
  <img src="docs/assets/screenshots/ipad/library.png" width="48%" alt="音乐库">
</p>
<p align="center"><sub>iPadOS 26 · 推荐 · 探索 · 正在播放 · 评论 · 歌单 · 歌手 · 搜索 · 音乐库</sub></p>

### Mac

为桌面而生的大画布。侧边栏一目了然，悬浮播放条安静地停在底部，点开即放大为全屏播放页，把歌词变成整面墙的风景。

<p align="center">
  <img src="docs/assets/screenshots/mac/home.png" width="48%" alt="Mac 推荐页与侧边栏、悬浮播放条">
  <img src="docs/assets/screenshots/mac/explore.png" width="48%" alt="Mac 探索页">
</p>
<p align="center">
  <img src="docs/assets/screenshots/mac/lyrics.png" width="48%" alt="Mac 正在播放与同步歌词">
  <img src="docs/assets/screenshots/mac/comments.png" width="48%" alt="Mac 正在播放与歌曲评论">
</p>
<p align="center">
  <img src="docs/assets/screenshots/mac/album.png" width="48%" alt="Mac 专辑页">
  <img src="docs/assets/screenshots/mac/artist.png" width="48%" alt="Mac 歌手页">
</p>
<p align="center"><sub>macOS · 推荐 · 探索 · 正在播放 · 评论 · 专辑 · 歌手</sub></p>

## 还有更多内容等你探索

## 下载

本分支的版本入口为 [LINKKDON/Coda Releases](https://github.com/LINKKDON/Coda/releases)，不再跟随上游更新源。尚无独立 Release 时请从源码构建；历史更新内容见 [CHANGELOG](CHANGELOG.md)。

- **Mac**：使用 ad-hoc 签名，未经公证，首次打开需在「系统设置 › 隐私与安全性」中允许。应用内更新默认关闭，配置本分支自己的 Sparkle 密钥后启用。
- **iPhone / iPad**：提供未签名 IPA，可通过 AltStore 或 SideStore 安装，并添加源以接收更新。

## 交流

通过本分支的 [Issues](https://github.com/LINKKDON/Coda/issues) 反馈问题与建议；本分支未配置独立交流群。

## 站在开源的肩膀上

以下开源仓库让 Coda 成为可能；方式为「参考」的仓库仅作为接口协议或视觉参考，未复制源码：


| 仓库                                                                                                                                                                                                                                                        | 在 Coda 中的作用                        | 方式 |
| ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ----------------------------------------- | ------ |
| [missuo/kumone](https://github.com/missuo/kumone)                                                                                                                                                                                                           | 上游项目                                | 使用 |
| [youshen2/MeloX](https://github.com/youshen2/MeloX)                                                                                                                                                                                                         | 逐字歌词解析、同步与滚动动效            | 使用 |
| [dimitris-c/AudioStreaming](https://github.com/dimitris-c/AudioStreaming)                                                                                                                                                                                   | iOS 流式播放                            | 使用 |
| [XIaodou0416/Beans-Music](https://github.com/XIaodou0416/Beans-Music)                                                                                                                                                                                       | QQ 音乐、酷狗音乐接口与登录             | 使用 |
| [WXRIW/Lyricify-Lyrics-Helper](https://github.com/WXRIW/Lyricify-Lyrics-Helper)                                                                                                                                                                             | 多平台歌词获取与 KRC 解码               | 使用 |
| [guowenye/qishui-api](https://github.com/guowenye/qishui-api) · [sodahub-org/libresoda](https://github.com/sodahub-org/libresoda) · [sodahub-org/sodam](https://github.com/sodahub-org/sodam)                                                             | 汽水音乐接口、播放与音频解密            | 使用 |
| [Mintcolour/bodian-music-api](https://github.com/Mintcolour/bodian-music-api) · [chthollyphile/folia-major](https://github.com/chthollyphile/folia-major) · [ldm0715/bowen_music](https://github.com/ldm0715/bowen_music) | 波点音乐接口、扫码登录、首页模块与逐字歌词解码 | 使用 |
| [yakult-green-tea/qq-music-api](https://github.com/yakult-green-tea/qq-music-api) · [jixunmoe/qmweb-sign](https://github.com/jixunmoe/qmweb-sign)                                                                                                          | QQ 音乐收藏操作与请求签名               | 使用 |
| [NeteaseCloudMusicApiEnhanced/api-enhanced](https://github.com/NeteaseCloudMusicApiEnhanced/api-enhanced)                                                                                                                                                   | 网易云音乐听歌记录上报                  | 使用 |
| [lucide-icons/lucide](https://github.com/lucide-icons/lucide)                                                                                                                                                                                               | 一些界面图标                            | 使用 |
| [sparkle-project/Sparkle](https://github.com/sparkle-project/Sparkle)                                                                                                                                                                                       | macOS 自动更新                          | 使用 |
| [MakcRe/KuGouMusicApi](https://github.com/MakcRe/KuGouMusicApi) · [moli-lihuashi/Mineradio-Vision](https://github.com/moli-lihuashi/Mineradio-Vision) · [1970905901/kgka_Music_hl](https://github.com/1970905901/kgka_Music_hl)                           | 酷狗歌单、云盘、听歌历史与会员接口      | 参考 |
| [jsososo/QQMusicApi](https://github.com/jsososo/QQMusicApi) · [Yyyangshenghao/simple-music](https://github.com/Yyyangshenghao/simple-music) · [GitHub-ZC/wp_MusicApi](https://github.com/GitHub-ZC/wp_MusicApi)                                           | QQ 音乐歌单、歌手、专辑、搜索与播放接口 | 参考 |
| [MeoProject/lx-music-api-server](https://github.com/MeoProject/lx-music-api-server) · [chongya369/qqmusic-api-py](https://github.com/chongya369/qqmusic-api-py)                                                                                            | QQ 音乐会员身份                         | 参考 |
| [XxHuberrr/Mineradio-paused](https://github.com/XxHuberrr/Mineradio-paused) · [zihe114514/qishui-reverse-report](https://github.com/zihe114514/qishui-reverse-report) · [Px-asen/Twilight-Echo-plugins](https://github.com/Px-asen/Twilight-Echo-plugins) | 汽水音乐登录与二次验证流程              | 参考 |
| [guohuiyuan/music-lib](https://github.com/guohuiyuan/music-lib)                                                                                                                                                                                             | libresoda 的原始实现                    | 参考 |
| [jayfunc/BetterLyrics](https://github.com/jayfunc/BetterLyrics)                                                                                                                                                                                             | 流光背景与歌词高亮的视觉参考            | 参考 |
| [FFmpeg/FFmpeg](https://github.com/FFmpeg/FFmpeg)                                                                                                                                                                                                           | MP4 重排思路                            | 参考 |
| [pdone/lx-music-source](https://github.com/pdone/lx-music-source)                                                                                                                                                                                           | 洛雪音源解析接口                        | 参考 |
| [lyswhut/lx-music-mobile](https://github.com/lyswhut/lx-music-mobile)                                                                                                                                                                                       | 自定义音源脚本协议                       | 参考 |
| [jiajia2222/Moumusic](https://github.com/jiajia2222/Moumusic)                                                                                                                                                                                               | 自定义音源导入与 JavaScriptCore 承载      | 参考 |

Coda 以 [AGPL-3.0-or-later](LICENSE) 发布；部分改编文件保留原许可证，并在文件头以 `SPDX-License-Identifier` 标明。

本分支保留原项目及第三方版权、许可证和来源说明；未沿用上游捐赠与社群入口。
