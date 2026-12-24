# RevenueCatKit

面向同一维护方多个 App 复用的 RevenueCat 领域适配层。它把 RevenueCat SDK 转换成稳定的会员、商品和购买 API；各 App 只负责注入自己的业务事实并绘制自己的付费墙。

仓库公开是为了简化 Swift Package 和 CI 依赖访问，不代表运行策略是面向所有外部 App 的中性默认值。`RevenueCatClient.shared` 会统一采用本仓库维护方的网络与日志策略，其中包括 RevenueCat 官方的 [`https://api.rc-backup.com/`](https://www.revenuecat.com/docs/getting-started/configuring-sdk) 备用代理，并且有意不允许各 App 覆盖。外部项目复用前应先审阅这些策略；不适用时请 fork 后按自身发布区域与运维要求调整。

## 安装

这是一个公开的 Swift Package。在 Xcode 的 **Package Dependencies** 中添加：

```text
https://github.com/Jewel591/RevenueCatKit.git
```

生产项目只依赖已发布的语义化版本，并使用自动兼容版本范围。Kit 的运行时代码必须先发布 tag，消费项目才能升级；不得为了跨仓联调改锁 branch、revision 或 commit SHA。App target 只链接 `RevenueCatKit` product，不再直接链接或 `import RevenueCat`。

### Xcode Cloud

公开的 `RevenueCatKit` 主仓库不需要额外的私有仓库授权。将 App 工程生成的 `Package.resolved` 提交到 `$PROJECT.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved`，让 Xcode Cloud 与本地构建解析同一版本；不要依赖云端自动选择版本，也不要把该文件加入 `.gitignore`。

#### 私有 fork 或内部镜像

如果项目改为依赖私有 fork 或内部镜像，Xcode Cloud 需要通过两层独立闸门，缺一不可：

1. **GitHub App installation 权限**：个人仓库走 **GitHub Settings → Applications → Installed GitHub Apps → Xcode Cloud → Configure**；Organization 仓库走对应的 Organization Settings。在 **Repository access** 中选择 **All repositories**，或在 **Only select repositories** 中明确加入 App 源码仓库和 `RevenueCatKit`。`All repositories` 已经包含当前及未来仓库，是合法配置。
2. **每个 Xcode Cloud product 的依赖批准**：进入 **App Store Connect → Apps → 目标 App → Xcode Cloud → Settings → Repositories → Additional Repositories**，确认私有依赖位于 **Access Granted**。这项批准按 App / Xcode Cloud product 保存；同一 App 的 workflows 共用，但另一个 App 仍需在自己的 Settings 中批准一次。GitHub 选择 `All repositories` 不会替所有 App 自动完成这一层。

新的私有依赖通常在 Xcode Cloud 尝试解析后才会出现在 **Additional Repositories**。如果列表尚未发现目标仓库，先触发一次构建；依赖解析失败后，从 build report 或上述 Settings 路径批准仓库，再重新构建。验证时不要只看 GitHub App 页面：必须确认 **Additional Repositories → Access Granted**，或以一次真实云构建成功为准。

不要把 Personal Access Token、SSH 私钥或其他 GitHub 凭据提交到工程中。若 Installed Apps 中没有 Xcode Cloud，由拥有仓库 admin 权限（Organization 通常为 owner）的人完成首次安装。

Apple 正身文档：[Making dependencies available to Xcode Cloud](https://developer.apple.com/documentation/xcode/making-dependencies-available-to-xcode-cloud)、[Connecting Xcode Cloud to GitHub](https://developer.apple.com/documentation/xcode/connecting-xcode-cloud-to-github)。

接入前还要在 RevenueCat Dashboard 完成 App 侧业务配置：

1. 为目标 App 添加对应的 Store App 和 Public SDK Key。
2. 把 App Store Connect 商品导入 RevenueCat，并挂到 Package / Offering。
3. 创建代表高级权限的 Entitlement，并把相应商品关联到该 Entitlement。
4. 配置 Current Offering；需要按场景分流时再配置 Placements。

这些商品关系留在 RevenueCat 后台，不复制到 Kit 或 App 源码。

## 给 Agent 的集成 Skill

仓库内附带 [`$integrate-revenuecatkit`](.agents/skills/integrate-revenuecatkit/SKILL.md)。它包含接入顺序、身份策略、职责边界、迁移检查，以及可直接改造成 App 代码的[参考实现](.agents/skills/integrate-revenuecatkit/references/integration-reference.md)。

让 agent 在本仓工作时可以直接要求：

```text
使用 $integrate-revenuecatkit，把这个 App 迁移到 RevenueCatKit，并完成迁移检查。
```

在其他仓库接入时，从该仓库解析到的 RevenueCatKit semver tag checkout 中直接读取 skill；若本机尚无 checkout，则通过 GitHub API 只读获取本仓库对应 tag 下的 skill。不要把它复制进目标仓库或个人 skills 目录——正身只在 RevenueCatKit 中维护。skill 是实施手册，不替代目标 App 自己的工程约定；若目标仓库有 `AGENTS.md`，两者必须同时遵守。

## 职责边界

RevenueCatKit 统一负责：

- SDK 初始化，以及公司统一的网络代理和日志策略
- Apple Ads（AdServices）归因令牌采集：配置 SDK 时自动开启，不需要 ATT 授权，App 不另行调用
- 匿名、已登录及混合身份模式与 App User ID 校验
- `CustomerInfo` 获取、主动刷新和变化监听
- Entitlement 到统一 `AccessLevel` 的转换
- 当前 Offering、Placement Offering、介绍优惠展示元数据和内购资格
- 购买、恢复、重复点击保护及错误归一化
- Sandbox、TestFlight、App Store 等分发环境诊断

每个 App 仍独立负责：

- RevenueCat Public SDK Key
- 代表高级会员的 Entitlement ID
- 允许的身份模式，以及已登录时使用的稳定账号 ID
- 在哪个业务位置请求哪个 Placement
- 何时展示付费墙、多个 Surface 的展示顺序
- 付费墙视觉、文案和 App 内会员方案展示

产品组合、价格和可购买资格来自 RevenueCat Offering，不在 Kit 或 App 代码中维护固定商品清单。App 不按 `productID` 判断权益或推断历史会员方案；当前付费墙只使用 Offering 返回的本地化商品信息与 `packageType`。`productID` 仅保留为诊断信息。

Kit 不依赖 RevenueCat Paywalls UI，也不创建任何页面。

## 初始化

配置类型嵌套在唯一入口 `RevenueCatClient` 下，避免再出现一层同名 Kit 配置：

```swift
import RevenueCatKit

let client = RevenueCatClient.shared
let configuration = RevenueCatClient.Configuration(
    publicSDKKey: "appl_…",
    premiumEntitlementID: "premium",
    identityPolicy: .anonymousAndIdentified
)
```

若启动时已有稳定账号 ID（含上次确认并落盘的购买身份），先声明再配置：

```swift
client.setDesiredIdentity(.account(RevenueCatClient.AppUserID(accountID)))
try await client.configure(configuration)
```

若 persist key 还不存在、也没有账号会话，先不要声明身份。无 desired identity 地 `configure`，再按恢复结果认领或确认匿名：

```swift
try await client.configure(configuration)
if client.state.isAnonymous == false,
   let restoredID = client.state.currentAppUserID {
    client.setDesiredIdentity(.account(restoredID))
} else {
    client.setDesiredIdentity(.anonymous)
}
```

`setDesiredIdentity(_:)` 是 App 唯一的身份入口。它可以在 `configure(_:)` 前调用。首次 `configure` 不把账号传给 `Purchases.configure`，先恢复本机已有的 RevenueCat 用户，再用 `logIn` 对齐；这样旧匿名付费身份会被 alias，而不是被新 UUID 直接覆盖。账号事实一确定就应声明，不要等 CloudKit 或其他能力校验。后续登录或换号也走同一入口。

`setDesiredIdentity(.anonymous)` 会让 Kit 调用 `Purchases.logOut()`。允许未登录购买的 App（`.anonymousAndIdentified`）在用户只退出云备份时，应保留上次确认的购买身份，并把它持久化到冷启动。

没有账号会话、也还没有 App 自己的 persist key 时，不要先声明匿名。先 `configure` 让 Kit 恢复本机 RevenueCat 用户：若 `state.isAnonymous == false` 且已有 `currentAppUserID`，把该 ID 认领并落盘；只有恢复结果确认是匿名，才声明 `.anonymous`。否则会把「升级前已退出登录、但 RevenueCat 仍是 identified 付费用户」`logOut()` 掉。删号或明确重置购买身份时才主动声明匿名。

换号期间 `state.identityAlignment` 为 `.transitioning`，`state.accessLevel` 固定为 `.unknown`；失败会落到 `.failed(error)`，重复声明同一身份可显式重试。

本机已持有目标身份时（冷启动恢复、对齐重试）不做这次降级：`identityAlignment` 保持 `.matching`，首次 CustomerInfo 返回前用本机已确认过的高级权益填充 `state.entitlement`（`.premiumInGracePeriod` + `entitlementTemporarilyMissing`，`freshness` 为 `.cachePermitted`，并带上上次确认时记录的到期日），真实响应一到就替换。RevenueCatKit 2.0 没记录到期日的存量 provenance 会从 RevenueCat 自己按身份隔离的 CustomerInfo 缓存补齐；上次到期日在七天内的订阅仍沿用既有撤权保护，以覆盖正常自动续费确认窗口。首次刷新失败仍落到 `.failed(error)`，由宿主既有网络 / 前台恢复路径重复声明同一身份后重试。没有本机确认记录、没有可核实的 RevenueCat 缓存，或到期已超过保护期时仍然是 `.unknown`。

身份策略：

- `.anonymousOnly`：只允许 RevenueCat 匿名身份。
- `.identifiedOnly`：配置前必须声明账号身份；可以切换已识别账号，不能切换成匿名身份。
- `.anonymousAndIdentified`：同时支持匿名用户与账号用户。

配置只包含 App 自己拥有的不可变事实。代理、日志级别和环境识别等公司约定留在 Kit 内统一维护。

## 权益

```swift
switch RevenueCatClient.shared.state.accessLevel {
case .premium, .premiumInGracePeriod:
    unlockPremiumFeatures()
case .free:
    requestPaywallIfPolicyAllows()
case .unknown:
    preserveLoadingOrLastKnownState()
}
```

权限只依据配置的 Entitlement 和 RevenueCat `CustomerInfo`。`.premiumInGracePeriod` 仍然授予高级权限；`.unknown` 不应被提前当成免费用户。

无需重复实现这组映射时，可使用安全的三态便利属性：

```swift
let premiumAccess: Bool? = RevenueCatClient.shared.state.accessLevel.premiumAccess
```

其中 `true` 表示已确认有权限，`false` 表示已确认免费，`nil` 表示尚未得到可信结论。

需要更多诊断信息时读取 `state.entitlement`，其中包含账单状态、到期时间、Store、Sandbox 标记、请求时间和快照新鲜度。`state.entitlement.diagnostics` 另带 RevenueCat 已记录的 entitlement key、当前环境激活 key，以及该用户名下出现过的产品 ID。这些集合是诊断数据，不是业务配置，也不得用来判断是否解锁功能。

购买返回 `.notEntitled`，或刷新后权益未激活时，用 Kit 给出的判别结论，不要在宿主里再写一套：

```swift
let diagnostics = RevenueCatClient.shared.state.entitlement?.diagnostics
let diagnosis = diagnostics?.diagnosis
```

`diagnosis` 区分的是处置动作，不是用户可见文案：

- `.productNotAttachedToEntitlement`：该产品 ID 已出现在用户名下，但期望的 entitlement 未激活。通常是后台「产品 → entitlement」映射漏配。
- `.transactionNotYetSynced`：该产品 ID 尚未出现在用户名下。按同步延迟处理，重试恢复购买，不要改后台映射。
- 无本次购买上下文时，才会落到 `.entitlementIDMissing` 或 `.entitlementInactiveUnknownCause`。购买路径会在下单时冻结产品 ID；同一身份在权益仍未激活期间的 CustomerInfo 流刷新会保留它。一旦权益被确认，后续到期或退款刷新回到撤权路径。

`allPurchasedProductIDs` 是该用户的产品历史，不是「这一笔交易已入账」。同一 product ID 复购时，旧记录仍在集合里。上报时使用 `diagnostics.telemetryContext`，集合已排序，便于在 Sentry 里比对。

`entitlements.all` 只包含该用户被授予过的 key，不是项目级 entitlement 全表。首购未到账时它恒为空，所以有购买上下文时必须先看产品是否已在用户名下，不能先查 key 是否存在。

需要绕过缓存主动确认时：

```swift
let snapshot = try await RevenueCatClient.shared.forceRefresh()
```

## Offering 与购买

默认读取 RevenueCat 当前 Offering：

```swift
let offeringState = try await RevenueCatClient.shared.loadOffering()
```

在 onboarding、功能拦截或活动等位置读取 Placement Offering：

```swift
let offeringState = try await RevenueCatClient.shared.loadOffering(
    for: .placement("onboarding_end")
)
```

App 使用 `OfferingSnapshot.purchaseOptions` 绘制自己的付费墙，并以不透明的 `PurchaseOptionID` 发起购买。数组顺序跟随 RevenueCat Dashboard，不是套餐默认值；若产品要默认终身或年付，按 `packageType` 选择。

```swift
guard case .available(let offering) = offeringState,
      let option = offering.purchaseOptions.first(where: { $0.packageType == .lifetime })
        ?? offering.purchaseOptions.first else {
    return
}

let outcome = try await RevenueCatClient.shared.purchase(option.id)
```

每个 `OfferingScope` 都有独立的 `idle / loading / available / missing / empty / failed` 状态，统一保存在 `client.state.offerings`。只有 `.available` 暴露可购买选项；刷新失败、空结果或身份切换都不会继续复用旧商品。相同 Offering ID 同时出现在 current 与 Placement 时，两边的快照和购买句柄也互不干扰。

`PurchaseOptionID` 是快照级不透明标识，只对生成它的当前身份和 Offering scope 快照有效。即使刷新前后复用了相同 Offering ID 与 Package ID，Kit 也不会把旧标识重新绑定到新商品。账号切换或该 scope 刷新后，App 应使用最新状态重绘页面。

仅使用匿名购买身份的应用，可在启动刷新成功后和从后台返回时调用 `try await client.recoverAnonymousPurchasesIfNeeded()`。仅当当前身份已对齐、状态为免费且 StoreKit 持有已验证的买断或自动续期订阅时，Kit 才静默同步。同步可能合并匿名身份。授权以返回的会员权益为准。未发起同步返回 `nil`，无有效权益返回 `.noActiveEntitlement`。每次启动最多提交两次，失败后可在下次进入前台时重试。未读到交易不占提交次数。自动恢复失败不应阻断商品加载或手动恢复。

手动恢复购买

```swift
let outcome = try await RevenueCatClient.shared.restorePurchases()
```

购买和恢复返回有信息量的结果枚举，不用 `Bool` 混淆取消、待处理、无有效权益与真正失败。

### 购买结果待确认与 5.0 接入

网络错误不能证明购买失败：App Store 可能已经扣款，中断的只是向 RevenueCat 提交收据。Kit 因此在购买遇到网络错误时先核对一次会员，前台最多等 3 秒。

| 核对结果 | `purchase(_:)` |
|---|---|
| 会员有效，且本次商品已入账 | 返回 `.purchased` |
| 核对成功，会员未生效或本次商品未入账 | 抛出 `networkUnavailable` |
| 核对失败或超时 | 返回 `.confirmationPending(diagnostics)` |

「本次商品已入账」指它出现在 `allPurchasedProductIDs` 中。已是会员的用户换购其他商品时，原有会员仍然有效，不能据此认定本次购买成功；此时抛出 `networkUnavailable` 不表示原有会员失效。

收到 `.confirmationPending` 时：

- 不提示购买失败。告诉用户结果尚未确认，请勿重复购买。也不写「已收到付款」，StoreKit 自身的网络错误同样会走到这里。
- 不计入购买失败的统计。诊断用 `diagnostics.telemetryContext` 合并进宿主已有的错误事件。
- 不必自行重试。操作锁已经释放，Kit 在后台再核对几次，本次购买入账后 `state` 自动更新。
- 与 `.pending` 分开处理：后者表示系统在等待批准付款，例如「购买前询问」。

5.0 是源代码不兼容版本：将依赖最低版本设为 `5.0.0`，使用兼容范围并提交实际解析后的 `Package.resolved`。对 `PurchaseOutcome` 的穷举 `switch` 须增加该分支，不要用 `default` 归入失败。

## 并发与错误

配置、购买、恢复和身份对齐共享互斥操作门。购买或恢复期间的新身份会排队，在 StoreKit 操作完成后按“最后一次声明优先”对齐；旧身份的完成结果不会重新授予权限。重复操作立即抛出 `RevenueCatClientError.operationInProgress`；取消调用方 Task 不会提前释放仍在 StoreKit 中进行的购买。

上层只处理 `RevenueCatClientError`，无需依赖 RevenueCat `ErrorCode`。可观察的 `client.state.operation` 用于统一驱动加载态和禁用重复点击。

### 网络诊断与 3.0 接入

`RevenueCatClientError.networkUnavailable` 携带 `NetworkFailureDiagnostics`。诊断属于当前错误实例；Kit 不维护共享的“最近一次错误”，也不改变权益、重试或用户取消行为。

宿主在现有错误事件中合并 `error.networkDiagnostics?.telemetryContext`。`network_category` 固定为 `network`、`offline` 或 `endpoint_blocked`；仅直接底层错误属于 `NSURLErrorDomain` 且错误码命中 `TransportCode` 白名单时，附带 `network_transport_domain` 和 `network_transport_code`。缺失字段表示没有可保留的证据，不代表某种网络原因已被排除。诊断不保存 URL、描述、任意 userInfo、账户或收据。

3.0 是源代码不兼容版本：将依赖最低版本设为 `3.0.0`，使用兼容范围并提交实际解析后的 `Package.resolved`。`case .networkUnavailable:` 分类仍可沿用；构造测试错误时改为 `.networkUnavailable(.init(category: .network))`。错误相等比较包含诊断载荷，按类别判断应使用模式匹配。2.x 消费者必须单独完成升级与遥测接线，发布 Kit 本身不会补齐宿主上报，也不代表产品购买故障已修复。

### SDK 有限诊断与 4.0 接入

`RevenueCatClientError.unknown` 携带可选的 `SDKFailureDiagnostics`。宿主将当前错误的 `sdkDiagnostics?.telemetryContext` 合并进已有错误事件，同时保留已有 `networkDiagnostics` 接线、事件名、outcome 和用户提示。诊断随错误实例传递，不建立共享的最近错误状态。

字段只包含白名单值：`sdk_error_code` 为 `configuration`、`invalid_credentials`、`invalid_apple_subscription_key`、`unexpected_backend_response`、`unknown_backend`、`product_request_timed_out`、`store_problem` 或 `product_already_purchased`；`sdk_error_category` 分别归入 `configuration`、`service`、`store`。只有直接底层错误也是白名单 SDK 错误时，才附带 `sdk_underlying_error_code`，不递归、不解析描述、不传原始数值或任意域。

这些值表示 SDK 报告的分类，不是最终根因证明。SDK 会把商品请求超时包成 configuration 错误，此时外层为 `configuration`，直接底层为 `product_request_timed_out`；不得据外层分类自动修改后台配置。`unknown(nil)` 表示没有可保留的证据，不能反推已发生某种配置或网络错误，也不能排除这些原因。诊断不得用于权益、商品选择、重试策略或用户文案。

4.0 为源代码不兼容版本：最低版本设为 `4.0.0`，使用兼容范围并提交实际解析后的 `Package.resolved`；原无载荷错误构造改为 `.unknown(nil)`，`case .unknown:` 分类仍可沿用。相等比较包含诊断载荷，业务分类用模式匹配。现有取消、待处理、网络错误，以及 storeProblem/productAlreadyPurchased 的购买后权益确认流程保留原语义。宿主只测试字段进入已有事件，不重新解析 RevenueCat SDK。Kit 发布不能恢复历史样本已丢失的信息，也不表示产品购买故障已修复。


`DistributionChannel` 只用于诊断和环境标记，绝不参与会员权限判断。

## 接入验收

合并前至少确认：

- App 源码没有直接 `import RevenueCat`，App target 没有直接链接 RevenueCat product。
- App 只配置 Public SDK Key、Premium Entitlement ID、Identity Policy 和实际使用的 Placement ID。
- 没有硬编码 Product ID、按 Product ID 分支或判断权益，也没有写死 Offering ID 或本地商品清单；快照里的 `productID` 只可用于诊断。
- 已有稳定账号 ID 时，在 `configure(_:)` 前通过 `setDesiredIdentity(.account)` 声明，不等 CloudKit。账号事实还在加载时不要声明身份，也不要为了“先启动 SDK”而发 `.anonymous`。persist key 不存在且没有账号会话时，先无 desired identity 地 `configure`，再按恢复结果认领 identified 用户或确认匿名。首次配置必须先恢复本机 RevenueCat 用户再 `logIn`。可选登录的 App 退出云账号时不声明 `.anonymous`，并把上次购买身份持久化到冷启动。删号或明确重置才声明匿名。网络/前台要对齐失败重复声明同一身份。
- `.unknown` 与 `.free` 分开处理，`.premiumInGracePeriod` 继续授予高级权限。
- 付费墙完整处理 Offering 的 loading、missing、empty、failed 和 available 状态。
- 购买只使用最新快照的 `PurchaseOptionID`，购买与恢复期间禁用重复提交。
- `.confirmationPending` 有单独的提示，提醒不要重复购买，不显示为购买失败。
- 恢复购买入口、协议和隐私入口不因 Offering 加载失败而消失。
- App 自己负责本地化错误文案；用户可见文本不直接展示 SDK 错误或内部标识符。
- 至少覆盖配置、身份切换、权益映射、Offering 降级、购买/恢复结果和“App 不直连 SDK”的回归测试。

## License

RevenueCatKit 使用 [MIT License](LICENSE)。
