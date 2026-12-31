# Echoes / 回响

**Echoes 是一款支持 Windows、Linux 和 Android 的跨平台 Navidrome 音乐播放器。** 它基于 Flutter 开发，也可以连接兼容 Subsonic 或 OpenSubsonic 的自建音乐服务。

在电脑上用侧边栏浏览曲库，切到其他窗口后用媒体键控制播放。出门前把歌单下载到手机，断网后也能从下载管理里直接播放。

## 下载安装

前往 [GitHub Releases](https://github.com/Ericwyn/echoes/releases) 选择对应平台的安装包。首次打开时，添加你的 Navidrome 服务器地址和登录信息即可开始听歌。

| 平台 | 安装方式 | 系统集成 |
| --- | --- | --- |
| **Windows** x64 | EXE 安装包或便携 ZIP | 系统托盘、媒体键和 Windows 系统媒体控制（SMTC） |
| **Linux** x64 | DEB 安装包或便携 ZIP | 系统托盘和 MPRIS 媒体控制 |
| **Android** | APK | 后台播放、锁屏和通知栏媒体控制 |

使用桌面便携版时，请解压整个 ZIP 后再运行程序。自行编译或打包请参阅 [构建指南](BUILD.md)。

## 主要功能

- **曲库管理**：按歌曲、歌手、专辑或歌单浏览，搜索和收藏喜欢的音乐。支持多个音乐库，每个库可配置多条服务器线路。
- **桌面与手机布局**：Windows 和 Linux 使用侧边导航和常驻播放栏；Android 使用底部导航、迷你播放器和全屏播放页。
- **播放与歌词**：查看同步歌词和随专辑封面变化的播放背景，调整播放队列，下次打开时恢复队列和进度。
- **离线收听**：手动下载歌曲、专辑或歌单，也可设置自动音频缓存的容量上限。清除音频缓存不会删除手动下载的歌曲。

## 界面截图

### Windows / Linux 桌面

两端共用桌面布局。以下截图来自 Ubuntu。

| 音乐流 | 专辑资料库 |
| --- | --- |
| <img src="docs/screenshots/readme/desktop-home.png" alt="Ubuntu 桌面版音乐流" width="560" /> | <img src="docs/screenshots/readme/desktop-albums.png" alt="Ubuntu 桌面版专辑资料库" width="560" /> |
| **同步歌词** | **播放队列** |
| <img src="docs/screenshots/readme/desktop-lyrics.png" alt="Ubuntu 桌面版同步歌词" width="560" /> | <img src="docs/screenshots/readme/desktop-queue.png" alt="Ubuntu 桌面版播放队列" width="560" /> |

### Android

| 音乐流 | 曲库 | 播放器 | 播放队列 |
| --- | --- | --- | --- |
| <img src="docs/screenshots/readme/android-home.jpg" alt="Android 音乐流" width="220" /> | <img src="docs/screenshots/readme/android-library.jpg" alt="Android 歌曲列表" width="220" /> | <img src="docs/screenshots/readme/android-player.jpg" alt="Android 沉浸式播放器" width="220" /> | <img src="docs/screenshots/readme/android-queue.jpg" alt="Android 播放队列" width="220" /> |

## 可选服务

播放 Navidrome 曲库、下载到本机和使用本地缓存都不需要额外部署服务。如需将外部歌曲导入服务器曲库或写回歌曲元数据，请参阅 [Embed Service 部署指南](gitbook/embed-deploy.md)。

## 项目与许可

本项目 fork 自 [Azincc/echo](https://github.com/Azincc/echo)，在 [Ericwyn/echoes](https://github.com/Ericwyn/echoes) 继续开发，采用 [MIT 许可证](LICENSE)。
