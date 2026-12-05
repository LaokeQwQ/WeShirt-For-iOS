# WeShirt-For-iOS 原生设计规格说明书

本规格说明书定义 WeShirt 原生 iOS 客户端及其配套服务端改造的完整技术方案。所有关键选型均已锁定，可直接作为编写实施计划与编码验收的唯一依据。首版 TestFlight 即达成与 Web PR #68、Android v0.1.12（build 30）100% 功能对等，内置原生 Metal 3D 洗衣房、硬件自适应帧率、钉钉原生登录、Apple 原生推送、灵动岛和四规格小组件。

---

## 一、项目背景、目标与已锁定决策总表

WeShirt 是一款基于海乐生活公开设备状态的校园宿舍洗衣看板应用，支持楼栋机位查看、洗衣登记、排队提醒、好友代取、社区讨论、AI 洗衣助手、志愿巡检与后台管理。现行生产环境已通过 Web PR #65 迁至独立 VPS（Node.js 22、Hono、Caddy、Pigsty PostgreSQL 17），固定域名为 `https://weshirt.laoker.cc`。

Android 端已迭代至 v0.1.12（build 30，PR #42），沉淀了大量跨端交互规则、并发会话保护和程序化 3D 渲染验证经验。本次规划新建独立原生 iOS 仓库，全面复用最新生产后端接口，仅补齐 iOS 平台必需的服务端能力，不引入任何 WebView 壳或第三方推送 SDK。

### 1.1 已锁定决策总表

| 决策维度 | 锁定结论 | 约束与影响范围 |
| --- | --- | --- |
| 首版 TestFlight 范围 | 与 Web PR #68、Android v0.1.12 达成 **100% 功能对等** | 包含全部 5 个主标签、桂园与柳园原生 3D、自适应帧率、APNs、灵动岛、小组件、AI 助手、频道与媒体转码、好友与代取、整轮巡检、12+2 管理后台；内部按纵向阶段分批开发与验证，全部验收通过后发布首个 TestFlight 构建 |
| 最低系统版本与外观 | 最低 **iOS 18.0+**；iOS 26 及以上启用原生 Liquid Glass | 通过 `#available(iOS 26, *)` 使用 SwiftUI `.glassEffect(_:in:)`；iOS 18 回退标准系统 Material 与圆角卡片，遵守「减弱动态效果」与「降低透明度」 |
| 仓库与标识 | 独立 GitHub 仓库 **`WeShirt-For-iOS`**（`dev -> main`） | 主应用 Bundle ID：`com.laoke.weshirt`；小组件与灵动岛扩展：`com.laoke.weshirt.widgets`；App Group：`group.com.laoke.weshirt` |
| 工程生成与模块化 | **`XcodeGen`**（`project.yml`）+ 本地 SwiftPM 模块 | 拆分为 `WeShirtCore`、`WeShirtRoomCore`、`WeShirtRoomMetal`、`WeShirtApp`、`WeShirtWidgets` 五个模块，禁止手工维护巨型 `.xcodeproj` 合并冲突 |
| 原生 3D 引擎 | 原生 **Metal（`MTKView`）**，置于 `RoomRendererProtocol` 之后 | 1 次阴影渲染通道 + 1 次主渲染通道 + 4 个 MSL 着色器；直接读逐顶点 RGBA；用 `MTLCommandBuffer.gpuStartTime` / `gpuEndTime` 采集真实硬件 GPU 耗时；静止 0 帧停刷；ProMotion 阶梯 `[120, 80, 60, 30]` 与分辨率缩放 `1.0 / 0.9 / 0.8` |
| Mac 构建与发布协作 | **SSH 直连用户 Mac**（局域网或 Tailscale） | 在用户 Mac 上执行 `xcodegen`、`swift test`、`xcodebuild`、模拟器 UI 与 3D 截图测试、签名归档与 TestFlight 上传；签名证书、描述文件与私钥只保留在用户 Mac |
| 分发策略 | **仅走 TestFlight**（不针对 App Store 妥协校园功能） | 先发内测（最多 100 人），再开放外测公开链接（最多 10,000 人，附 Beta App Review 测试说明）；「关于」页更新为当前 VPS 部署说明，保留完整校园体验 |
| 钉钉登录与首次建号 | 纯官方钉钉 iOS SDK（`DTAuthorizeSDK`）+ 服务端首次自动建号 | 强制 `forbidWebAuth = YES`，未装钉钉只做清晰提示，不跳浏览器或 WebView；服务端在 PostgreSQL 事务锁内放开原生首次登录自动建号 |
| 通知、灵动岛与小组件 | 纯 Apple 原生栈（`UserNotifications` + APNs + ActivityKit + WidgetKit） | 服务端用 Node 22 `node:http2` + `.p8` ES256 JWT 直连 APNs（零第三方推送 SDK）；Live Activity 支持本地启动、Push-to-Start 与 Push-to-Update；小组件支持桌面 `systemSmall`、`systemMedium` 与锁屏 `accessoryCircular`、`accessoryRectangular` |
| 服务端改造策略 | 在 `work/publish`（`dev -> master`）增量改造 | 动手前先核查并保留工作树现有的 20 处未提交改动；完成 4 项必需改动与 2 项推荐改动；首版频道页采用 30 秒 HTTP 轮询 + APNs `@` 推送 |

### 1.2 内部研发与验收推进顺序

虽然首个公开交付物是全量对等的 TestFlight 构建，但内部研发严格按 5 个纵向阶段推进，每阶段产出可独立跑通的自动化测试与模拟器/真机证据：

1. **阶段 0（后端改造与 Mac 联通）**：核查并保护 `work/publish` 现有改动，上线 4 项必需 + 2 项推荐后端改造；验证 SSH 连接用户 Mac、Xcode 工具链、Apple Developer 标识与钉钉 iOS 配置。
2. **阶段 1（工程骨架、纯 Swift 核心与 Metal 3D）**：建立 `WeShirt-For-iOS` 与 `XcodeGen` 配置；实现 `WeShirtCore`、`WeShirtRoomCore`、`WeShirtRoomMetal` 及全部单测（API 并发刷新、计时排序、3D 绕序背面剔除、自适应帧率）；跑通钉钉登录、冷启动缓存、洗衣房 2D/3D、我的洗衣全套读写与基础设置页。
3. **阶段 2（Apple 原生通知、灵动岛与小组件）**：打通 APNs 提醒与静默唤醒、本机测试推送、ActivityKit 本地与远程推送、WidgetKit 四规格小组件与 App Group 快照，在真机完成全链路验收。
4. **阶段 3（AI 助手、频道与好友协作）**：补齐 AI 流式对话（SSE / 识图 / WAV 语音 / 深度思考 / 记忆 / 只读 MCP）、频道目录与消息流（含图片与 H.264 视频转码）、好友二维码与 Universal Link、防骚扰联系、代取与全屏大屏看板。
5. **阶段 4（巡检、12+2 管理后台与首个 TestFlight 发布）**：补齐楼栋巡检与 14 项管理后台、补全 XCUITest 回归与 `PrivacyInfo.xcprivacy` 隐私清单、完成脱敏扫描，在 Mac 上签名归档并上传首个全量 TestFlight 构建。

---

## 二、总体架构与双仓模块边界

系统跨两个仓库协作：`WeShirt`（`work/publish`，VPS 单进程服务端与 Web）和 `WeShirt-For-iOS`（独立原生 iOS 工程）。服务端继续作为唯一业务数据源与推送调度中心；iOS 端通过本地 SwiftPM 包将纯业务逻辑、纯 3D 几何数学和 GPU/UI 平台层彻底隔离。

### 2.1 双仓与运行时总体架构图

```mermaid
flowchart LR
    subgraph iOSDevice["iPhone 设备运行环境 (iOS 18+ / iOS 26 Liquid Glass)"]
        app["WeShirtApp (SwiftUI 5 大标签 + 巡检 + 管理后台)"]
        core["WeShirtCore (API + Keychain CAS + 时钟 + 缓存)"]
        roomCore["WeShirtRoomCore (纯 Swift 几何 + 射线 + 帧率策略)"]
        roomMetal["WeShirtRoomMetal (MTKView + 4 个 MSL 着色器)"]
        widgets["WeShirtWidgets (WidgetKit 4 规格 + ActivityKit 灵动岛)"]
        appGroup["App Group 共享区 (group.com.laoke.weshirt)"]
        keychain["iOS Keychain (ma1/mr1 凭证 + installationId)"]
        dingApp["本地钉钉客户端 (DTAuthorizeSDK + Universal Link)"]

        app --> core
        app --> roomMetal
        roomMetal --> roomCore
        app --> appGroup
        app --> keychain
        core --> keychain
        widgets --> appGroup
        widgets --> core
        app -.->|"原生拉起与回调"| dingApp
    end

    subgraph AppleInfra["Apple 平台基础设施"]
        apns["APNs HTTP/2 网关 (alert / background / liveactivity)"]
        aasaCdn["Apple AASA CDN (Universal Links 校验)"]
    end

    subgraph VPS["WeShirt 独立 VPS (weshirt.laoker.cc)"]
        caddy["Caddy 反向代理 (HTTPS 443)"]
        node["Node.js 22 + Hono 单进程服务 (tools/vps/index.mjs)"]
        mobileAuth["mobile-auth.js (iOS/Android PKCE + 事务锁建号)"]
        mobilePush["mobile-push.js (FCM / U-Push / APNs HTTP/2)"]
        scheduler["runSync 定时同步与推送排空"]
        pg["Pigsty PostgreSQL 17 (业务表 + 原子 CAS 表)"]

        caddy --> node
        node --> mobileAuth
        node --> mobilePush
        node --> scheduler
        mobileAuth --> pg
        mobilePush --> pg
        scheduler --> pg
    end

    core -->|"HTTPS JSON / SSE / 二进制媒体"| caddy
    mobilePush -->|"node:http2 + .p8 ES256 JWT"| apns
    apns -->|"提醒 / 静默唤醒 / 灵动岛更新"| iOSDevice
    aasaCdn -->|"GET /.well-known/apple-app-site-association"| caddy
```

### 2.2 `WeShirt-For-iOS` 仓库目录与 SwiftPM 模块依赖图

`WeShirt-For-iOS` 使用 `XcodeGen` 管理工程配置（`project.yml`），所有共享逻辑放入本地 Swift Package，确保核心模块和 3D 数学模块不依赖 `UIKit`、`Metal` 或模拟器即可毫秒级运行 `swift test`。

