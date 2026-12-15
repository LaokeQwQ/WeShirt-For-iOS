# WeShirt for iOS

[服务端项目](https://github.com/LaokeQwQ/WeShirt)

宿舍洗衣房的原生 iOS 客户端。随时查看楼下哪台机器空闲，登记一趟洗衣或烘干，通过系统推送、灵动岛和桌面小组件跟踪进度。

WeShirt 基于公开设备状态数据提供洗衣房看板与提醒服务。客户端使用 Swift 6、SwiftUI 与原生 Metal（`MTKView`）编写，支持 iOS 18.0 及以上系统，在 iOS 26 及以上自动启用原生液态玻璃界面，在 iOS 18 自动回退系统材质。服务端运行在独立部署的 VPS 环境（Node 22 + PostgreSQL）。

## 主要功能

- **原生 Metal 3D 洗衣房与 2D 看板**：有 3D 场景的楼栋支持交互式环视、点击聚焦半屏详情与底部快捷机位栏，同时提供 2D 列表与卡片视图，按最快可用自动排序；3D 引擎按硬件 GPU 耗时在 120 / 80 / 60 / 30 帧之间自适应调节，静止画面自动降为 0 帧以省电。
- **登记、取衣与排队**：支持跟随设备剩余时间或自定义时长（洗衣机 1–180 分钟含 6 分钟桶自洁，烘干机 10–180 分钟），公开展示备注、消毒剂与自清洁标记；支持乐观取衣、超时未取提醒、机器排队与常洗时段收藏提醒。
- **系统推送、灵动岛与小组件**：完整接入 Apple 原生 APNs 推送（支持未登录预开启提醒、锁屏隐私预览与本机测试推送）、ActivityKit 灵动岛实时倒计时，以及 4 种 WidgetKit 小组件（桌面 2×2、桌面 4×2、锁屏圆形水波纹、锁屏矩形进度条）。倒计时归零但设备尚未确认完成时，界面严格显示“即将完成 · 等待设备确认”，不误报已结束。
- **AI 洗衣助手**：支持 SSE 流式回答、深度思考切换、照片识图、火山引擎豆包实时流式语音输入（未说话 15 秒或说话后静默 3 秒自动停止），以及个人记忆与只读 MCP 令牌管理。
- **楼栋频道与好友协作**：支持公共频道与楼栋频道交流、回复、长按头像 `@提及`、图片静态压缩与 H.264 短视频转码上传；支持二维码加好友、分享看板、请好友代取及衣物私聊。
- **Siri 与快捷指令**：内置 Apple App Intents，可通过 Siri、快捷指令、聚焦搜索或操作按钮查询空闲洗衣机、查看洗衣进度、确认取衣或直达指定页面。
- **志愿巡检与管理后台**：具备对应权限的账号可按楼栋整轮提交巡检记录，或在纯内存态防录屏保护的管理后台中处理用户、机器映射、时长校准、公告、站点、遥测、审计日志、成员权限及临时访问码。

## 仓库结构

```text
WeShirt-For-iOS/
├── project.yml                  # XcodeGen 工程定义
├── Config/                      # Base / Debug / Release xcconfig 与 TestFlight 导出模板
├── App/
│   ├── WeShirtApp.swift         # 应用入口、5 栏导航、深链与 App Intents 挂载
│   ├── DesignSystem/            # 主题配色、液态玻璃修饰器与通用组件
│   ├── State/                   # AppStore 状态容器与主题存储
│   ├── Platform/                # 钉钉授权桥接、APNs/本地提醒、灵动岛、Siri App Intents
│   ├── Features/                # Room / Laundry / Assistant / Channels / Inspection / Admin / Settings
│   └── Resources/Assets.xcassets/ # 1024×1024 浅色、深色与着色模式应用图标
├── Widgets/                     # WidgetKit 扩展与 ActivityKit 灵动岛视图（仅读脱敏快照）
├── Packages/
│   ├── WeShirtCore/             # 纯 Swift 领域模型、网络客户端、时钟与缓存逻辑
│   ├── WeShirtRoomCore/         # 纯 Swift 3D 场景布局、相机、碰撞与自适应帧率逻辑
│   └── WeShirtRoomMetal/        # 原生 Metal 渲染器与 4 个 MSL 着色器
├── Tests/                       # WeShirtAppTests 单元测试与 WeShirtUITests 冒烟测试
└── scripts/                     # 发版前源码敏感信息扫描脚本
```

## 本地构建与测试

环境要求：macOS 15+、Xcode 16+（支持 iOS 18+ SDK）、[XcodeGen](https://github.com/yonaskolb/XcodeGen)。

1. **生成 Xcode 工程**：

   ```bash
   xcodegen generate
   ```

2. **运行 3 个 SwiftPM 模块测试**：

   ```bash
   swift test --package-path Packages/WeShirtCore
   swift test --package-path Packages/WeShirtRoomCore
   MTL_DEBUG_LAYER=1 swift test --package-path Packages/WeShirtRoomMetal
   ```

3. **构建并运行 iOS 模拟器测试（无需开发者证书）**：

   ```bash
   xcodebuild test \
     -project WeShirt.xcodeproj \
     -scheme WeShirtApp \
     -destination 'platform=iOS Simulator,name=iPhone 16 Pro' \
     CODE_SIGNING_ALLOWED=NO
   ```

4. **发版前源码脱敏扫描**：

   ```bash
   bash scripts/scan-release-source.sh
   ```

## TestFlight 分发与私有配置

- **Bundle ID**：主应用 `com.laoke.weshirt`，小组件扩展 `com.laoke.weshirt.widgets`。
- **App Group**：`group.com.laoke.weshirt`（仅存储脱敏后的小组件快照，不含任何登录令牌或个人备注，退出登录立即清空）。
- **私有签名与钉钉配置**：公开仓库不含任何签名证书、Apple Developer Team ID、APNs `.p8` 密钥或真实钉钉 AppKey。在本地打包机上创建被 `.gitignore` 忽略的 `Config/Local.xcconfig`：

  ```xcconfig
  DEVELOPMENT_TEAM = YOUR_TEAM_ID
  WESHIRT_DINGTALK_SCHEME = your-dingtalk-url-scheme
  ```

- **钉钉登录**：构建已集成 `DTAuthorizeSDK` 且设备已安装钉钉时，优先通过钉钉客户端授权。其他情况下，应用使用 `ASWebAuthenticationSession` 打开系统授权页，通过 `weshirt://auth/callback` 返回应用。
- **推送与关联域名**：正式 APNs 推送、灵动岛远程更新与 Universal Links 需在 Apple Developer 后台配置推送密钥、App Group 与关联域名，并在服务端配置对应环境变量。

## 致谢

感谢 [PA733 / Laundry-Status-Monitor](https://github.com/PA733/Laundry-Status-Monitor) 提供的基础参考支持。

MIT License. Made by Laoke.
