# 智能扫描王（SmartScan）— HarmonyOS 5.0+ 原生文档扫描应用

面向 **HarmonyOS 5.0+（API 12）** Stage 模型开发的类「全能扫描王」原生 ArkTS + ArkUI 应用，融合华为 **Vision Kit**、**Core Vision Kit**、**Image Kit**、**Share Kit** 与零依赖纯 ArkTS 算法引擎（透视矫正、自适应二值化、去阴影、PDF 1.4 生成）。

## 核心功能

1. **AI 智能文档扫描（`Vision Kit DocumentScanner`）**
   - 自动边缘检测、自动抓拍与手动拍摄切换、多页连拍（最多 20 页）
   - 支持 **纸质文档** 与 **表格转 Excel** 双模式
   - 支持旋转、删除、重拍以及一键输出 JPG / PDF / Excel
2. **相册导入与手动四点透视矫正（离线纯 ArkTS 引擎）**
   - 通过 `photoAccessHelper.PhotoViewPicker` 零权限批量导入图片
   - 内置 `EdgeDetector`（亮度纸张检测 + Sobel 梯度回退）自动吸附四角
   - 交互式 `CropOverlayView` 画布支持手指拖拽四角顶点（含三分线参考网格）
   - 内置 `ImageProcessor`：精确 **8×8 高斯消元单应性透视变换** + **双线性插值** + 90° 旋转
3. **6 种扫描增强滤镜 + 亮度/对比度微调**
   - **增强锐化（Magic Color）**：背景归一化 + 彩印/印章饱和度强化 + 3×3 轻度锐化
   - **黑白文档**：Bradley-Roth 积分图自适应局部阈值，强阴影下依然保持文字锐利
   - **去阴影**：积分图光照背景场估计与除法矫正
   - **灰度模式**、**省墨打印**、**原图**，支持在预览中自由微调亮度/对比度（`-50 ~ +50`）并一键应用至全部页面
4. **签字与涂抹（手写电子签名 / 涂白擦除 / 隐私马赛克）**
   - **手写电子签名**：内置墨黑/签字蓝/印章红手写板，矢量笔画本地复用（最多保存 5 组），自由拖拽定位与缩放，高清光栅化合成
   - **智能涂白擦除**：自动采样周边纸张背景色柔和覆盖污渍、手指印或手写批注
   - **隐私马赛克打码**：永久像素块打码遮盖手机号、身份证号、金额，导出后不可还原
5. **书页对开拆分（双页拍一变二）**
   - 导入摊开书页自动检测书脊中缝，支持拖动中缝线微调与「去中缝阴影」，一键拆成连续左右两页
6. **端侧离线 OCR 文字识别与智能命名（`Core Vision Kit textRecognition`）**
   - 端侧离线识别简体中文、繁体中文、英文、日文、韩文，自动段落重组排版与实体（手机号/邮箱/网址/日期）一键复制
   - **OCR 智能标题推荐**：自动过滤页码与日期，一键将正文首行标题设为文档名；首页搜索支持标题 + OCR 全文检索
7. **证件正反面 1:1 A4 拼版合成**
   - 按 ISO/IEC 7810 标准物理比例（`85.6 × 54 mm` 居中排版至 `210 × 297 mm` A4），支持防盗斜纹水印与滤镜切换
8. **多页文档管理、PDF 压缩与多页拼长图**
   - 文件夹分类、星标收藏、多维度排序、网格/列表双视图；多页预览、调序、加页、多文档合并
   - 内置零依赖 **`PdfGenerator`（PDF 1.4）** + **3 档体积压缩（高清 / 标准 / 小体积）**，实时显示压缩后大小
   - **多页拼接长图**：≥2 页文档在分享面板自动支持一键垂直拼接高清长图，便于微信等即时查看
9. **碰一碰分享 + 分享到其他应用（无需服务器、无需网络）**
   - 文档详情页 / PDF 预览页可见时注册 `harmonyShare.on('knockShare')`，与对方 HarmonyOS 5+ 手机**顶部轻碰**即可发送 PDF、单页图片或长图（蓝牙 / Wi-Fi 直连，本地传输）
   - 统一分享面板：PDF（含压缩档位）/ 当前页 / 拼长图切换、碰一碰引导动效、保存到文件、系统分享面板
   - 页面隐藏或应用退到后台自动解除监听；不支持碰一碰的设备自动降级为系统分享面板