```text
WeShirt-For-iOS/
├── project.yml                      # XcodeGen 清单：主应用、Widget Extension、UnitTests、UITests
├── Config/
│   ├── Base.xcconfig                # 最低版本 iOS 18.0、版本号、Swift 6 并发检查
│   ├── Debug.xcconfig               # 调试包允许切换服务地址、APNs sandbox 标记
│   └── Release.xcconfig             # 固定 https://weshirt.laoker.cc、APNs production 标记
├── Packages/
│   ├── WeShirtCore/                 # 纯 Swift 包（Foundation / CryptoKit / Security）
│   │   ├── Sources/WeShirtCore/
│   │   │   ├── Auth/                # KeychainSessionStore、CAS 并发刷新、PKCE、登录预热
│   │   │   ├── Network/             # APIClient、SSE 解码器、幂等键重试、错误事件 ID
│   │   │   ├── Domain/              # 模型、单调时钟偏差、计时投影、排序、乐观取衣墓碑
│   │   │   ├── Cache/               # PublicRoomCache、SavedLaundry、AppGroupSnapshotStore
│   │   │   └── Push/                # EventRevisionLedger、通知去重、固定深链白名单
│   │   └── Tests/WeShirtCoreTests/
│   ├── WeShirtRoomCore/             # 纯 Swift 3D 核心包（零 GPU / 零 UIKit 依赖）
│   │   ├── Sources/WeShirtRoomCore/
│   │   │   ├── RoomModels.swift
│   │   │   ├── WebRoomProjection.swift
│   │   │   ├── RoomLayout.swift     # 桂园 9 机位 + 柳园 7 机位 + 局部 AABB 射线拾取
│   │   │   ├── RoomGeometry.swift   # MeshBuilder CCW 绕序、机身、内筒、提衣筋、耳切衣物、设施
│   │   │   ├── RoomNumberPlate.swift# 3×5 点阵物理编号牌合批网格
│   │   │   ├── RoomOverview.swift   # 24 步二分自适应全景框选
│   │   │   ├── RoomInteractions.swift# 相机飞行、窗扇与空水龙头平滑动画、动态把手包围盒
│   │   │   └── AdaptiveFrameController.swift # 硬件帧率阶梯、预热、冷却与温控策略
│   │   └── Tests/WeShirtRoomCoreTests/
│   └── WeShirtRoomMetal/            # 薄 Metal 渲染包（依赖 WeShirtRoomCore + MetalKit）
│       ├── Sources/
│       │   ├── WeShirtRoomShaderTypes/  # 独立 C 头文件目标（满足 SwiftPM 禁止混编限制）
│       │   │   ├── include/RoomCommon.h
│       │   │   └── RoomCommon.c
│       │   └── WeShirtRoomMetal/
│       │       ├── RoomRendererProtocol.swift
│       │       ├── MetalRoomRenderer.swift
│       │       ├── LaundryRoomMetalView.swift
│       │       └── Shaders/
│       │           ├── RoomShadow.metal
│       │           ├── RoomSurfaces.metal
│       │           ├── RoomDrum.metal
│       │           ├── RoomGlass.metal
│       │           └── RoomLights.metal
│       └── Tests/WeShirtRoomMetalTests/
├── App/                             # WeShirtApp 主工程目标
│   ├── WeShirtApp.swift
│   ├── AppDelegate.swift            # APNs 令牌回调、UNUserNotificationCenterDelegate、钉钉回调
│   ├── DesignSystem/                # 主题、配色、Liquid Glass 条件修饰器、半屏样式
│   ├── Features/
│   │   ├── Room/                    # 洗衣房 2D/3D、半屏机器详情、全屏大屏看板
│   │   ├── Laundry/                 # 我的洗衣、登记、排队、收藏时段、催取凭证、好友与代取
│   │   ├── Assistant/               # AI 洗衣助手、SSE、识图、WAV 语音、记忆与只读 MCP
│   │   ├── Channels/                # 频道目录、消息流、机器留言板、媒体压缩与私有预览
│   │   ├── Inspection/              # 楼栋整轮巡检与全景上传
│   │   ├── Admin/                   # 12 项常规 + 2 项总管专属后台
│   │   └── Settings/                # 11 组设置、开屏公告、小组件管理、TestFlight 更新检查
│   ├── Platform/
│   │   ├── DingTalk/                # DTAuthorizeSDK Objective-C 桥接封装
│   │   ├── Notifications/           # PushCoordinator、本地提醒核验、权限引导
│   │   └── LiveActivity/            # LaundryLiveActivityManager（本地 + 远程令牌同步）
│   ├── Info.plist
│   ├── WeShirt.entitlements
│   └── PrivacyInfo.xcprivacy
├── Widgets/                         # WeShirtWidgets 扩展目标（WidgetKit + ActivityKit）
│   ├── WeShirtWidgetsBundle.swift
│   ├── LaundryWidgetProvider.swift  # 仅任务中刷新与 finishAt 时间线切换
│   ├── Views/                       # systemSmall、systemMedium、accessoryCircular 水波球、accessoryRectangular
│   ├── LiveActivity/                # LaundryActivityAttributes + 灵动岛与锁屏视图
│   ├── Info.plist
│   ├── WeShirtWidgets.entitlements
│   └── PrivacyInfo.xcprivacy
├── Tests/
│   ├── WeShirtAppTests/             # ViewModel 集成测试与状态机测试
│   └── WeShirtUITests/              # XCUITest 冷启动、5 标签、半屏详情、3D 渲染截图回归
└── .github/workflows/ios.yml        # dev -> main 晋升检查、脱敏扫描与 SwiftPM 校验
```

```mermaid
flowchart TD
    appTarget["WeShirtApp (主应用 Target)"]
    widgetTarget["WeShirtWidgets (WidgetKit + ActivityKit Extension)"]
    corePkg["WeShirtCore (纯 Swift Package)"]
    roomCorePkg["WeShirtRoomCore (纯 Swift Package)"]
    shaderTypesPkg["WeShirtRoomShaderTypes (C 头文件 Target)"]
    roomMetalPkg["WeShirtRoomMetal (MetalKit + MSL)"]
    dtSdk["DTAuthorizeSDK (钉钉官方 iOS SDK)"]
    coreTests["WeShirtCoreTests (XCTest)"]
    roomTests["WeShirtRoomCoreTests (XCTest)"]
    metalTests["WeShirtRoomMetalTests (Metal 离屏测试)"]
    uiTests["WeShirtUITests (XCUITest)"]

    appTarget --> corePkg
    appTarget --> roomMetalPkg
    appTarget --> dtSdk
    widgetTarget --> corePkg
    roomMetalPkg --> roomCorePkg
    roomMetalPkg --> shaderTypesPkg
    coreTests --> corePkg
    roomTests --> roomCorePkg
    metalTests --> roomMetalPkg
    uiTests --> appTarget
```

---

## 三、服务端 `WeShirt` 底座改造规格

所有服务端改造在 `work/publish` 的 `dev` 分支实施，验证通过后按 `dev -> master` 晋升部署到独立 VPS。

### 3.1 并发改动保护约定

核查期间 `work/publish` 工作树已存在 20 处未提交改动（涉及 `tools/vps/scheduler.mjs`、`tools/vps/index.mjs`、`packages/core/haier.js`、`tools/cloudbase-fn/weshirt-channel-gateway/index.mjs` 及多处前端文件）。改动服务端前必须先执行以下步骤：

1. 运行 `git -C work/publish status` 与 `git -C work/publish diff --stat`，确认现有改动是已提交还是仍在开发。
2. 绝不执行 `git checkout --`、`git reset --hard` 或覆盖现有文件；若现有改动尚未合入，在其之上建立独立特性分支或等待其先合入 `dev` 再基于最新提交变基。
3. 改动范围严格限定在移动认证、移动推送、原子存储命名空间、静态路由与小组件快照接口，不触碰无关的调度器与前端代码。

### 3.2 必需改动一：钉钉原生登录支持 iOS 与首次自动建号

**涉及文件**：`packages/core/mobile-auth.js`、`packages/core/mobile-store.js`、`server/mobile.js`、`server/app.js`、`tools/vps/database.mjs`。

1. **环境变量扩展**（配置于 VPS `/etc/weshirt/runtime.env`）：
   - `MOBILE_IOS_BUNDLE_ID`：默认 `com.laoke.weshirt`。
   - `DINGTALK_IOS_CLIENT_ID`、`DINGTALK_IOS_CLIENT_SECRET`、`DINGTALK_IOS_REDIRECT_URI`：可选独立配置；未单独填写时自动回退读取现有的 `DINGTALK_MOBILE_CLIENT_ID`、`DINGTALK_MOBILE_CLIENT_SECRET`、`DINGTALK_MOBILE_REDIRECT_URI`（支持钉钉同一移动应用同时绑定 Android 与 iOS，也支持拆分独立应用）。
   - `MOBILE_AUTO_CREATE_ACCOUNT`：在 VPS PostgreSQL 单库环境下默认开启（`'true'`），要求底层同时满足 `store.kind === 'postgres'` 且 `atomicStore.consistency === 'linearizable'` 才生效；旧版最终一致 KV 环境下保持禁用。

2. **能力发现 `GET /api/mobile/config`**（保持对现有 Android build 30 100% 向后兼容）：
   - 保留原有顶层字段 `protocolVersion`、`packageName`、`auth`、`push`、`realtime`、`widget`，避免破坏 Android 解析。
   - 新增可选查询参数 `?platform=ios`，同时在顶层增量输出 `platforms.ios`：
   ```json
   {
     "protocolVersion": 1,
     "packageName": "com.laoke.weshirt",
     "auth": {
       "enabled": true,
       "provider": "dingtalk-native",
       "authCodeType": "dingtalk-ddopenauth",
       "reason": null,
       "accessTokenTtlSeconds": 900,
       "refreshTokenTtlSeconds": 2592000
     },
     "push": {
       "registrationEnabled": true,
       "providers": ["fcm", "upush", "apns"]
     },
     "realtime": { "transport": "http", "minRefreshIntervalSeconds": 30 },
     "widget": { "enabled": true },
     "platforms": {
       "ios": {
         "bundleId": "com.laoke.weshirt",
         "authEnabled": true,
         "pushProviders": ["apns"],
         "liveActivityEnabled": true
       }
     }
   }
   ```

3. **发起挑战 `POST /api/mobile/auth/challenge`**：
   - 请求体允许白名单：`{ installationId, state, codeChallenge, platform, packageName?, bundleId? }`。
   - 校验规则：
     - `platform === 'android'` 时，要求 `packageName === MOBILE_PACKAGE` 且不能传 `bundleId`。
     - `platform === 'ios'` 时，接受 `bundleId === MOBILE_IOS_BUNDLE_ID`（同时兼容传 `packageName === MOBILE_IOS_BUNDLE_ID`，二者不可冲突）。
     - 保留原有 `installationId`、`state`（`/^[A-Za-z0-9_-]{16,80}$/`）、`codeChallenge`（43 位 Base64URL）及限频（全局 120 次/分、单设备 5 次/分）。
   - 挑战对象持久化增加 `platform` 与 `bundleId`，响应返回：
     `{ challengeId, state, expiresIn: 180, provider: { clientId, scope: "openid", packageName, bundleId, redirectUri } }`。
     其中 `redirectUri` 继续由 `validRedirect()` 严格校验为 `https://` Universal Link 地址。

4. **授权码换会话 `POST /api/mobile/auth/exchange` 与首次自动建号**：
   - **双套钉钉凭据边界**：`packages/core/mobile-auth.js` 的 `provider.exchange(authCode)` 按挑战记录的 `platform` 读取移动应用凭据（`DINGTALK_IOS_*`，未单独配置则回退 `DINGTALK_MOBILE_*`），调 `exchangeUserCode(authCode)` 与 `fetchUserMe(accessToken)`，并将返回值扩展为 `{ unionId, nick, avatarUrl, mobile }`。随后的组织成员核验（`getUserIdByUnionId`）和手机号补查（`getUserProfile`）必须沿用企业应用凭据 `createDingTalk(env)`，不可混用移动应用凭据。
   - **账号查找与首次建号流程**（复用 `packages/core/account.js` 的 `findExistingUser`、`packages/core/profile.js` 的 `buildUser` / `normalizeAvatarUrl`、`packages/core/auth.js` 的 `newUserId`，并将 `server/app.js` 的 `nickFromDing` / `ensureUniqueNick` 抽离或作为回调注入 `createMobileAuth`）：
     1. 校验 `unionId` 非空且长度不超过 256。
     2. 先查 `userByUnionId:<unionId>`；未命中则以企业应用凭据调 `getUserIdByUnionId(unionId)` 校验该钉钉号是否属于本校企业组织，拿到 `dingUserId` 后再按需补查 `getUserProfile(dingUserId)` 补全 `mobile`，接着查 `userByDing:<dingUserId>` 和 `findExistingUser(store, { dingUserId, unionId, mobile })`。
     3. **若非本校企业组织成员（`getUserIdByUnionId` 无法换出 `dingUserId`）**：拒绝建号并返回 `403 account_not_in_org`（「此钉钉账号未加入所属组织，无法登录」），杜绝外部账号灌入。
     4. **若确认属于组织但尚未建站内账号**：在 `atomicStore` 获取按 `SHA-256(unionId)` 派生的短租约锁 `mobile:account-lock:<digest>`（TTL 15 秒，在 PostgreSQL 事务内串行化防并发重复建号），重查 `userByUnionId` 与 `userByDing` 仍为空后：
        - 调用 `buildUser(newUserId())` 生成新用户，沿用 `nickFromDing` + `ensureUniqueNick` 生成不重名默认昵称并标记 `nickAuto = true`，存在钉钉头像时经 `normalizeAvatarUrl` 写入并标记 `avatarAuto = true`；
        - 写入 `user:<id>`、`userByDing:<dingUserId>`、`userByUnionId:<unionId>`，**不写已废弃的 `takeCode:` 与网页端专用的 `userByDevice:`**；
        - 若命中老用户，仅补齐缺失的 `dingUnionId` 索引，绝不覆盖老用户自己修改过的 `nick` 和 `avatarUrl`。
     5. 若账号已被禁用或封禁，返回 `403 account_disabled`。
     6. 签发 `ma1.<sessionId>.<access>`（15 分钟）和 `mr1.<sessionId>.<refresh>`（滑动 30 天、硬上限 90 天）。

