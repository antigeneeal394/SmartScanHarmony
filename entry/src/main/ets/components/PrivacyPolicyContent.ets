import { AppConstants } from '../common/Constants';

/**
 * 华为应用市场（AppGallery）个人开发者合规版《隐私政策》富文本内容组件。
 *
 * 严格对标《华为应用市场审核指南》第 7 章与 GB/T 35273《个人信息安全规范》：
 * 1. 对敏感个人信息（身份证件照片、手写电子签名）采用字体加粗 + 醒目高亮卡片显著提示；
 * 2. 完整覆盖：信息处理范围、零敏感权限与系统安全控件、剪贴板写入说明、零第三方 SDK、
 *    本地 S3 加密存储与系统云备份/手机克隆说明、用户权利（查阅/删除/撤回）、
 *    未成年人个人信息保护、政策更新重弹机制、个人开发者联系方式与 15 个工作日响应承诺；
 * 3. 在首次启动弹窗与“设置 > 隐私政策”页面复用，保证两端文案 100% 一致。
 */
@Component
export struct PrivacyPolicyContent {
  @Prop compact: boolean = false;

  @Builder
  private sectionHeading(title: string) {
    Text(title)
      .fontSize(this.compact ? 14 : 15)
      .fontWeight(FontWeight.Bold)
      .fontColor($r('app.color.ink_primary'))
      .width('100%')
      .margin({ top: this.compact ? 8 : 12, bottom: 2 })
  }

  @Builder
  private bodyParagraph(content: string) {
    Text(content)
      .fontSize(this.compact ? 13 : 14)
      .lineHeight(this.compact ? 20 : 22)
      .fontColor($r('app.color.ink_secondary'))
      .width('100%')
  }

