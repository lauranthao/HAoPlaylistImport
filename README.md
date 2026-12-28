# HAo 歌单导入

把其他音乐平台的歌单导入 Apple Music。独立 iOS App，iOS 18 起，SwiftUI 原生。

[English](README.en.md)

## 怎么用

1. 授权 Apple Music（建歌单要订阅）。
2. 粘贴歌单链接或分享口令，点「读取并匹配」。
3. 预览已匹配 / 未匹配，未匹配的点一行手动搜选，也可以跳过。
4. 点「在 Apple Music 建同名歌单」，完成后报成功 / 失败首数。

## 支持来源

- 网易云音乐、QQ音乐、酷狗音乐、酷我音乐、波点音乐、汽水音乐的歌单链接或分享口令（短链自动跟随）。
- 文本：每行「歌名 - 歌手」，可带时长（如 `3:45`）。
- 咪咕音乐：公开接口要登录才能读，暂时读不到，App 里会明说，不会假装支持。

## 匹配规则

严格匹配，防串版：歌名一致、版本词一致（现场 / 重制 / 伴奏 / Remix 等）、原歌手全部对上且主唱一致、时长差 3 秒内、专辑对得上。没把握的留给手动选，不拿近似版充数。

## 限制

- 建歌单要 Apple Music 订阅，没订阅建不了。
- 自签安装可能缺 MusicKit entitlement，授权或建歌单会失败，App 里会如实报错。
- Apple Music 曲库没有的歌匹配不上，只能跳过或手动选。
- 歌单必须是公开可读的，私密歌单读不到。

## 开发

工程用 XcodeGen 生成：`xcodegen generate` 后打开 `HAoPlaylistImport.xcodeproj`。Bundle ID `com.haostudio.playlistimport`。

发行人：HAo Studio