### 3.3 必需改动二：APNs HTTP/2 推送通道与本机测试推送

**涉及文件**：`packages/core/mobile-push.js`、`server/mobile.js`（`server/client-push-test.js` 无需修改接口路径，自动复用 `mobilePush.testInstallation`）。

1. **环境变量配置**（仅存 VPS `/etc/weshirt/runtime.env`，权限 `0640 root:weshirt`）：
   - `APNS_TEAM_ID`（10 位 Apple Team ID）
   - `APNS_KEY_ID`（10 位 APNs Auth Key ID）
   - `APNS_PRIVATE_KEY`（`.p8` PKCS#8 PEM 私钥，支持 `\n` 转义）
   - `APNS_BUNDLE_ID`（默认 `com.laoke.weshirt`）
   - `APNS_ALLOW_SANDBOX`（默认 `'true'`，允许 Xcode Debug 真机发往沙盒网关）

2. **设备安装注册扩展 `PUT /api/mobile/installations/:installationId`**：
   - 请求体允许白名单扩展为：
     `['provider', 'token', 'notificationsEnabled', 'appVersion', 'platform', 'pushEnvironment', 'liveActivityPushToStartToken']`。
   - 校验规则：
     - `provider` 白名单扩展为 `['fcm', 'upush', 'apns']`。
     - `provider === 'apns'` 时，校验 `token` 为 64–256 位十六进制字符串（`/^[0-9a-fA-F]{64,256}$/`），`pushEnvironment` 须为 `'production'` 或 `'sandbox'`（默认 `'production'`；若 `APNS_ALLOW_SANDBOX !== 'true'` 则拒绝 `'sandbox'`）。
     - `liveActivityPushToStartToken` 可选，允许 `null` 或 64–256 位十六进制字符串。
   - 退出登录（`POST /api/mobile/auth/logout`）时同步清空 `token` 与 `liveActivityPushToStartToken`，防止旧账号推送串发到新登录账号。

3. **Node 22 `node:http2` APNs 发送器设计**：
   - **JWT 签发**：使用 Web Crypto 导入 `.p8` ECDSA P-256 私钥，签发 `{ alg: "ES256", kid: APNS_KEY_ID }` + `{ iss: APNS_TEAM_ID, iat }` 的 Token，内存中按 50 分钟缓存（Apple 有效期 60 分钟），遇到 HTTP `403 ExpiredProviderToken` 时主动清缓存重签一次。
   - **连接池**：按 `production`（`https://api.push.apple.com`）和 `sandbox`（`https://api.sandbox.push.apple.com`）各自维持 1 条 `http2.connect` 持久连接，带空闲保活、GOAWAY 与错误自动重建，单次请求超时 8 秒。
   - **载荷分流**：
     - **可见通知**（`QUEUE_THREE_MINUTES`、`TASK_FINISHED`、`ESTIMATED_END`、`CHAT_MENTION`、`PICKUP_REQUEST`、`ANNOUNCEMENT`）：
       - 请求头：`apns-push-type: alert`、`apns-topic: <APNS_BUNDLE_ID>`、`apns-priority: 10`、`apns-expiration: <unixSec>`，以及按语义分桶的 `apns-collapse-id`：**`ESTIMATED_END` 与 `TASK_FINISHED` 统一使用 `task:<taskId>:end`**（确保 App 被系统杀后台时，平台确认完成推送也能由 iOS 原地替换掉同任务的估算结束通知），`QUEUE_THREE_MINUTES` 使用 `task:<taskId>:lead`，其余事件使用 `<eventId>`。
       - 紧急级别映射：`TASK_FINISHED`、`QUEUE_THREE_MINUTES`、`PICKUP_REQUEST` 使用 `"interruption-level": "time-sensitive"`；`ESTIMATED_END`、`CHAT_MENTION`、`ANNOUNCEMENT` 使用 `"interruption-level": "active"`。
       - 载荷不含 `"mutable-content": 1`（工程不含 `UNNotificationServiceExtension` 目标）。请求体示例：
       ```json
       {
         "aps": {
           "alert": { "title": "1 号洗衣机已完成", "body": "请尽快前往取衣，避免后续同学等待。" },
           "sound": "default",
           "interruption-level": "time-sensitive",
           "thread-id": "laundry:t_xxx"
         },
         "weshirt": {
           "eventId": "push_xxx",
           "revision": "1",
           "kind": "TASK_FINISHED",
           "taskId": "t_xxx",
           "finishAt": "2026-12-05T07:30:00.000Z",
           "serverConfirmed": "true"
         }
       }
       ```
     - **静默唤醒**（`TASK_REGISTERED`，用于跨端登记后唤醒 iOS 刷新小组件与任务缓存）：
       - 请求头：`apns-push-type: background`、`apns-topic: <APNS_BUNDLE_ID>`、`apns-priority: 5`、`apns-expiration: <now + 600>`。
       - 请求体：`{ "aps": { "content-available": 1 }, "weshirt": { "eventId": "...", "revision": "1", "kind": "TASK_REGISTERED", "taskId": "..." } }`。
   - **失效令牌自动清理**：APNs 返回 HTTP `410`（`Unregistered`）或 HTTP `400` 且 `reason` 为 `BadDeviceToken` / `DeviceTokenNotForTopic` 时，返回 `{ ok: false, gone: true }`，沿用现有原子 CAS 逻辑自动清除该设备令牌并从发送索引移除。

### 3.4 必需改动三：Universal Links（`apple-app-site-association`）

**涉及文件**：`tools/cloudbase-run/service.mjs`、`tools/vps/Caddyfile`、静态文件或动态路由。

1. 在 `tools/cloudbase-run/service.mjs` 的路由入口优先处理 `GET` 与 `HEAD` 请求的 `/.well-known/apple-app-site-association`（避免落入 SPA `index.html` 回退）：
   - 由环境变量 `APNS_TEAM_ID` 与 `APNS_BUNDLE_ID` 动态拼出 `appIDs: ["<TeamID>.<BundleID>"]`，未配置 `APNS_TEAM_ID` 时返回 404，防止硬编码占位符。
   - 响应头固定输出：`HTTP 200`、`Content-Type: application/json; charset=utf-8`、`Cache-Control: public, max-age=3600`、`X-Content-Type-Options: nosniff`，**严禁任何 301/302/308 重定向**。
   - 返回正文：
   ```json
   {
     "applinks": {
       "details": [
         {
           "appIDs": ["<TeamID>.com.laoke.weshirt"],
           "components": [
             { "/": "/auth/ios-callback*", "comment": "钉钉 iOS 统一授权 Universal Link 回调" },
             { "/": "/invite/*", "comment": "好友二维码与看板分享链接" },
             { "/": "/", "#": "/social*", "comment": "兼容现有 Web 与 Android 好友邀请哈希链接" },
             { "/": "/", "#": "/assistant*", "comment": "承接旧技能分享链接并提示已停用" }
           ]
         }
       ]
     }
   }
   ```
2. 在 `tools/vps/Caddyfile` 的 `@assets` 排除项中加入 `/.well-known/apple-app-site-association`，确保反代原样透传且无重定向。
3. 在 `service.mjs` 中为 `GET /auth/ios-callback*` 提供轻量 HTML 兜底页：已安装 WeShirt 的 iPhone 会由 Universal Link 直接拉起应用；若误在 Safari 或桌面浏览器打开，显示清晰的「请使用已安装 WeShirt 的 iPhone 返回应用完成登录」提示页，避免进入空白页或 SPA 报错路由。

### 3.5 必需改动四：ActivityKit Live Activity 远程令牌与推送调度

**涉及文件**：`packages/core/mobile-store.js`、`server/mobile.js`、`packages/core/mobile-push.js`、`server/app.js`、`server/social.js`。

1. **原子存储键命名空间（零数据库迁移）**：
   - 修改 `packages/core/mobile-store.js` 第 6 行正则，新增 `live-activity` 和 `account-lock` 命名空间：
     `/^mobile:(?:challenge|session|limit|installation|installation-index|push-users|admin-access-codes|live-activity|account-lock):[A-Za-z0-9_:-]{1,180}$/`。
   - PostgreSQL 底层 RPC（`weshirt_mobile_atomic_get` / `weshirt_mobile_atomic_cas`）只存 `SHA-256(key)` 摘要，无需改动表结构或执行 SQL 迁移。

2. **活动级 Push-to-Update 令牌接口**（强制 `ma1.*` 鉴权并校验 `session.installationId` 与任务归属）：
   - **`PUT /api/mobile/live-activities/:taskId`**：
     - 请求体：`{ installationId, activityToken, pushEnvironment }`（`activityToken` 为 64–256 位十六进制）。
     - 校验目标任务属于当前用户且未完成/未归档，原子写入 `mobile:live-activity:<userId>:<taskId>`（支持同一用户最多 5 台 iOS 设备，记录 `{ installationId, activityToken, pushEnvironment, lastSentHash, updatedAt }`，TTL 24 小时）。
   - **`DELETE /api/mobile/live-activities/:taskId`**：
     - 请求体或参数指明 `installationId`，从 `mobile:live-activity:<userId>:<taskId>` 移除本设备令牌（用户手动划掉灵动岛或退出登录时调用）。

3. **APNs Live Activity 推送触发点与载荷**：
   - 公共请求头：`apns-push-type: liveactivity`、`apns-topic: <APNS_BUNDLE_ID>.push-type.liveactivity`、`apns-priority: 10`（常规时间微调可用 `5`）。
   - **触发点 A — 跨端自动拉起（`event: "start"`）**：`POST /api/tasks` 成功登记洗衣或烘干后，扫描该用户名下存在 `liveActivityPushToStartToken` 的 iOS 安装记录（不含刚刚本地已启动的同一设备，或在载荷中带 `taskId` 供客户端幂等合并），发送：
     ```json
     {
       "aps": {
         "timestamp": 1764918000,
         "event": "start",
         "attributes-type": "LaundryActivityAttributes",
         "attributes": {
           "taskId": "t_xxx",
           "machineId": "1F-01",
           "machineName": "桂园 1 号洗衣机",
           "kind": "washer",
           "dormBuilding": "guiyuan"
         },
         "content-state": {
           "phase": "running",
           "startAtEpoch": 1764918000,
           "endAtEpoch": 1764919800,
           "completionConfirmed": false,
           "timingSource": "upstream",
           "timeOffsetMinutes": 0,
           "updatedAtEpoch": 1764918000
         },
         "stale-date": 1764919800,
         "alert": { "title": "洗衣已开始", "body": "桂园 1 号洗衣机 · 预计 30 分钟后完成" }
       }
     }
     ```
   - **触发点 B — 状态与校时更新（`event: "update"`）**：`runSync` 每次拉取上游完成后，对活跃任务执行 `resolveMachineTime`。只要计算出的 `content-state` 摘要发生变化（如校准后 `endAtEpoch` 变动 `>= 60` 秒、`phase` 在 `running` / `finishing` / `awaiting_confirmation` / `completed` / `fault` 之间切换、或 `completionConfirmed` 变为 `true`），就向已登记的 `activityToken` 发送 `event: "update"`，并附带 `"stale-date": endAtEpoch`（到达预计结束时间即触发系统切入陈旧态视图，避免 App 挂起时停留在过期倒计时）。
   - **触发点 C — 自动结束（`event: "end"`）**：在 `POST /api/tasks/:id/take`、`DELETE /api/tasks/:id`、好友代取 `POST /api/social/pickups/:id/respond`（`action: "complete"`）及任务过期清理时，立即下发 `event: "end"` 和 `"dismissal-date": <now>`（即时撤下）并删除对应原子记录。

### 3.6 推荐改动（随后端改造同步上线）

