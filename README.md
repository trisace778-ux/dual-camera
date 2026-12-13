# 双摄 DualCamera

给 iPhone 16 Pro 用的前后双摄录制 App（自用）。系统相机没有前后双摄模式，
这个 App 用 Apple 的 `AVCaptureMultiCamSession` 同时开前置和后置摄像头，
合成一个竖屏视频：主画面全屏 + 小窗画中画，点小窗互换。

## 功能（v1）

- 后摄主画面 + 前摄小窗，点小窗互换主/副
- 两种模式：`1080p60 优先`（高帧率）/ `4K30 优先`（高画质）
  - 双摄时只能用 Apple 标记为多摄可用的格式，实际能跑到哪档由真机决定
  - App 顶部会显示实际选中的格式和硬件占用；点「探测」看这台手机全部双摄可用格式
- 后摄 0.5x / 1x 切换
- 录制合成一个 .mov 文件（含声音），自动保存到相册

## 怎么编译（不用 Mac）

代码在 Simular Box（Linux）上写，编译交给 GitHub Actions 的 macOS 机器：

1. 把本仓库推到 GitHub（公开仓库的 macOS 编译免费）
2. 每次 push 到 `main`，Actions 自动编译出未签名 IPA
3. 在仓库的 Actions 页面下载 artifact `DualCamera-unsigned-ipa`

本地有 Mac 的话也可以：`brew install xcodegen && xcodegen generate`，
然后用 Xcode 打开 `DualCamera.xcodeproj`。

## 怎么装到 iPhone（侧载）

未签名 IPA 不能直接装，需要用自己的 Apple ID 重新签名：

1. Windows 上装 AltStore（altstore.io）或 SideStore，并装好 iTunes / iCloud（官网版，非 Microsoft Store 版）
2. iPhone 和电脑同一 Wi-Fi（或数据线连接），在 AltStore 里用 Apple ID 登录并安装 IPA
3. iPhone 上：设置 > 通用 > VPN 与设备管理 > 信任你的开发者证书
4. 免费 Apple ID 签名 7 天过期；AltStore 在同一 Wi-Fi 下会自动续签，
   也可以手动在 AltStore 里点 Refresh

注意：不要把 Apple ID 密码发给任何人或写进代码仓库，登录只在 AltStore 本地完成。

## 已知限制

- 双摄 4K60 基本不可用（Apple 没开放这个格式组合给第三方 App），
  所以高帧率走 1080p60、高画质走 4K30
- 长时间双摄录制发热明显，系统可能降帧或中断
- v1 是竖屏固定方向，横屏录制以后再加
