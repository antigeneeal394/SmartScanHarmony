# 智扫扫描 · 华为开发规范审查报告（v1.1）

项目：`/home/antigravity/SmartScanHarmony`（HarmonyOS 5.0+ / API 12，Stage 模型，ArkTS）

审查依据：ArkTS 编码规范与高性能编程实践、ArkUI 性能优化（长列表/组件复用/图片）、状态管理最佳实践、TaskPool 并发指南、数据管理（Preferences / 关系型数据库）、应用隐私保护与 AppGallery 上架审核要求、HarmonyOS 设计规范（交互/无障碍/深色模式）、国际化、HiLog 日志规范、代码混淆与备份恢复。

| 级别 | 含义 | 数量 | 状态 |
|---|---|---|---|
| P0 | 违反上架审核或会导致卡顿/数据问题，必须修改 | 5 | ✅ 已修复 |
| P1 | 违反性能/体验/工程规范，建议修改 | 10 | ✅ 已修复 |
| P2 | 后续迭代建议 | 10 | ⏳ 待处理 |

---

## P0 必改项（已修复）

### 1. 首次启动缺少隐私声明弹窗，且同意前就读写数据
- **问题**：启动即初始化仓库、读写用户数据，没有隐私政策弹窗。
- **依据**：AppGallery 审核要求——首次启动必须弹出隐私声明，**用户同意前不得处理个人数据**；须提供隐私政策入口与撤回同意的途径。
- **修复**：
  - 新增 [PrivacyAgreementDialog.ets](file:///home/antigravity/SmartScanHarmony/entry/src/main/ets/components/PrivacyAgreementDialog.ets)（可展开全文，同意/不同意）。
  - [Index.ets](file:///home/antigravity/SmartScanHarmony/entry/src/main/ets/pages/Index.ets)：`onWillDismiss` 拦截返回键关闭；**同意后才初始化仓库**；不同意时二次确认“退出应用 / 再次查看”。
  - 新增 [PrivacyPolicyPage.ets](file:///home/antigravity/SmartScanHarmony/entry/src/main/ets/pages/PrivacyPolicyPage.ets)；[SettingsPage.ets](file:///home/antigravity/SmartScanHarmony/entry/src/main/ets/pages/SettingsPage.ets) 增加“隐私政策”“撤回同意”“清除全部数据”。
  - 同意状态带版本号（`PRIVACY_POLICY_VERSION`），政策更新后会重新弹窗。

### 2. 申请了不需要的相机权限
- **问题**：`module.json5` 申请了 `ohos.permission.CAMERA`，但拍照走系统相机 / VisionKit，应用本身用不到这个权限。
- **依据**：权限最小化原则；审核会拒绝“申请与功能无关的权限”。
- **修复**：[module.json5](file:///home/antigravity/SmartScanHarmony/entry/src/main/module.json5) 删除 CAMERA 声明和对应的说明字符串。

### 3. 主线程上做像素级重计算
- **问题**：边缘检测、透视矫正、滤镜、证件合成、PDF 生成、目录大小统计都在 UI 线程同步执行，大图会掉帧甚至卡死（AppFreeze）。
- **依据**：TaskPool 并发指南——耗时任务（>16ms）应放到 TaskPool；`@Concurrent` 函数必须是顶层函数，只能用参数、局部变量和 import 进来的内容。
- **修复**：
  - 新增 [ConcurrentTasks.ets](file:///home/antigravity/SmartScanHarmony/entry/src/main/ets/service/ConcurrentTasks.ets)：`processScanPipelineTask`、`detectCornersTask`、`composeIdCardTask`、`buildPdfFileTask`、`computeDirBytesTask`。
  - [ImageIOService.ets](file:///home/antigravity/SmartScanHarmony/entry/src/main/ets/service/ImageIOService.ets)、[ExportShareService.ets](file:///home/antigravity/SmartScanHarmony/entry/src/main/ets/service/ExportShareService.ets)、[SettingsPage.ets](file:///home/antigravity/SmartScanHarmony/entry/src/main/ets/pages/SettingsPage.ets) 改为异步调用；适配 API 12 的 `Object[]` 参数（不能传 null，用“宽度为 0 的空图”表示缺省）。

### 4. 用 Preferences 存不断增长的文档 JSON
- **问题**：全部文档序列化成一个大 JSON 存进 Preferences。
- **依据**：Preferences 官方限制——Key ≤ 1024B，Value ≤ 16MB，XML 模式会把全部内容加载进内存，**不适合存储数量会持续增长的数据**。
- **修复**：
  - 新增 [DocumentStore.ets](file:///home/antigravity/SmartScanHarmony/entry/src/main/ets/service/DocumentStore.ets)：relationalStore（`smartscan.db`，安全级别 S3），文档表和文件夹表分开，批量写入使用事务。
  - [DocumentRepository.ets](file:///home/antigravity/SmartScanHarmony/entry/src/main/ets/service/DocumentRepository.ets)：Preferences 只存设置；首次启动自动把旧版 Preferences 数据迁移到 RDB（`migrateFromPreferencesIfNeeded`）。

### 5. 状态管理：修改的是同一个对象引用，UI 不刷新
- **问题**：仓库直接返回内部对象，页面改完再赋回 `@State`，引用没变，框架检测不到变化，界面显示旧数据；外部也能绕过仓库直接改内部数据。
- **依据**：状态管理最佳实践——复杂对象要通过新引用触发更新，避免共享可变状态。
- **修复**：[ScanModels.ets](file:///home/antigravity/SmartScanHarmony/entry/src/main/ets/model/ScanModels.ets) 新增 `clonePage` / `cloneDocument`；仓库对外接口统一“入参克隆、出参克隆”。[CropEnhancePage.ets](file:///home/antigravity/SmartScanHarmony/entry/src/main/ets/pages/CropEnhancePage.ets) 草稿改为普通数组 + `@State draftCount`，避免对大数组做深度观察。

---

## P1 建议项（已修复）

| # | 问题 | 依据 | 修复 |
|---|---|---|---|
| 1 | 首页用 ForEach 一次渲染全部卡片；缩略图按原图尺寸解码 | 长列表优化：LazyForEach + cachedCount + @Reusable；图片用 `sourceSize` 按显示尺寸解码 | [DocumentCard.ets](file:///home/antigravity/SmartScanHarmony/entry/src/main/ets/components/DocumentCard.ets) 改为 `@Reusable`，只接收基础类型 @Prop，加入 `DocumentCardDataSource`；[DocumentsHomePage.ets](file:///home/antigravity/SmartScanHarmony/entry/src/main/ets/pages/DocumentsHomePage.ets) 使用 LazyForEach + `reuseId`；详情页和 PDF 预览页加 `sourceSize` |
| 2 | 复用组件的参数里传了函数调用，回调写成内联闭包 | 组件复用规范（no-func-as-arg-for-reusable-component） | 回调改为 `(docId) => void`，父组件用箭头函数成员 |
| 3 | 搜索框每输入一个字都全量过滤 | 避免高频重复计算 | 250ms 防抖，`aboutToDisappear` 时清掉定时器 |
| 4 | 用 console 打日志 | HiLog 日志规范（domain/tag，隐私参数用 `%{private}`） | [Logger.ets](file:///home/antigravity/SmartScanHarmony/entry/src/main/ets/common/Logger.ets) 改用 hilog（0x5C4A / SmartScan）；空 `catch` 统一补上日志 |
| 5 | 编辑页返回时未保存的内容直接丢失；删除没有确认 | 设计规范：防止误操作、破坏性操作需要二次确认 | 裁剪页加 `dirty` 标记 + `onBackPressed` 确认；删除文档、清除全部数据加 AlertDialog 确认 |
| 6 | 用 emoji 当图标，点击区域偏小，读屏读不出含义 | 设计规范：系统图标 HM Symbol，点击热区 ≥ 40vp（推荐 48vp），无障碍文本 | Tab 栏、FAB、卡片、头部按钮换成 `SymbolGlyph`（使用已核实的 `sys.symbol.*` 名称）；热区 ≥ 40vp / `responseRegion`；补充 `accessibilityText` |
| 7 | 代码里写死颜色，深色模式下显示异常 | 深色模式适配：颜色使用资源，`dark/` 目录对应提供 | 新增 scrim/editor/on_dark/tint 等约 20 个颜色，base 和 dark 一一对应 |
| 8 | 没有多语言资源目录 | 国际化规范 | 新增 `zh_CN` / `en_US`（entry 和 AppScope）；Tab 标题、页数等改用 `$r('app.string.*')` |
| 9 | 混淆规则没有保留序列化字段 | 代码混淆指南：JSON 序列化和路由参数的字段要加 `-keep-property-name` | [obfuscation-rules.txt](file:///home/antigravity/SmartScanHarmony/entry/obfuscation-rules.txt) 补齐保留名单，删掉已废弃的字段 |
| 10 | 备份配置漏掉数据库；窗口监听没有注销；linter 规则不全 | 备份恢复指南；生命周期资源释放；Code Linter 规则集 | [backup_config.json](file:///home/antigravity/SmartScanHarmony/entry/src/main/resources/base/profile/backup_config.json) 加入 database 目录、排除导出缓存；[EntryAbility.ets](file:///home/antigravity/SmartScanHarmony/entry/src/main/ets/entryability/EntryAbility.ets) 在 `onWindowStageDestroy` 里 `off` 掉监听；[code-linter.json5](file:///home/antigravity/SmartScanHarmony/code-linter.json5) 增加 `@security/recommended` 和组件复用、按需加载相关规则 |

---

## P2 后续建议（未修改）

1. **字符串资源化**：其余页面（工具箱、OCR、证件、详情页的部分文案）还有写死的中文，建议全部移到 `string.json`，并补充英文翻译。
2. **剩余 emoji 图标**：ToolboxPage、DocumentDetailPage 和底部弹出面板中的 emoji 也换成 SymbolGlyph。
3. **一多适配**：用 GridRow / 断点适配平板和折叠屏（双栏列表 + 详情），并在多种设备上实测。
4. **版本号**：设置页的 `v1.0.0` 是写死的，改为从 `bundleManager.getBundleInfoForSelf` 读取。
5. **ID 生成**：`generateId` 改用 `util.generateRandomUUID()`。
6. **隐私政策托管**：把隐私政策放到 AGC 或自有域名上，上架时填写 URL，并和应用内文本保持一致。
7. **签名与发布**：配置 `signingConfigs` 和发布证书，开启 release 混淆后做一次回归测试。
8. **工具链验证**：在 DevEco Studio 中运行 Code Linter、ArkTS 编译和真机测试（重点：VisionKit 文档扫描、OCR、TaskPool 大图处理）。
9. **性能度量**：用 Profiler / AppAnalyzer 测量冷启动、列表帧率和内存，作为优化前后的对比基线。
10. **细节优化**：页数较多时，详情页缩略图也改用 LazyForEach；只读解码时设置 `editable: false`，减少内存占用。

---

## 验证情况

| 项目 | 结果 |
|---|---|
| 核心算法 TS 严格模式单测（`node tests/run_core_tests.mjs`） | ✅ 8/8 通过 |
| JSON / JSON5 配置解析 | ✅ 通过 |
| 静态审计（33 个 .ets）：资源引用存在、深色颜色一一对应、import/export 可解析、无 `any`/`unknown`/`router`/`console`/非空断言、Symbol 名称均在官方列表中 | ✅ 通过 |
| ArkTS 编译 / HAP 打包 / 真机运行 | ⚠️ 当前环境没有 DevEco Studio / hvigor，需要在本地验证 |

> [!IMPORTANT]
> 数据存储已从 Preferences 迁移到 RDB，并附带自动迁移逻辑。建议用旧版本安装包覆盖安装，验证已有文档能完整迁移过来。