1. **统一 `GET /api/mobile/widget-snapshot` 计时精度**（`server/mobile.js`）：
   - 当前第 87 行直接拿 `task.endAt` 比较 `Date.now()`。改造为复用 `/api/tasks` 同款 `resolveMachineTime` 投影，在响应顶层补齐 `serverNow`，在每条任务补齐 `machineName`（优先 `displayName`）、`completionConfirmed`、`timingSource`、`timeOffsetMinutes`、`timeStale`、`takeState`，保证小组件、灵动岛和主界面倒计时完全一致。
2. **新增 iOS 版本检测元数据与下载页更新**：
   - 在静态发布目录增加 `/updates/ios/latest.json`（`Cache-Control: no-store`），结构为 `{ version, build, minOs, testflightUrl, notes, publishedAt }`，供 iOS 设置页「应用更新」每 6 小时检查一次并跳转 TestFlight。
   - TestFlight 外测链接就绪后，更新 `cloudbase/downloads/index.html` 中 iOS 区域从「开发中」改为「通过 TestFlight 安装」。

---

## 四、客户端核心数据流、冷启动、钉钉登录与会话并发

### 4.1 固定服务地址与单向数据流

1. **服务地址**：Release 包固定指向 `https://weshirt.laoker.cc`，不向普通用户暴露地址编辑框；仅 Debug 构建允许在调试菜单切换本地或预发地址，且切换域名时立刻清空当前凭证、媒体缓存和公开缓存（与 Android `ServiceEndpoint.kt` / `ApiClient.kt` 一致）。
2. **状态架构**：主应用采用 Swift `@Observable` + `MainActor` 的单向状态容器 `AppStore`（对标 Android `AppViewModel.kt`），持有：
   - `generation: UInt64`（切换楼栋或切换账号递增）
   - `publicBoardRevision: UInt64`、`taskRevision: UInt64`（乐观写入与失效广播）
   - 串行 `Actor` 写锁 `MutationCoordinator`（防止重复提交登记、取衣或删单）
   - 短期内存元数据缓存：`/api/site` 缓存 30 秒，`/api/user/laundry-preferences` 与 `/api/user/announcements` 缓存 300 秒；下拉刷新或写入成功后立即清空。

### 4.2 冷启动快路径与无闪烁账号恢复

1. **同步读取首屏所需数据**：启动瞬间同步读取上次选择的楼栋、外观（浅色/深色/跟随系统）、配色、3D 画质，以及 Keychain 中同源会话标记和加密脱敏缓存（`cachedProfile`、`SavedLaundry`）。
2. **秒开缓存不闪登录页**：
   - 若本地存在上次楼栋，立即从 `Application Support/PublicRoomCache/`（排除 iCloud 备份 `isExcludedFromBackup = true`，按 `SHA-256(origin|building)` 命名，单文件上限 512 KB，最多留 6 栋楼，超 30 分钟标归档清空倒计时）读取公开机器快照，直接渲染 Tab 1「洗衣房」并允许只读查看机器详情。
   - 若本地存在同源会话，设置 `authReady = false`、`sessionRestoring = true`，但**保留上次缓存的 `profile`、楼栋和 `SavedLaundry` 任务卡片**，Tab 2「我的洗衣」直接展示只读的上次同步任务，等恢复完成后再解锁操作按钮，绝不短闪未登录页。
   - 仅当 Tab 1 尚未选楼、Tab 2 无离线任务，或用户停留在 Tab 3/4/5 需要鉴权的页面时，才展示轻量恢复占位。
3. **黄色历史数据提示条**：
   - 看板数据来自本地缓存（`boardFromCache == true`）时，顶部固定显示暖黄圆角提示条（浅色底 `#FFE7A3` / 深色字 `#534119`，深色模式反色），固定文案：**「正在显示历史数据，正在加载新数据中……」**。
   - 若请求返回 `stale`、`syncFailed` 或网络异常，显示错误横幅并附带 HTTP 状态码和可追溯 `eventId`（如 `状态码 503 · 事件 evt_...` 或 `连接错误 · 事件 client_...`）。
4. **前台轮询与防时钟偏差**：
   - 处于 `.active` 前台时每 **30 秒**（加 0–1.5 秒随机抖动）轮询 `/api/machines?dorm=...` 与 `/api/occupancy?dorm=...`；失败按 `30s -> 60s -> 120s` 退避；切后台立即停轮询，回前台立即刷新。
   - **单调时钟免疫手机改时间**：收到服务端 `serverNow` 时记录 `ProcessInfo.processInfo.systemUptime` 作为基准 `receivedUptime`；后续所有倒计时与快照年龄均按 `platformNow = serverNow + max(0, currentUptime - receivedUptime)` 计算，严禁直接拿 `finishAt - Date()` 算余时。
   - **乐观取衣与防回退墓碑**：`POST /api/tasks/:id/take` 返回 `occupancyReleased == true` 后，立刻递增 `taskRevision` 与 `publicBoardRevision`，本地将任务标为已取并写入已取墓碑（最多 100 条），同时立刻清除机器公开占用与「疑似未取」标记，并联动刷新 WidgetKit 与结束 Live Activity；登记成功和删除任务保留 90 秒 / 10 分钟本地墓碑，防止短暂旧读把新登记冲掉或把已删任务复活。

### 4.3 钉钉原生登录与 Keychain CAS 并发续期

1. **纯官方 SDK 登录流程（零浏览器回退）**：
   - 接入钉钉官方 `DTAuthorizeSDK`（通过独立 Objective-C 桥接层 `DingTalkAuthBridge` 暴露给 Swift，隔离第三方头文件）。
   - **无感预热**：用户在未登录状态下进入需要账号的页面时，后台预先生成 PKCE（`state` 32 字节随机、`codeVerifier` 64 字符、`codeChallenge = BASE64URL(SHA256(codeVerifier))`），调用 `POST /api/mobile/auth/challenge`（带 `platform: "ios"`、`bundleId: "com.laoke.weshirt"`、`installationId`）。点击登录按钮直接复用有效挑战。
   - **拉起规则**：调用 `ADTOpenAuthReq` 时强制设置 `req.forbidWebAuth = YES`、`req.targetAppUniversalLink = @"https://applink.dingtalk.com"`、`req.scope = @"openid"`、`req.responseType = @"code"`、`req.redirectUri = challenge.provider.redirectUri`。
   - **未安装处理**：发请求前通过 SDK 能力检测（配合 `LSApplicationQueriesSchemes` 中的 `dingtalk`、`dingtalk-open`、`dingtalk-sso`）判断是否安装并支持钉钉客户端；未安装或版本过低时直接弹出清晰引导提示（「请先安装或更新钉钉客户端后再登录」），**绝不拉起 Safari、SFSafariViewController 或 WebView**。
   - **回调校验与宽限**：App 通过 `onOpenURL` / `continueUserActivity`（Universal Link）接回回调，先恒定时间校验 `state` 和 5 分钟有效期，再调用 `POST /api/mobile/auth/exchange` 换取 `ma1`/`mr1` 令牌。仅 challenge 阶段的瞬态 `503` 允许 800 毫秒后换新 `state` 自动重试 1 次；**一次性 `authCode` 换票与 Token 刷新绝不自动重放**。若用户从钉钉手动切回但回调未到，等待 1.5 秒后再提示重新发起授权。

2. **Keychain 存储与单进程并发保护（零跨进程刷新竞争）**：
   - 凭证 JSON（`accessToken`、`refreshToken`、`accessExpiresAt`、`refreshExpiresAt`、`sessionId`、`userId`）与持久化的 `installationId`（UUID）只保存在主应用进程 `WeShirtApp` 的私有 Keychain 中，访问属性设为 `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`（严禁明文写入 `UserDefaults` 或参与 iCloud 备份）。
   - **进程边界收敛**：`WeShirtWidgets` 扩展进程**严格只读 App Group（`group.com.laoke.weshirt`）中的脱敏快照，不访问 Keychain 凭证，也不主动调用网络或 `POST /api/mobile/auth/refresh`**。全部会话刷新与快照写入统一由主应用 `WeShirtApp` 负责（覆盖前台轮询、登记/取衣操作、`TASK_REGISTERED` 静默推送唤醒和 `BGAppRefreshTask`），从根源消除跨进程刷新竞争，也无需为扩展开放 Keychain Sharing 权限。
   - **进程内并发刷新与防旧 401 误杀**：
     - 在 `WeShirtCore` 中用 Swift `actor TokenRefreshCoordinator` 按 `(origin, installationId)` 串行化主应用内全部并发续期请求；提前 30 秒主动触发 `POST /api/mobile/auth/refresh`。
     - 服务端采用单次 CAS 轮换 `mr1` 刷新令牌，客户端必须在后台任务保活窗口内原子写回新旧整对令牌，并通过 `SessionFence(origin, generation)` 和 `sameLogicalSession(sessionId)` 比较后再提交（CAS）。
     - 若前台延迟请求、`TASK_REGISTERED` 静默唤醒或 `BGAppRefreshTask` 携带旧的 `ma1` 收到 `401`，发现 Keychain 中已更新为新会话或同一逻辑会话的新令牌时直接丢弃旧错，绝不清空用户刚完成的新登录。
     - 仅 `GET` 请求以及携带相同 `Idempotency-Key` 的幂等写入（`POST /api/tasks`、`POST /api/tasks/:id/take`）允许在自动刷新成功后自动重试 1 次。

### 4.4 钉钉登录与令牌并发刷新时序图

```mermaid
sequenceDiagram
    participant U as 用户与主界面
    participant Auth as AuthCoordinator
    participant DT as 本地钉钉客户端
    participant API as VPS 后端服务
    participant KC as iOS Keychain

    U->>Auth: 点击钉钉登录
    Auth->>API: POST /api/mobile/auth/challenge (platform=ios, bundleId, PKCE)
    API-->>Auth: challengeId, state, clientId, redirectUri
    Auth->>DT: DTAuthorizeSDK 拉起 (forbidWebAuth=YES, Universal Link)
    alt 未安装或不支持钉钉
        DT-->>Auth: 不支持回调
        Auth-->>U: 提示安装或更新钉钉 (禁止切浏览器)
    else 用户在钉钉确认授权
        DT-->>Auth: Universal Link 回调 (authCode, state)
        Auth->>Auth: 恒定时间校验 state 与 5 分钟有效期
        Auth->>API: POST /api/mobile/auth/exchange (challengeId, verifier, authCode)
        API->>API: 查组织 dingUserId, 首次登录在事务锁内建号
        API-->>Auth: ma1 accessToken + mr1 refreshToken + user
        Auth->>KC: 原子写入凭证 (AfterFirstUnlockThisDeviceOnly)
        Auth-->>U: 恢复会话并刷新看板、任务与推送注册
    end

    Note over Auth,KC: 后续接口遇过期或 401 时串行刷新
    Auth->>Auth: TokenRefreshCoordinator 串行加锁
    Auth->>API: POST /api/mobile/auth/refresh (installationId, mr1)
    API-->>Auth: 新 ma1 + 新 mr1 (旧 mr1 作废)
    Auth->>KC: SessionFence CAS 原子替换整对凭证
```

---

## 五、全量功能对等规格

首版 TestFlight 完整覆盖 Web PR #68 与 Android v0.1.12 的全部界面和功能，不留残缺入口。

### 5.1 五大主标签导航与交互规范

底部导航固定 5 个标签，顺序与 Android 完全一致，顶栏取消手动刷新按钮，各主页面统一支持原生 `.refreshable` 下拉刷新：