10. **深浅色模式 & 响应式断点**
   - 完整的 `base` 与 `dark` 资源表，沉浸式安全区适配，手机/折叠屏/平板自适应网格

## 项目结构

```text
SmartScanHarmony/
├── AppScope/                          # 应用级配置与分层图标
├── build-profile.json5                # HarmonyOS 5.0.0(12) 构建配置
├── hvigor/hvigor-config.json5         # hvigor 5.0.0 配置
├── entry/
│   └── src/main/
│       ├── module.json5               # Stage 模块配置（零敏感权限，权限最小化）
│       ├── resources/                 # base/dark 色板、zh_CN/en_US 字符串、隐私政策文案、启动图标
│       └── ets/
│           ├── entryability/          # EntryAbility（沉浸式安全区 & 断点监听）
│           ├── entrybackupability/    # 备份恢复扩展
│           ├── common/                # Constants / Logger
│           ├── model/                 # ScanModels（严格 ArkTS 类型与枚举）
│           ├── core/                  # 纯 ArkTS 算法引擎（13 项独立单测全覆盖）
│           │   ├── EdgeDetector.ets
│           │   ├── ImageProcessor.ets
│           │   ├── PageAnnotator.ets      # 手写签名 / 取纸色涂白擦除 / 永久马赛克
│           │   ├── BookSplitter.ets       # 书页中缝检测 / 对开拆分 / 去书脊阴影
│           │   ├── LongImageStitcher.ets  # 多页等宽拼接长图（含 OOM 高度保护）
│           │   ├── PdfGenerator.ets
│           │   ├── IdCardComposer.ets
│           │   └── OcrFormatter.ets
│           ├── service/               # HarmonyOS 5.0+ 系统 Kit 封装层
│           │   ├── StorageService.ets
│           │   ├── ImageIOService.ets
│           │   ├── OcrService.ets
│           │   ├── ExportShareService.ets
│           │   ├── KnockShareService.ets  # Share Kit 碰一碰分享（harmonyShare，API 12）
│           │   ├── ConcurrentTasks.ets    # TaskPool @Concurrent 并发任务
│           │   ├── DocumentStore.ets      # relationalStore(RDB) 持久层
│           │   └── DocumentRepository.ets
│           ├── components/            # DocumentCard(@Reusable) / KnockShareCard / PrivacyAgreementDialog / CropOverlayView / FilterStrip / EmptyStateView
│           └── pages/                 # Navigation + NavPathStack 全部页面（含 PageAnnotatePage / BookSplitPage）
├── entry/src/test/LocalUnit.test.ets  # DevEco Studio Hypium 单元测试用例
└── tests/
    ├── run_core_tests.mjs             # 核心算法严格 TS 编译与 25 项核心单测脚本
    └── run_deep_tests.mjs             # 5 层深度静态/集成/算法/性能/上线门禁测试脚本
```

## 在 DevEco Studio 中打开与运行

1. 安装 **DevEco Studio 5.0.0 Release 及以上版本**（配套 HarmonyOS 5.0+ SDK，API 12+）。
2. 选择 **Open** → 打开 `SmartScanHarmony/` 目录。
3. 等待 hvigor 自动同步工程配置。
4. 进入 **File → Project Structure → Signing Configs**，调试阶段勾选自动签名（Auto-sign）并连接 HarmonyOS 5.0+ 真机（或模拟器）。
   - 注意：`Vision Kit DocumentScanner` 与 `Core Vision Kit textRecognition` 的完整 AI 模型需在 HarmonyOS 5.0+ 真机上运行；相册导入、多假设离线 AI 边缘识别、亚像素磁吸裁剪、8 种扫描滤镜、手写签字涂抹、书页拆分、证件 A4 合成、PDF 压缩导出与文档管理在真机及模拟器上均可直接运行。
5. 点击 **Run 'entry'** 部署启动。

## 打包上线（HarmonyOS AppGallery Release `.app`）

工程已完成发布前清理（零演示数据与冗余资源、已启用 Release 代码与属性混淆、已补齐个人开发者隐私合规、`.gitignore` 已屏蔽签名证书与密钥文件）：