  build() {
    Column({ space: this.compact ? 6 : 8 }) {
      Text(`更新日期：${AppConstants.PRIVACY_UPDATED_DATE} · 生效日期：${AppConstants.PRIVACY_EFFECTIVE_DATE}`)
        .fontSize(12)
        .fontColor($r('app.color.ink_tertiary'))
        .width('100%')

      // 核心摘要与敏感个人信息显著高亮卡片（满足审核指南 7.1 合规要求 3）
      Column({ space: 6 }) {
        Text('隐私保护核心承诺与敏感信息提示')
          .fontSize(13)
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.brand_primary'))
          .width('100%')
        Text() {
          Span('本应用为纯本地离线扫描工具，')
          Span('不申请相机、存储、位置、网络等敏感权限，不接入任何第三方 SDK 或广告，不向任何服务器上传数据。')
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.ink_primary'))
          Span('当您主动使用「证件 1:1 合成」或「手写电子签名」时，本应用仅在本机处理您的')
          Span('身份证件照片、手写签名笔画等敏感个人信息')
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.brand_primary'))
          Span('，并仅保存于您的设备私有沙箱中，随时可一键彻底删除。')
        }
        .fontSize(this.compact ? 12 : 13)
        .lineHeight(this.compact ? 19 : 21)
        .fontColor($r('app.color.ink_secondary'))
        .width('100%')
      }
      .width('100%')
      .padding(12)
      .borderRadius(12)
      .backgroundColor($r('app.color.brand_primary_soft'))

      this.sectionHeading('一、我们如何收集与处理您的信息')
      Text() {
        Span('「智能扫描王」（以下简称“本应用”）由个人开发者（')
        Span(AppConstants.DEVELOPER_NAME).fontWeight(FontWeight.Bold).fontColor($r('app.color.ink_primary'))
        Span('）开发和运营。仅在您主动操作相应功能时，于本机端侧处理以下信息：')
      }
      .fontSize(this.compact ? 13 : 14)
      .lineHeight(this.compact ? 20 : 22)
      .fontColor($r('app.color.ink_secondary'))
      .width('100%')

      Text() {
        Span('1. 文档图片与识别数据：').fontWeight(FontWeight.Bold).fontColor($r('app.color.ink_primary'))
        Span('您主动拍摄或从相册选取的文档图片、裁剪坐标、调色参数、OCR 文字识别结果、文档标题与文件夹分类，仅用于生成扫描件、全文检索及导出 PDF/长图，全部保存在本机应用私有沙箱目录与本地数据库中。')
      }
      .fontSize(this.compact ? 13 : 14)
      .lineHeight(this.compact ? 20 : 22)
      .fontColor($r('app.color.ink_secondary'))
      .width('100%')

      Text() {
        Span('2. 敏感个人信息处理说明（请重点阅读）：')
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.brand_primary'))
        Span('当您主动使用「证件 1:1 合成」或「签字涂抹」功能时，应用会在本机处理您提供的')
        Span('身份证等证件正反面照片')
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.ink_primary'))
        Span('与')
        Span('手写电子签名矢量笔画')
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.ink_primary'))
        Span('，处理目的仅限于在本地生成 A4 拼版图片或在扫描页上落章签字。上述敏感个人信息')
        Span('绝不会离开您的设备或上传至任何云端服务器')
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.ink_primary'))
        Span('；拒绝提供仅影响对应单项功能，不影响其他文档扫描功能。')
      }
      .fontSize(this.compact ? 13 : 14)
      .lineHeight(this.compact ? 20 : 22)
      .fontColor($r('app.color.ink_secondary'))
      .width('100%')

      this.bodyParagraph(
        '3. 零无关信息收集：本应用不收集设备标识符（OAID / UDID / IMEI）、位置信息、通讯录、通话记录、短信、应用安装列表等任何其他个人信息。'
      )

      this.sectionHeading('二、系统能力调用、权限与第三方 SDK 说明')
      this.bodyParagraph(
        '1. 零敏感权限设计：本应用未声明网络、相机、媒体库读写、位置等敏感系统权限。拍照扫描通过系统「文档扫描」控件完成，相册导入通过系统图片选择器（PhotoViewPicker）完成，文件导出通过系统文件保存选择器（DocumentViewPicker）完成，上述能力均由 HarmonyOS 系统授权，仅在您主动触发时单次访问您选定的文件。'
      )
      this.bodyParagraph(
        '2. 端侧 AI 文字识别：OCR 识别调用 HarmonyOS 系统端侧文字识别能力，全程在您的设备本地完成，不上传图片或文字。'
      )
      this.bodyParagraph(
        '3. 分享与碰一碰分享：您点击「分享」或将手机顶部与另一台支持设备轻碰时，由 HarmonyOS 系统分享面板 / 华为分享服务通过蓝牙或 Wi-Fi 直连将您选定的文件发送至您指定的目标应用或设备，文件不经过本应用服务器，本应用不获取接收方设备或账号信息。'
      )
      Text() {
        Span('4. 系统剪贴板说明：').fontWeight(FontWeight.Bold).fontColor($r('app.color.ink_primary'))
        Span('仅当您在文字识别结果页主动点击「复制」按钮时，应用会将识别文本')
        Span('写入系统剪贴板').fontWeight(FontWeight.Bold).fontColor($r('app.color.ink_primary'))
        Span('，便于您粘贴使用；本应用')
        Span('绝不会主动读取或监控').fontWeight(FontWeight.Bold).fontColor($r('app.color.ink_primary'))
        Span('您的剪贴板内容。')
      }
      .fontSize(this.compact ? 13 : 14)
      .lineHeight(this.compact ? 20 : 22)
      .fontColor($r('app.color.ink_secondary'))
      .width('100%')

      this.bodyParagraph(
        '5. 第三方 SDK 声明：本应用未集成任何第三方商业 SDK（无广告 SDK、无统计埋点 SDK、无推送或社交登录 SDK），不向任何第三方共享、转让或公开披露您的个人信息。'
      )

      this.sectionHeading('三、信息存储、安全保护与系统备份')
      this.bodyParagraph(
        '1. 本地加密存储：文档元数据保存在 HarmonyOS 关系型数据库（安全等级 SecurityLevel.S3）中，扫描图片与导出文件保存在应用私有沙箱目录，其他应用无权直接访问；生产环境运行日志已启用系统隐私脱敏机制，不记录用户文档内容。'
      )
      this.bodyParagraph(
        '2. 存储期限与删除：数据仅留存在您的本机设备中，直至您主动删除或卸载本应用。卸载应用后，系统将自动清除应用私有沙箱中的全部数据。'
      )
      this.bodyParagraph(
        '3. 系统云备份与手机克隆说明：本应用适配了 HarmonyOS 系统备份恢复框架。仅当您在系统设置中主动开启「华为云备份」或使用「手机克隆」换机时，操作系统会依据您的系统级授权对本应用沙箱数据进行加密备份或本机迁移；本应用本身不设立服务器，也不会主动联网上传您的数据。'
      )

      this.sectionHeading('四、您的个人信息权利')
      this.bodyParagraph(
        '1. 查阅与更正：您可随时在应用内查阅全部扫描文档与识别文本，并进行重命名、编辑文本、重新裁剪或调整分类。'
      )
      this.bodyParagraph(
        '2. 删除数据：您可随时删除单个页面、单个文档或已保存的手写签名，也可前往「设置 > 清理 PDF 临时导出缓存」或「设置 > 清除全部数据」，一键永久删除本机所有扫描图片、导出文件、签名与数据库记录。'
      )
      this.bodyParagraph(
        '3. 撤回同意：您可随时在「设置 > 隐私 > 撤回隐私政策同意」中撤回授权；撤回后应用将退出，下次打开时会重新征求您的同意（撤回不会删除您已保存的本机文档）。'
      )

      this.sectionHeading('五、未成年人个人信息保护')
      this.bodyParagraph(
        '我们高度重视未成年人的个人信息保护。如您为未满 18 周岁的未成年人（尤其是未满 14 周岁的儿童），请在您的父母或其他监护人陪同、指导下仔细阅读本政策，并在征得监护人同意后再使用本应用。本应用不主动识别或收集未成年人身份信息，全部扫描与识别数据仅存本机；监护人可随时通过「设置 > 清除全部数据」或卸载应用彻底删除全部数据。'
      )

      this.sectionHeading('六、本政策如何更新')
      this.bodyParagraph(
        '当本应用功能或个人信息处理规则发生变更时，我们会适时修订本隐私政策，更新顶部「更新日期」「生效日期」及政策版本号。如变更涉及敏感个人信息或核心处理规则的重大调整，我们会在您下次启动应用时再次通过弹窗显著展示并重新征得您的明确同意。'
      )

      this.sectionHeading('七、联系我们')
      Text() {
        Span('如您对本隐私政策或个人信息保护有任何疑问、意见或投诉建议，请通过以下方式联系开发者：\n')
        Span('• 运营主体（个人开发者）：').fontWeight(FontWeight.Bold).fontColor($r('app.color.ink_primary'))
        Span(`${AppConstants.DEVELOPER_NAME}\n`)
        Span('• 联系邮箱：').fontWeight(FontWeight.Bold).fontColor($r('app.color.ink_primary'))
        Span(`${AppConstants.DEVELOPER_EMAIL}\n`)
        Span('• 问题与隐私反馈：').fontWeight(FontWeight.Bold).fontColor($r('app.color.ink_primary'))
        Span(`${AppConstants.DEVELOPER_ISSUES_URL}\n`)
        Span('我们将在收到您的反馈并核验情况后的 ')
        Span(AppConstants.PRIVACY_RESPONSE_DAYS).fontWeight(FontWeight.Bold).fontColor($r('app.color.ink_primary'))
        Span(' 予以回复和处理。')
      }
      .fontSize(this.compact ? 13 : 14)
      .lineHeight(this.compact ? 20 : 22)
      .fontColor($r('app.color.ink_secondary'))
      .width('100%')
    }
    .alignItems(HorizontalAlign.Start)
    .width('100%')
  }
}