| 顺序 | 标签名称 | 对应路由 | 核心内容与角标规范 |
| --- | --- | --- | --- |
| 1 | **洗衣房** | `/` | 顶栏显示品牌名 `WeShirt`、副标题「把等衣的时间，留给生活」、右侧「选择楼栋」按钮与「全屏大屏看板」按钮（`DisplayScreen`：每 1 秒刷新时钟并保持 `isIdleTimerDisabled = true`）。内含「3D 洗衣房 / 机器列表」分段切换；无 3D 场景楼栋自动隐藏切换条并默认进 2D 列表；2D 支持列表/卡片视图（默认列表）、区分洗衣机与烘干机、按「最快可用」五档排序（空闲 → 运行中按最早结束 → 疑似未取/即将完成/待复核 → 状态待更新 → 故障） |
| 2 | **我的洗衣** | `/task` | 带未读预约提醒角标 `!`。展示当前活跃任务（支持「确认取衣」「请 TA 代取」「删除登记」）、洗衣排队、朋友与代取入口、预约提醒入口、楼栋巡检入口（按 `permissions.inspections` 显示）、72 小时自动归档历史与搜索（336 小时自动清理）；冷启动检测 1–180 分钟内逾期未取任务且无公告弹窗时，弹「衣服取到了吗？」提醒 |
| 3 | **AI 助手** | `/assistant` | 位于正中第 3 位；顶栏为自绘 2D 机器人矢量头像 +「洗衣助手」、历史记录图标与状态刷新图标；默认每次进入新对话，不自动灌入旧历史 |
| 4 | **频道** | `/board` | 带橙色 `@` 未读角标（`#D87717`）。先展示频道目录（公共频道 + 本人楼栋置顶、头像、最新消息摘要、未读数上限 `99+`、机器留言 `@` 快捷入口），点入展示消息流；机器详情内可进入独立机器留言板 |
| 5 | **我的** | `/settings` | 11 组可折叠设置页、个人记忆与只读 MCP、桌面小组件预览与添加指引、按权限展示的管理员后台入口、应用更新检查与关于 |

### 5.2 洗衣登记、取衣与现场协作细节

1. **登记表单（`RegisterSheet`）**：
   - 洗衣机提供 5 档快捷程序：`桶自洁 6 分钟`（必须传 `program: "self_clean"`，`minutes: 6`）、`标准洗 30 分钟`、`加强洗 42 分钟`、`加强 40°C 50 分钟`、`加强 60°C 70 分钟`，并支持手动输入 `1–180` 整数分钟。
   - 烘干机提供 `30 / 40 / 60` 分钟快捷项，支持手动输入 `10–180` 整数分钟。
   - 若目标机器正在运行且具备新鲜上游余时，默认勾选「跟随设备剩余时间」（`mode: "machine"`）。
   - 支持公开备注（最多 200 字，仅展示在占用面板，不发留言板）、用了消毒剂、已完成自清洁。
   - 提交前执行二次确认（确认框打开时拍下目标与表单快照，提交瞬间核对未变更才放行）；使用 `Idempotency-Key`，遇瞬态 `5xx` / `408` / `409 idempotency_in_progress` 按 1.5 秒、4 秒重试两次，失败保留草稿。
2. **机器详情扩展动作**：
   - **排队预约**：`POST /api/queue`（洗衣时长固定 `[30, 42, 50, 70]`，烘干 `10–180` 步长 10，每人同时限 1 条，确认故障机不可排）；`DELETE /api/queue` 取消排队。
   - **现场反馈与报修**：现场故障恢复上报（`POST /api/faults/recover`）、烘干疑似跳闸提醒（`POST /api/dryer/stuck`，30 分钟冷却）、机器信息反馈（`POST /api/machines/:id/feedback`，类型 `name / location / state / other`，最多 300 字，二次确认）。
   - **催取与现场凭证**：提醒占用者取衣（`POST /api/urge`，5 分钟冷却）；累计满 3 次返回 `needProof: true` 时，展开现场凭证表上传「桶内衣物照 + 周围无空桶照」（各压缩至 `<= 140 KB` JPEG）并勾选确认无空桶，通过 `POST /api/urge/reveal` 在防录屏提醒弹窗中查看手机号与凭证编号。
   - **常用机器与常洗时段**：最多收藏 20 台本楼机器，最多配置 3 个北京时间提醒时段（支持跨午夜与按星期多选）。

### 5.3 AI 洗衣助手、频道媒体、好友与巡检规格

1. **AI 洗衣助手**：
   - **开屏与流式**：展示淡入动效的 Gemini 风格问候（「`<昵称>`，你好！」+ 随机问候语）；调用 `POST /api/assistant/chat/stream`（`conversationId` 用小写 UUIDv4 隔离），有界 SSE 解码器限制单流 `<= 2 MB`、回复 `<= 6000` 字、50 毫秒节流渲染，支持「停止生成」立即取消 `URLSession`（VPS 侧联动取消上游模型请求）。
   - **关键事件处理**：收到 `event: reset` 时**必须立刻清空当前流式草稿**（避免工具调用前导句或触发拒答时的半截文本残留）。
   - **多模态与深度思考**：输入框圆角药丸内嵌图片按钮（压缩为标准 JPEG Base64 `<= 1.3 MB`、长边 `<= 1600 px`）、语音按钮（`AVAudioEngine` 录制标准 16 kHz / 16-bit / 单声道 PCM WAV，时长 0.1–30 秒，原始二进制上传 `POST /api/assistant/transcribe`；服务端未配语音或异常时可选降级系统 `SFSpeechRecognizer` 中文听写）、深度思考开关（仅 `deepThinkingAvailable == true` 时显示，请求带 `deepThink: true`）。
   - **安全拒答与隐私**：收到 `422 assistant_refusal` 或 `403 assistant_suspended`（3 小时连续 3 次拒答停用 8 小时）时，输入框上方显示红色警示框与解禁时间；回答 Markdown 渲染支持表格与删除线，**不提供复制按钮**。
   - **个人记忆与只读 MCP**（位于「我的 → AI 助手」）：管理记忆开关、近 14 天常用时段、最多 500 字备注与清空；管理个人只读 MCP 令牌（`<origin>/api/mcp`，每月按北京时间最多重置 5 次，新令牌 `ws_mcp.*` 仅展示一次，复制时使用 `UIPasteboard.setItems` 标记 `.localOnly` 与短过期时间）。
2. **频道社区与媒体转码规范**：
   - **刷新与已读**：首版采用前台 **30 秒 HTTP 轮询** + 切前台立即刷新 + APNs `CHAT_MENTION` 推送；消息列表支持分页（每页 50 条）、身份标签（总管/管理员/志愿管理）、置顶与公告标记、长按头像 `@` 提及、长按消息弹出回复/举报/置顶/删除/`@ 全体成员`；视口停留 `>= 350 ms` 且可见面积 `>= 65%` 时上报 `/api/messages/read`。
   - **iOS 媒体转码硬规约**（严格遵循服务端 `packages/core/community-media.js:3`）：
     - **图片**：通过限权 `PHPickerViewController` 或相机获取后，校正方向并统一转码为静态 JPEG/PNG（拒绝 HEIC 与动图），严格 `<= 500 KB`、最长边 `<= 4096 px`、总像素 `<= 400 万`，以原始二进制体上传 `POST /api/messages/media?channel=...`。
     - **视频**：iOS 相机默认产出 HEVC `.mov`，上传前必须经过 `AVAssetExportSession` 重编码为**非分片 H.264（`avc1`）+ AAC（`mp4a`）MP4**，严格满足**体积 `<= 4 MB`**（不采用 Android 客户端偏宽的 8 MB 校验）且**时长 `0 < t <= 30 秒`**。
     - **审核与鉴权读取**：处理 `409 moderation_pending`（提示审核中并允许原样重试）、`422 moderation_rejected` 与 `429 moderation_too_frequent`；展示图片和播放视频必须带 `Authorization: Bearer <ma1>` 下载至 App 私有临时目录（禁用磁盘持久化，离页立即清理），不可直接将 URL 交给无鉴权 `AsyncImage` 或 `AVPlayer`。
3. **好友、二维码与代取**：
   - 使用 CoreImage（`CIQRCodeGenerator`）生成好友邀请与分享看板二维码（Universal Link，24 小时有效，不含登录凭证），用 `AVCaptureSession` 扫码或粘贴同源链接，先调用 `GET /api/social/invite?ticket=` 预览再由用户确认添加。
   - 防骚扰联系占用者首条仅限 4 个固定模板（`forgot`、`misplaced`、`taken_wrong`、`left_behind`），对方接受后解锁双向聊天（前台 8 秒轮询），支持拒绝与屏蔽。
   - 代取流程支持发起请求、接收提醒、接受/不方便/已帮忙取到（二次确认并联动释放物主占用）。
4. **整轮巡检（`InspectionView`）**：
   - 仅按 `permissions.inspections` 的 `viewBuildings` / `operateBuildings` 显示入口与操作权限；默认全楼正常，只勾选异常机器并多选固定 5 项原因（`offline`、`damaged`、`power_off`、`abnormal_occupation`、`other`）与备注；全景照片非必传，压缩至静态 JPEG `<= 420 KB`（`<= 2000 px`，整体请求体 `<= 700 KB`），二次确认提交 `/api/inspections`。

### 5.4 管理员后台（12+2 板块）

入口仅在 `access.adminVisible == true` 时显示；全部后台数据只存内存，退出页面即释放，不保存到本地缓存，并在检测到系统录屏（`UIScreen.isCaptured`）时对敏感视图自动加遮罩提示。同时支持钉钉管理员账号与临时管理员口令（`wac1.*`）登录（两套会话严格隔离不串权）。

| 分类 | 板块键值与中文名 | 核心能力 |
| --- | --- | --- |
| 日常管理 | `dashboard` 概览与同步 | 实时运行状态、自检、手动触发同步 |
| 日常管理 | `users` 用户管理 | 搜索、详情与脱敏手机号查看、批量改楼/改提醒/删除（上限 50 人二次确认）、CSV 导出（`ShareLink` / 文件导出） |
| 日常管理 | `machines` 机器与机位 | 机位绑定调整、强制清占用/清排队、点击登记人直跳用户、机器反馈审核 |
| 日常管理 | `machineTime` 机器时间校准 | 手动分钟偏移（`-120..+120`）、自动校时开关与样本重置 |
| 日常管理 | `messages` 内容治理 | 社区举报处理、删帖、置顶、按时长至永久禁言 |
| 公告与通知 | `operations` 运营与通知 | 楼栋群整点播报配置、通知诊断、测试与回调统计重置 |
| 公告与通知 | `announcements` 开屏公告 | Markdown 编辑、乐观锁版本号发布与删除 |
| 网站与系统 | `site` 网站与楼栋 | 站名、图标、学校标签、最多 30 栋楼启停与群绑定、钉钉配置 |
| 网站与系统 | `telemetry` 性能统计 | 接口延迟分布、错误趋势与 3D 帧率统计 |
| 网站与系统 | `audits` 上报审计与日志 | 审计日志检索与 CSV 导出、催取凭证照片查看与清理 |
| 网站与系统 | `assistant` 模型配置 | OpenAI Responses / Chat Completions / Anthropic Messages 配置、模型发现、思考强度与限频 |
| 网站与系统 | `system` 上游与系统 | 上游账号池管理、登录验证码探测、海乐接口诊断 |
| 总管专属 | `permissions` 成员权限与范围 | 按 18 项资源细化读/写权限及楼栋范围 |
| 总管专属 | `accessCodes` 临时管理员口令 | 创建（默认 12 小时最长 30 天、收窄权限、明文仅示一次）与即时撤销 |

### 5.5 设置页 11 组结构、Liquid Glass 适配与禁止复现清单

1. **设置页 11 组顺序与默认展开规则**（仅标明「默认展开」的 4 组默认展开，其余 7 组默认折叠）：
   1. **资料与账号**（默认展开）：头像（钉钉头像 / 自定义裁切 128×128 JPEG 头像 `<= 45 KB` / 移除头像，处理 `409 moderation_pending`）、昵称与随机昵称（点击保存才提交）、钉钉账号与手机号、间距拉大的退出登录按钮。
   2. **宿舍楼**（默认展开）：当前绑定楼栋、剩余自助修改次数（每人 1 次）、选择宿舍楼入口。
   3. **通知**（默认折叠）：系统洗衣提醒开关（允许未登录预开）、开屏公告开关、Apple 推送通道状态与权限指引、结束前提醒（`0 / 3 / 5 / 10` 分钟）、测试本机推送按钮（只测当前 `installationId` 的 APNs 通道）。
   4. **常用机器与洗衣时段**（默认折叠）：打开收藏机器与 3 个时段配置页。
   5. **桌面与锁屏小组件**（默认折叠）：展示 4 种 iOS 小组件实时样式预览、通过 `WidgetCenter.shared.getCurrentConfigurations` 读取的已添加数量、桌面长按与锁屏自定义分步指引（不提供虚假「一键固定」按钮）。
   6. **显示与性能**（默认折叠）：外观（跟随系统 / 浅色 / 深色）、配色下拉选择（蓝 `#2965D9` / 绿 `#28765D` / 紫 `#7452B0` / 系统强调色）、3D 画质与帧率（自动 / 清晰 / 流畅 / 省电）。
   7. **隐私**（默认折叠）：匿名性能采集开关（仅上报白名单路由和指标，绝不含账号、备注、聊天与手机号）。
   8. **AI 助手**（登录后有权限显示，默认折叠）：快捷入口 + 二级折叠「个人记忆」与「个人只读 MCP」。
   9. **管理**（仅管理员可见，默认折叠）：打开 12+2 管理员后台。
   10. **应用更新**（默认展开）：展示当前版本号与构建号，每 6 小时自动检测 `/updates/ios/latest.json`，发现新构建提示并提供「前往 TestFlight 更新」按钮与「忽略此版本」。
   11. **关于 WeShirt**（默认展开）：版本号、项目初衷与**已更新的独立 VPS 部署说明**（去掉历史 CloudBase 字样）、GitHub 仓库链接与署名（正文无 emoji）；若需在打包版展示赞赏码，图片按私有构建资源注入，不提交至公开 GitHub 仓库。