1. **核对包名与版本**：检查 `AppScope/app.json5` 中的 `bundleName`（需与华为 AppGallery Connect 创建的 HarmonyOS 应用包名一致）、`versionCode` 与 `versionName`。
2. **配置正式发布签名（Release Signing）**：
   - 在 DevEco Studio 打开 **File → Project Structure → Project → Signing Configs**，取消勾选 *Automatically generate signature*，填入 AGC 申请的发布证书（`.cer`）、发布 Profile（`.p7b`）与本地密钥库（`.p12`）。
   - 切勿将包含真实签名密码的 `build-profile.json5` 改动或 `.p12`/`.p7b`/`.cer` 提交到公开仓库。
3. **切换构建模式为 `release` 并生成上架包**：
   - 在 DevEco Studio 右上角将 Build Mode 切换为 **`release`**（会自动启用 `entry/build-profile.json5` 中的混淆与 `entry/obfuscation-rules.txt` 白名单）。
   - 菜单选择 **Build → Build Hap(s)/APP(s) → Build APP(s)**，输出用于华为应用市场提交的 `.app` 文件（位于 `build/outputs/default/`）。
4. **AGC 隐私政策与合规核对**：
   - 可将仓库内的 `docs/privacy_policy.html` 托管（如 GitHub Pages）作为 AGC 后台填写的独立隐私政策链接；确认 `Constants.ets` 与 `docs/privacy_policy.html` 中的个人开发者主体名与联系邮箱与 AGC 实名信息一致。

## 在命令行验证核心算法与上线门禁

当前 Linux 环境无 DevEco Studio GUI，已提供严格 TypeScript（`strict: true`）全量测试脚本：

```bash
node tests/run_core_tests.mjs
node tests/run_deep_tests.mjs
```

## 关键 HarmonyOS 5.0 API 兼容性说明

- `compatibleSdkVersion`: `"5.0.0(12)"`、`targetSdkVersion`: `"5.0.0(12)"`、`runtimeOS`: `"HarmonyOS"`。
- 仅使用 API 12+ 稳定接口（如 `Navigation` + `NavPathStack`、`bindSheet`、`packToData`、`PhotoViewPicker`、`DocumentViewPicker(context)`、`pasteboard.createData`、`systemShare.SharedData`、`harmonyShare.on/off('knockShare')`、`SharableTarget.share`），碰一碰仅使用 5.0.0(12) 起始接口（未使用 API 15 `reject` / API 20 `updateShareData`），未调用废弃的 `@ohos.router` 或高于 API 12 的实验接口（如 API 18 `getHostContext` 或 API 26 `DocumentScannerController`）。

## 依据华为开发规范的优化（v1.1）

- **隐私合规**：首次启动隐私政策弹窗（同意前不初始化数据层）、设置页可随时查看政策 / 撤回同意 / 清除全部数据；移除未使用的 `CAMERA` 权限（系统文档扫描控件与 Picker 无需授权）。
- **性能**：逐像素运算、证件拼版、PDF 读写与目录统计迁移至 `TaskPool`；首页长列表改为 `LazyForEach + @Reusable + cachedCount`；图片按显示尺寸 `sourceSize` 解码；搜索输入防抖。
- **数据**：文档/文件夹由单个 Preferences JSON 串迁移到 `relationalStore`（按行增量写入，自动迁移旧数据），Preferences 仅保存设置与隐私同意状态；备份配置纳入数据库目录。
- **状态管理**：仓库对外返回快照，修复详情页"同一引用赋值不刷新"问题；编辑器草稿不再使用 `@State` 数组；裁剪编辑返回拦截二次确认。
- **UX / 无障碍**：底部导航、快捷入口、卡片操作改用 HarmonyOS Symbol；图标热区 ≥ 40vp；补充 `accessibilityText`；删除操作二次确认；硬编码颜色改为 base/dark 资源；新增 `zh_CN` / `en_US` 资源目录。
- **工程**：日志改用 `hilog`（domain + `%{public}s`）；混淆白名单补齐持久化字段；Code Linter 启用 `@security` 与组件复用相关性能规则。

详细审查报告见项目根目录 [`code_review_report.md`](./code_review_report.md)。