2. **开屏公告**：按楼栋拉取 `/api/announcements?dorm=...`，Markdown 渲染，底部左「退出」、右「不再提醒并退出」（按 `id + version` 写本地并同步 `/api/user/announcements`）。
3. **Liquid Glass 分级呈现规范**：
   - iOS 26 及以上：底部标签栏、3D 视口叠加胶囊（全景重置按钮、状态图例、降级短提示）与悬浮工具条使用 SwiftUI 原生 `.glassEffect(_:in:)` 与 `GlassEffectContainer`，并遵循系统无障碍开关 `accessibilityReduceTransparency` 与 `accessibilityReduceMotion`。
   - iOS 18：通过统一视图修饰器 `weShirtGlassSurface()` 自动回退为 `.ultraThinMaterial` + 细描边与圆角卡片，确保文本对比度达标。
4. **已撤销旧能力（严禁在 iOS 实现）**：
   - 禁止实现个人自定义系统提示词、Skills 编辑与技能分享功能（仅对同源旧链接 `/#/assistant?skill=...` 弹「该技能分享链接已停用」）。
   - 禁止在 AI 助手界面展示每日/每分钟剩余次数条（仅在触发 `429 rate_limit` 时提示）。
   - 禁止提供 `4×4`（`systemLarge`）或 `4×6` 大号桌面小组件；禁止在小组件上放手动刷新按钮或「更新于 HH:mm」文字。
   - 禁止在 3D 洗衣机上画顶部状态灯带、故障红叉、悬浮 3D 编号牌或桂园已移除的角落洗手池与接水盘。
   - 禁止在页面顶栏放手动刷新按钮（全站统一用下拉刷新，仅 3D 视口保留独立「返回房间全景」按钮）。

---

## 六、原生 Metal（`MTKView`）3D 洗衣房引擎规格

3D 子系统严格拆分为无 GPU 依赖的 `WeShirtRoomCore` 和薄 GPU 渲染层 `WeShirtRoomMetal`，两者通过 `RoomRendererProtocol` 解耦。全部几何由 Swift 代码程序化生成，不引入外部 glTF / USDZ 文件或第三方 C++ 引擎，新增包体积为 0 MB。

### 6.1 场景与机器外观定稿（以 Android v0.1.12 源码为准）

1. **坐标系与局部朝向**：右手坐标系（单位：米，Y 轴向上）。用户默认在门口 `+Z` 侧望向后墙 `-Z`；每台机器在局部坐标系中底部落地 `y = 0`、正面朝 `+Z`，再绕 Y 轴旋转 `yaw` 指向中央走道。
2. **桂园布局（`guiyuan`）**：
   - 房间净尺寸：宽 `4.10 m`（`x ∈ [-2.05, 2.05]`）、深 `6.52 m`（`z ∈ [-2.10, 4.42]`）、墙高 `2.60 m`、天花板 `y = 2.70 m`。左右墙与天花板采用**单面朝内**网格，依赖硬件背面剔除实现环视外侧自动透视，消除半透明墙的排序冲突与过度绘制。
   - 相对两排 9 台机位（含左排整体向后窗平移 `0.30 m` 修正）：
     - 右排（`x = +1.42`, `yaw = -π/2`）：`D1`（`z = +2.70`，烘干）、`1`（`+1.65`）、`2`（`+0.60`）、`3`（`-0.45`）、`4`（`-1.50`）。
     - 左排（`x = -1.42`, `yaw = +π/2`）：`D2`（`z = +2.40`，烘干）、`7`（`+1.35`）、`6`（`+0.30`）、`5`（`-0.75`）。
   - **快捷机位条顺序**：默认沿用 Android 分排顺序 **`D1, 1, 2, 3, 4, D2, 7, 6, 5`**，与场景左右排空间直觉一致。
   - 墙面与门口配套：仅洗衣机后方挂黑色投放盒（`y = 1.52 m`）+ 蓝/绿双瓶 + 冷水角阀 + 软管；全部机器配 86 型防溅插座与电源线；左墙两块使用须知公告牌中心 `y = 2.02 m`、高 `0.56 m`（底边距投放盒顶留足 `13.5 cm` 净空）；门口左侧黑色开水机（更新后的三句须知，无接水盘）与垃圾桶，右侧电闸箱与三层鞋架，地面绿色提示线。
   - 交互动画设施：后墙 2 组双开窗共 4 扇铰链窗扇（点击后平滑平开 `0 -> 1 rad`，时长 `0.34 s`，拾取包围盒随把手实时世界坐标移动）；开水机与 `D2` 之间左墙空水龙头（点击后阀柄旋转 `0 -> -1.28 rad`，时长 `0.30 s`，水流与地面水花按开度缩放）。开启「减弱动态效果」时立即跳至目标态。
3. **柳园布局（`liuyuan`，未绑定预览态）**：
   - 紧凑窄长单排：`3.44 m × 5.94 m × 2.56 m`（后墙 `z = -2.33 m`，天花板 `y = 2.59 m`），配色与桂园完全统一。
   - 左侧一排（`x = -1.08`, `yaw = +π/2`）：近门到里墙为 `D1`（`+2.57`）、`1`（`+1.68`）、`2`（`+0.89`）、`3`（`+0.10`）、`4`（`-0.69`）、`5`（`-1.48`）；右后角独立 `D2` 烘干机位于 `(0.90, -1.71, yaw = 0)` 朝向门口；后墙右偏单双开窗（2 扇可点击开关）。
   - 全部机位使用 `unbound:*` 占位，不绑定真实业务 ID，隐藏顶栏设施/常用工具条与底部快捷选择条，左下角图例仅显示「机位尚未绑定」，点击机位不打开登记弹窗。
4. **机器浅色外观、状态光环与半屏详情**：
   - 严格沿用 Android v0.1.12 浅色搪瓷机身（洗衣机 `#F0F2F0`、高 `0.95 m`；烘干机 `#E1E4E3`、高 `1.02 m`）、浅白顶盖 `#F5F6F3` 与浅色细分控制面板（洗衣 `#E5E9E8`、烘干 `#BFC8CB`），不照搬 Web 深色机身。
   - 物理编号牌（3×5 点阵深蓝字 `#163247` + 白底 `#FAFCF8`）直接合批在控制面板左侧抽屉正面。
   - 穿孔不锈钢内筒 + 3 条圆角梯形提衣筋 + 耳切法三件叠放翻滚衣物（牛仔蓝 `#537BA6`、珊瑚粉 `#C68A7E`、米白 `#F0EEE4`，旋转扫掠严格在玻璃与提衣筋安全间隙内）+ 仅洗衣机显示的静水弦面 `#4E8EA4` + 最多 3 个走道排队桶。
   - **状态仅由随舱门铰链同步摆动的舷窗外圈光环表达**（空闲 `#22C55E` 且开门 `-1.72 rad`；运行 `#F59E0B`；3 分钟内即将完成 `#E2BD68`；待复核/疑似未取 `#F97316`；确认故障 `#EF4444`；未知 `#6B7280`），倒计时归零仍保持运行态等待上游确认。
   - 点选机位或快捷条后相机平滑飞至正对舱门，并以 SwiftUI `.sheet` + `.presentationDetents([.medium, .large])`（默认 `.medium`）弹出半屏详情，开启 `.presentationBackgroundInteraction(.enabled(upThrough: .medium))` 让用户同时看到上方特写机器。

### 6.2 Metal 渲染管线与 4 个 MSL 着色器规格

采用极简前向渲染架构，整个房间总顶点数控制在 12 万以内，每帧仅需 **1 次阴影通道 + 1 次主颜色通道**，总计不超过 15 次 Draw Call：

1. **统一顶点格式（独立 C 目标 `WeShirtRoomShaderTypes/include/RoomCommon.h` 定义的共享结构体 `RoomVertex`，紧凑 48 字节步长；由 `WeShirtRoomMetalTests` 断言 `MemoryLayout<RoomVertex>.stride == 48` 及四字段偏移 `0 / 12 / 24 / 40`）**：
   - `position: packed_float3`（偏移 `0`，12 字节，位置）
   - `normal: packed_float3`（偏移 `12`，12 字节，外向单位法线）
   - `color: packed_float4`（偏移 `24`，16 字节，线性空间逐顶点 RGBA，直接实现零贴图合批）
   - `uv: packed_float2`（偏移 `40`，8 字节，用于滚筒解析穿孔）
2. **渲染通道与光照模型**：
   - **通道 1（阴影深度图 `RoomShadow.metal`）**：`1024×1024`（省电/低档降为 `512×512`）`depth32Float` 正交投影阴影图，覆盖整个房间，仅渲染不透明投射体，启用斜率深度偏移消除阴影粉刺。
   - **通道 2（主颜色通道，4× MSAA，高档降级时可切 2× MSAA）**：清屏深海蓝黑 `#0A1119`，1 盏暖白主平行光（`#FFF5E0`，方向 `(-0.35, -1.0, -0.4)`，配 3×3 PCF 软阴影）+ 1 阶球谐冷白间接环境光（`(0.8, 0.9, 1.0)`）+ 简化 GGX Cook-Torrance PBR 镜面/漫反射 + ACES Filmic 色调映射与线性转 sRGB 输出。
3. **4 个 MSL 着色器与 8 类语义材质映射**（1:1 复刻 Android Filament 着色器公式）：

| MSL 着色器 | 对应语义材质 | 混合与剔除状态 | 核心着色算法与参数 |
| --- | --- | --- | --- |
| `room_surfaces` | `PAINT`、`ENAMEL`、`METAL`、`STEEL`、`CLOTH` | 不透明、`depthWrite = true`、**背面剔除 `MTLCullMode.back`（CCW 为正面）** | 读逐顶点 `color` 与材质常数 `(roughness, metallic)`：`PAINT(0.78, 0.00)`、`ENAMEL(0.36, 0.00)`、`METAL(0.39, 0.65)`、`STEEL(0.54, 0.50)`、`CLOTH(0.96, 0.00)`，计算主光 PBR + PCF 阴影 + 球谐间接光 |
| `room_drum` | `DRUM` | 不透明、`depthWrite = true`、背面剔除 | 直接移植 `room-drum.mat`：利用 `dfdx/dfdy` 计算 `pixel = max(length(fwidth(uv)), 0.012)`，结合拉丝波纹 `brush`、交错圆孔 `hole`、孔缘高光 `shoulder` 与远距消融系数 `resolve = 1 - smoothstep(0.25, 0.92, pixel)`，彻底消除滚筒远景摩尔纹；`roughness = 0.52 + 0.14 * hole * resolve`，`metallic = 0.52` |
| `room_glass` | `GLASS` | 预乘透明（`sourceRGB = one`, `destRGB = oneMinusSourceAlpha`）、**`depthWrite = false`**、**双面 `MTLCullMode.none`**，排在全部不透明网格之后绘制 | 直接移植 `room-glass.mat`：无光照（unlit），固定 `alpha = 0.07`，输出 `float4(color.rgb * 0.07, 0.07)`，通透且彻底杜绝水平折射条纹 |
| `room_lights` | `GLOW` | 不透明、`depthWrite = true`、背面剔除 | 无光照（unlit）直接输出 `color`，确保状态光环、吸顶灯面与门口绿线色彩鲜明且静止时零动画开销 |

### 6.3 硬件自适应帧率与静止 0 帧控制

在 `WeShirtRoomCore/AdaptiveFrameController.swift` 完整实现纯 Swift 策略状态机，并由 `LaundryRoomMetalView` 接入 Metal 真实硬件计时：

1. **驱动与静止 0 帧**：使用 `CADisplayLink` 配合 `MTKView`（`isPaused = true`, `enableSetNeedsDisplay = false`，由控制器手动驱动绘制）。页面处于静止态（无手势、无惯性衰减、无相机飞行、无运行中衣物翻滚、无窗扇/水龙头/舱门动画）或退后台、离开 Tab 1 后，**立即暂停 `CADisplayLink` 实现真实 0 FPS 零 GPU 提交**。
2. **精确硬件采样**：每帧提交 `MTLCommandBuffer` 时在 `addCompletedHandler` 读取 `commandBuffer.gpuEndTime - commandBuffer.gpuStartTime`（真实 GPU 耗时）以及 CPU 编码耗时，同时监控掉帧与未完成三缓冲信号量占用（`rendererBusy`）。
3. **档位阶梯与切换策略**：
   - 手动四档：`AUTO`（默认满清晰起跑）、`HIGH`（满分辨率与上限帧率）、`SMOOTH`（60 FPS 上限）、`BATTERY`（30 FPS 上限）。
   - ProMotion 帧率阶梯设为 **`[120, 80, 60, 30]`**（通过 `CADisplayLink.preferredFrameRateRange` 申请，60 Hz 机型自动去重为 `[60, 30]`）；对应动态分辨率缩放（调 `CAMetalLayer.drawableSize`）为 **`[1.0, 1.0, 0.9, 0.8]`**。
   - **8 秒预热期**：首开、切回前台或切档后 8 秒内跳过降级判定，防止首帧管线初始化误降级。
   - **降级条件**：每 2 秒且至少 20 帧结算一次窗口（相邻帧间隔超 1 秒重置窗口）；连续 3 个坏窗口（`badRatio >= 0.25`）且距上次调档 `>= 30 秒` 才降 1 档，顶部弹出 **3 秒短提示**：「为保持流畅，已自动调整画质 · X 帧」。
   - **防抖动恢复**：连续 24 秒健康窗口（`badRatio <= 0.05` 且按像素面积平方反推 `work * (nextScale / currentScale)² < (1 / nextFps) * 0.75` 的帧占比 `>= 90%`）加 30 秒冷却才升 1 档。
   - **系统覆盖**：监听 `ProcessInfo.isLowPowerModeEnabled`（限 30 FPS）和 `ProcessInfo.thermalState`（`.serious` 限 60 FPS，`.critical` 限 30 FPS + 分辨率 `0.8` 并提示一次）；渲染初始化或运行异常时释放 GPU 资源、记录脱敏事件编号并静默切回 2D 列表，顶部显示轻量「已切换机器列表 · 重试 3D」提示行。

### 6.4 防绕序回归与几何单元测试硬要求

吸取 Android v0.1.11 侧板绕序反转导致透空的教训，`WeShirtRoomCoreTests` 必须固化以下纯 Swift 单元测试，每次提交强制跑过：

1. **背面剔除射线检验**：复刻并加强 `bothCabinetSidePanelsAreVisibleWithBackFaceCulling`，在 Möller–Trumbore 射线求交中过滤 `determinant < 0`，对洗衣机与烘干机箱体前后左右上下 6 个面发射射线验证外表面无透空。
2. **封闭体有符号体积校验**：对 `box`、`beveledBox`、`cylinder`、`torus`、`drumPaddle`、`ellipsoid` 等全部封闭几何体计算有符号体积 `Σ v0 · (v1 × v2) / 6`，断言严格 `> 0`；同时校验单面朝内房间墙体与内筒壁法线严格指向室内与筒心。
3. **状态光环纯色约束**：验证全部 7 种机器状态的 `status` 网格顶点与索引完全相同（杜绝红叉或顶灯混入），且处于门铰链局部坐标前方、开启背面剔除可见。
4. **场景净空与全景框选**：验证左墙公告牌底边距投放盒顶面净空 `>= 13 cm`；验证柳园 5 台洗衣机带投放盒而 2 台烘干机不带；验证在 `aspect ∈ [0.35, 0.45, 0.6, 0.84, 1.0, 2.2]` 下桂园 9 扇门全开/半开/关闭过程均完整落在视口内；验证动态窗扇把手拾取包围盒随开合角度移动；完整移植 `AdaptiveFrameController` 的 11 项帧率与温控用例。

---

## 七、Apple 原生通知、灵动岛与小组件详细规格

苹果原生系统集成是本次用户重点要求，全部采用 Apple 一方框架实现，不接入任何第三方推送或聚合 SDK。

### 7.1 Apple 原生通知（`UserNotifications` + APNs）

1. **注册与环境识别**：
   - 在 `AppDelegate` 实现 `application(_:didRegisterForRemoteNotificationsWithDeviceToken:)`，将 32 字节设备令牌编码为小写十六进制字符串，调用 `PUT /api/mobile/installations/:installationId` 上报 `provider: "apns"`、`token`、`notificationsEnabled`、`appVersion`、`platform: "ios"`、`pushEnvironment`（通过编译宏区分 Debug `sandbox` 与 Release/TestFlight `production`）。
   - 支持**未登录预开通知**（记录本地 `pendingGuestNotifyEnable`，登录成功后自动同步服务端开关并上报设备令牌）。
2. **权限、中断级别与前台展示**：
   - 通过 `UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])` 申请权限（引导弹窗在用户首次进入或打开设置提醒开关时触发，不粗暴阻断冷启动）。
   - 实现 `UNUserNotificationCenterDelegate`：
     - `userNotificationCenter(_:willPresent:)`：App 处于前台时，根据当前所在页签智能决定展示方式（例如用户在「频道」页正看当前频道时静默刷新消息不重复弹横幅，其余场景正常展示 `.banner` + `.sound` + `.list`）。
     - `userNotificationCenter(_:didReceive:)`：点击通知走固定目的地白名单路由（`MY_LAUNDRY` / `QUEUE_THREE_MINUTES` / `ESTIMATED_END` / `TASK_FINISHED` / `PICKUP_REQUEST` → Tab 2；`CHAT_MENTION` → Tab 4；`APP_UPDATE` → Tab 5；`ANNOUNCEMENT` / `LAUNDRY_BOARD` → Tab 1），拒绝任意未授权 URL。
   - 紧急级别区分：洗完确认（`TASK_FINISHED`）、排队/任务提前 3 分钟（`QUEUE_THREE_MINUTES`）与好友代取（`PICKUP_REQUEST`）由 APNs 设置 `interruption-level: time-sensitive`（需开启 Time Sensitive Notifications 能力），确保可穿透常规专注模式；社区 `@`、估算结束和公告使用 `active`。
3. **锁屏隐私、防重与静默唤醒**：
   - **锁屏隐私预览**：在 `UNNotificationCategory` 配置 `hiddenPreviewsBodyPlaceholder`（如「WeShirt · 解锁查看洗衣通知」），并配合用户系统「显示预览：解锁时」尊重锁屏隐私，敏感内容（具体聊天正文、手机号、他人备注）绝不写入 APNs `aps.alert.body`。
   - **双层去重与背景原地替换**：服务端通过 `apns-collapse-id` 承接杀后台场景下的系统级去重——其中 `ESTIMATED_END` 与 `TASK_FINISHED` 共享同一键 `task:<taskId>:end`，让平台确认完成通知原地覆盖估算结束通知，无需 `UNNotificationServiceExtension`；`QUEUE_THREE_MINUTES` 使用 `task:<taskId>:lead`，其余事件用 `<eventId>`。客户端 `WeShirtCore` 维护 `EventRevisionLedger`（最多 256 条单调版本记录）与 `TaskNoticeCoalescing`，负责前台展示、点击回调、同步刷新和本地待发提醒清理。
   - **本机测试推送**：设置页「测试本机推送」调用 `POST /api/user/test-notify` 传 `{ channel: "mobile", installationId }`，仅向当前 iPhone 发送一条 APNs 测试通知，返回提示明确区分「APNs 已受理」与「系统已送达」。
   - **静默唤醒**：`application(_:didReceiveRemoteNotification:fetchCompletionHandler:)` 收到 `kind == "TASK_REGISTERED"` 后，在 25 秒后台窗口内只读拉取最新任务与看板，写入 App Group 快照并调用 `WidgetCenter.shared.reloadAllTimelines()`，随后尽快回调 `.newData`。

### 7.2 灵动岛与实时活动（ActivityKit）

1. **属性模型（共享于主 App 与 `WeShirtWidgets`）**：
   ```swift
   public enum LaundryActivityPhase: String, Codable, Hashable {
       case running
       case finishing
       case awaitingConfirmation = "awaiting_confirmation"
       case completed
       case fault
   }

   public struct LaundryActivityAttributes: ActivityAttributes {
       public struct ContentState: Codable, Hashable {
           public var phase: LaundryActivityPhase
           public var startAtEpoch: TimeInterval
           public var endAtEpoch: TimeInterval
           public var completionConfirmed: Bool
           public var timingSource: String        // upstream | user_report | none
           public var timeOffsetMinutes: Int
           public var updatedAtEpoch: TimeInterval
       }
       public var taskId: String
       public var machineId: String
       public var machineName: String
       public var kind: String                    // washer | dryer
       public var dormBuilding: String
   }
   ```
2. **全生命周期管理（`LaundryLiveActivityManager`）**：
   - **本机启动**：用户在 iOS 上提交洗衣登记或排到队首时，立即调用 `Activity.request(attributes:content:pushType: .token)` 启动灵动岛（设置 `ActivityContent(state: state, staleDate: endDate)`），并监听 `activity.pushTokenUpdates` 将活动级令牌上报 `PUT /api/mobile/live-activities/:taskId`。
   - **跨端 Push-to-Start**：App 启动登录后监听 `Activity<LaundryActivityAttributes>.pushToStartTokenUpdates`，将设备级令牌随 `PUT /api/mobile/installations/:installationId` 上报服务端；用户在网页或 Android 登记洗衣时，APNs 直接在 iPhone 拉起灵动岛，并随后把新生成活动的 `pushToken` 补报给服务端承接后续更新。
   - **倒计时归零防崩溃与防误导**：启动与每次更新都把 `ActivityContent.staleDate` 设为 `endDate`（与服务端 APNs `stale-date: endAtEpoch` 一致）。灵动岛与锁屏视图渲染前先判断 `context.isStale || context.state.phase == .awaitingConfirmation || context.state.phase == .completed || context.state.phase == .fault || Date.now >= endDate`：命中时直接展示静态状态文案（「即将完成 · 等待设备确认」/「已完成，请取衣」/「设备故障待复核」），App 挂起时也能靠系统 `isStale` 自动切换；未命中时才用安全非倒置区间 `let safeEnd = max(startDate, endDate)` 渲染 `Text(timerInterval: startDate...safeEnd, countsDown: true).monospacedDigit()` 和 `ProgressView(timerInterval: startDate...safeEnd, countsDown: false)`，彻底杜绝过期后闭区间崩溃或继续正计时。
   - **自动结束**：用户在任意端确认取衣（`occupancyReleased`）、删除登记、好友代取完成或任务过期时，本机立即调用 `activity.end(..., dismissalPolicy: .immediate)` 且服务端并行发 `event: "end"` 双保险撤下灵动岛；退出登录时立刻结束并清空全部本机活动。
3. **灵动岛与锁屏呈现**：
   - 紧凑左区：洗衣机/烘干机图标 + 状态主题色；紧凑右区：紧凑剩余时间或「即将完成」。
   - 最小化视图：环形进度与洗衣机小图标。
   - 展开视图与锁屏横幅：显示楼栋 + 机号、运行状态、水平进度条与预计完成时刻，点击直达 Tab 2「我的洗衣」。

### 7.3 桌面与锁屏小组件（WidgetKit）

针对 iOS 平台实际支持的小组件家族，提供 **4 套精准映射规格**（彻底去掉 Android 已淘汰的 4×4 / 4×6，也不强造 iOS 桌面不存在的 2×1）：

| 小组件位置与家族 | 对应视觉方案 | 布局与内容规范 |
| --- | --- | --- |
| 桌面 `systemSmall`（2×2） | 承接 Android 2×2 方形卡 | 上方矢量绘制 2D 滚筒洗衣机插画（机身 + 滚筒衣物分层，无掉帧动画），中间显示「楼栋 + 机号」与「预计 HH:mm 完成 / 即将完成」，底部内缩单条水平进度条 |
| 桌面 `systemMedium`（4×2） | 承接 Android 4×2 横向宽卡 | **洗衣机插画固定在左侧**，右侧垂直居中展示「楼栋 + 机号」、状态标签、预计完成时间与水平进度条 |
| 锁屏 `accessoryCircular` | 承接 Android 2×1 圆形水波球 | 圆形正弦水波注水进度球（0% 与 100% 时波幅收平），通过双层蒙版裁剪实现**水面上/下文字自动反色**（显示剩余分钟或百分比），仅此规格使用水波球 |
| 锁屏 `accessoryRectangular` | 承接 Android 2×1 紧凑横向条 | 紧凑两行信息（楼栋 + 机号、状态或预计完成时间）配底部精简进度条，适配系统锁屏单色/着色渲染 |

**行为与刷新约束**：

1. **视觉与隐私**：桌面卡底板统一半透明柔和主题高光与描边，完整跟随 App 设置的浅色/深色/跟随系统与 4 套配色（通过 App Group 共享配置）；仅展示脱敏后的本人当前任务与楼栋机名，退出登录或失去任务权限时立即清空 App Group 快照并刷新回空态；点击空态跳 Tab 1「洗衣房」，点击任务态跳 Tab 2「我的洗衣」。
2. **极简界面**：**无手动刷新按钮、无「更新于 HH:mm」时间戳、无楼栋空闲台数**。
3. **仅任务中自动刷新与防负计时**：
   - 没有活跃任务或任务已确认完成时，`TimelineProvider` 仅返回 1 条静态空态条目并设置 `.never` 刷新策略，**空闲时零后台刷新与零网络消耗**。
   - 有活跃任务时，`WeShirtWidgets` 严格只读 App Group 脱敏快照（不读 Keychain、不直连网络），基于快照中的 `serverNow` 与单调时钟偏移生成离散进度时间线（例如每 1–3 分钟推进进度与波浪高度），并**强制在 `finishAt` 精确时刻插入一条状态切换条目**，将展示切为「即将完成 · 等待设备确认」。快照数据由主应用在前台刷新、登记/取衣、`TASK_REGISTERED` 静默推送及 `BGAppRefreshTask` 写回 App Group 后调用 `WidgetCenter.shared.reloadAllTimelines()` 驱动重绘；时间线策略同步设置 `.after(nextRefresh)`（约 10–15 分钟）作为本地快照重读兜底。

---

## 八、错误处理、隐私安全与 SSH Mac 三层验证标准

### 8.1 全站错误追踪与安全脱敏

1. **统一错误模型（`APIError`）**：读取响应头 `X-Event-ID` 与错误信封 `{ error: { code, message, status, eventId } }`；网络超时或无响应时由客户端生成 `client_<24hex>`，所有错误提示均附带可复制的状态码与事件编号，方便在后台审计日志排查。
2. **隐私边界与脱敏检查**：
   - 严禁把 `.p8` 私钥、钉钉 `Client Secret`、苹果账号凭据、真实手机号、真机日志、学校名称或生产数据快照写入仓库或打包进 `.ipa`。
   - 私有临时媒体目录（聊天图片/视频）禁止 iCloud 备份，退出页面或退出登录立即清理；管理员后台和催取手机号凭证纯内存保存。
   - 推送发布前在 CI 与本地同步运行脱敏扫描，核验源码与最终 `.ipa` 包中不含任何服务端秘密或测试私钥。

### 8.2 隐私清单（`PrivacyInfo.xcprivacy`）与出口合规

主应用（`App/PrivacyInfo.xcprivacy`）与小组件扩展（`Widgets/PrivacyInfo.xcprivacy`）**两处均必须提供完整隐私清单**：

- `NSPrivacyTracking = false`，`NSPrivacyTrackingDomains = []`。
- **Required Reason API 声明**：
  - `NSPrivacyAccessedAPICategoryUserDefaults`：原因码 `CA92.1`（读写本应用偏好）与 `1C8F.1`（主应用与扩展间经 App Group 读写脱敏快照与主题设置）。
  - `NSPrivacyAccessedAPICategorySystemBootTime`：原因码 `35F9.1`（用 `ProcessInfo.processInfo.systemUptime` 计算单调时间差，免疫设备改时，不上传启动时间）。
  - `NSPrivacyAccessedAPICategoryFileTimestamp`：原因码 `C617.1`（检查公开看板缓存和临时拍摄文件修改时间以做 30 分钟 / 24 小时过期清理）。
- **数据收集声明**：按实际采集据实声明用户 ID（用于登录和任务关联，不用于跨应用跟踪）、用户主动上传的照片/音频（用于社区、巡检、AI 识图与语音转写）、可选匿名性能数据（默认受隐私开关控制，不含账号标识）。
- **出口合规**：App 仅使用系统标准 HTTPS/TLS 与 iOS Keychain 加密，在 `App/Info.plist` 声明 `ITSAppUsesNonExemptEncryption = NO`，省去每次上传 TestFlight 重复手工勾选加密问卷。
- **第三方 SDK 核查**：集成 `DTAuthorizeSDK` 时同步核查其自带的 `PrivacyInfo.xcprivacy` 与代码签名是否满足 Apple 上传校验要求。

### 8.3 SSH Mac 协作流程与三层验证标准

开发期在 Windows 工作区或直接通过 SSH 连接用户 Mac（局域网或 Tailscale）开展构建与测试；证书、Provisioning Profile 与 App Store Connect API Key 只存于用户 Mac，绝不拉回 Windows 或上传 GitHub。

```text
[层 1：纯 Swift 核心与 3D 数学单测]  -->  swift test（无需模拟器，秒级运行）
        ↓
[层 2：Xcode 模拟器构建、Metal 离屏与 XCUITest]  -->  xcodegen + xcodebuild test（输出 .xcresult 与 3D 渲染截图）
        ↓
[层 3：iPhone 真机验收与 TestFlight 归档]  -->  真机实测 APNs / 灵动岛 / 钉钉回跳 / ProMotion 120Hz，随后 Archive 上传 TestFlight
```

| 验证层级 | 执行位置与命令 | 必过验收项（对标并超过 Android 246 单测 + 118 仪器测试） |
| --- | --- | --- |
| **第一层：纯 Swift 逻辑单测** | Mac SSH / GitHub Actions `macos`：`swift test`（`WeShirtCoreTests` + `WeShirtRoomCoreTests`） | 覆盖 `APIClient`（Token 轮换、并发锁、CAS、SessionFence、幂等重试、409/422 审核）、`BoardSnapshot` 与单调时钟偏差、排序、乐观取衣墓碑、`AssistantSSEDecoder`（含 `reset` 清草稿）、`EventRevisionLedger` 与深链白名单、小组件时间线（空态停刷与 `finishAt` 切态）、3D 几何（绕序背面剔除 6 面射线、封闭体有符号体积 `> 0`、状态光环纯色约束、净空、全景框选、动态窗把手）、`AdaptiveFrameController` 11 项帧率与温控测试 |
| **第二层：模拟器 UI 与渲染集成测试** | Mac SSH：`xcodegen generate` + `xcodebuild test -scheme WeShirtApp -destination 'platform=iOS Simulator,...'` | 覆盖冷启动缓存秒开与黄色提示条、无闪账号恢复、5 大主标签切换与下拉刷新、Metal 3D 首帧非空像素与桂园左右斜角/开门/柳园预览截图、半屏 `.sheet` 高度与机位直达、渲染器异常回退 2D 列表、AI 流式与拒答红框、设置页 11 组默认展开与深浅色/Liquid Glass 回退、巡检与后台权限显隐、WidgetKit 4 规格快照渲染 |
| **第三层：真机专项与 TestFlight 验收** | 用户 Mac 连接真实 iPhone，随后 `xcodebuild archive` + `exportArchive` 上传 App Store Connect | 实机核验：① 钉钉客户端拉起、授权回跳（Universal Link）与未装钉钉提示；② 首次登录自动建号与退出重登；③ APNs 生产/沙盒提醒、锁屏隐私预览、`time-sensitive` 穿透、本机测试推送与 `TASK_REGISTERED` 静默唤醒；④ 灵动岛本机启动、跨端 Push-to-Start、后台校时 Push-to-Update、到点切「即将完成」与取衣自动撤下；⑤ 桌面与锁屏 4 种小组件实时显示与主题跟随；⑥ 3D ProMotion 帧率阶梯、静止 0 帧、低电量/发热降频与 3 秒降级提示；⑦ 相机/麦克风/HEVC 转 H.264 `<= 4 MB` 上传实测 |

### 8.4 Mac、Apple Developer 与钉钉前置准备清单

进入编码与真机联调前，按顺序核验下列外部条件：

1. **Mac 与 SSH 联通**：
   - 确认用户 Mac 可通过 SSH（局域网或 Tailscale）稳定登录，已安装 `xcodegen`、Xcode 26（含 iOS 26 SDK 以编译 `#available(iOS 26, *)` Liquid Glass，若当前仅装 Xcode 16 则先通过编译条件守卫并在升级 Xcode 26 后开启 Liquid Glass 分支）及 Command Line Tools。
   - 确认 Mac 上已登录付费 Apple Developer 账号且钥匙串含有效开发与分发证书，连接至少一台支持灵动岛与 ProMotion 的测试 iPhone。
2. **Apple Developer 后台配置**：
   - 记录 10 位 `Team ID`。
   - 注册主 App ID `com.laoke.weshirt`（勾选 **Push Notifications**、**App Groups**、**Associated Domains**、**Time Sensitive Notifications**）与扩展 App ID `com.laoke.weshirt.widgets`（勾选 **App Groups**）。
   - 注册并绑定 App Group `group.com.laoke.weshirt`。
   - 创建 APNs Auth Key（`.p8`），记录 `Key ID`，将 `.p8` 私钥安全写入 VPS `/etc/weshirt/runtime.env`（严禁提交到任何代码仓）。
3. **钉钉开放平台与 Xcode 回调配置**：
   - 为移动应用登记 iOS Bundle ID `com.laoke.weshirt`、Universal Link 域名 `weshirt.laoker.cc` 及 `https://weshirt.laoker.cc/auth/ios-callback` 回调地址。
   - 在主应用 `App/Info.plist` 中配置：`LSApplicationQueriesSchemes`（`dingtalk`、`dingtalk-open`、`dingtalk-sso`）、`CFBundleURLTypes`（钉钉移动应用 AppKey）、`UIBackgroundModes`（`remote-notification`、`fetch`）、`BGTaskSchedulerPermittedIdentifiers`（`com.laoke.weshirt.refresh`）、`NSSupportsLiveActivities = YES`、`ITSAppUsesNonExemptEncryption = NO`，以及相机与麦克风用途描述（`NSCameraUsageDescription`、`NSMicrophoneUsageDescription`）。
   - 下载并核对官方 `DTAuthorizeSDK` 版本及 `PrivacyInfo.xcprivacy` 兼容状态；确认服务端 VPS 已配置对应的 `DINGTALK_IOS_*`（或复用既有 `DINGTALK_MOBILE_*`）。
4. **VPS 后端与 TestFlight 准备**：
   - 确认线上机器同步恢复新鲜，完成第三节 4 项必需 + 2 项推荐后端改动并上线验证 `/.well-known/apple-app-site-association` 可被 Apple CDN 返回 HTTP 200 JSON。
   - 在 App Store Connect 创建 `WeShirt` 应用记录，填写隐私标签与外测审核说明（为 Beta App Review 准备测试账号说明与访客浏览路径），先开内部测试群（上限 100 人），核验无误后开启公开外部测试链接（上限 10,000 人）。
