import { common } from '@kit.AbilityKit';
import { taskpool } from '@kit.ArkTS';
import { RouteName, StorageKey } from '../common/Constants';
import { Logger } from '../common/Logger';
import { AppMotion } from '../common/Motion';
import { UiFeedback } from '../common/UiFeedback';
import { computeDirBytesTask } from '../service/ConcurrentTasks';
import {
  AppSettings,
  FILTER_PRESETS,
  FilterPresetMeta,
  PdfPageSize,
  ScanFilterType,
  createDefaultSettings,
  formatFileSize,
  getFilterLabel
} from '../model/ScanModels';
import { DemoDataService, DemoLoadResult } from '../service/DemoDataService';
import { DocumentRepository } from '../service/DocumentRepository';
import { StorageService } from '../service/StorageService';

@Component
export struct SettingsPage {
  @Consume('pageStack') pageStack: NavPathStack;
  @StorageProp(StorageKey.TOP_INSET_VP) topInsetVp: number = 0;
  @StorageProp(StorageKey.BOTTOM_INSET_VP) bottomInsetVp: number = 0;
  @StorageProp(StorageKey.SETTINGS_VERSION) @Watch('loadSettings') settingsVersion: number = 0;
  @StorageProp(StorageKey.DOCS_VERSION) @Watch('refreshStorage') docsVersion: number = 0;
  @State settings: AppSettings = createDefaultSettings();
  @State scansBytes: number = 0;
  @State exportsBytes: number = 0;
  @State showWatermarkSheet: boolean = false;
  @State watermarkDraft: string = '';
  @State isLoadingDemo: boolean = false;

  aboutToAppear(): void {
    this.loadSettings();
    this.refreshStorage();
  }

  private loadSettings(): void {
    this.settings = DocumentRepository.getInstance().getSettings();
  }

  /** 目录遍历放到 TaskPool，避免设置页打开时主线程同步 I/O 卡顿。 */
  private async refreshStorage(): Promise<void> {
    try {
      const scans: Object = await taskpool.execute(computeDirBytesTask, StorageService.getScansDir());
      const exportsSize: Object = await taskpool.execute(computeDirBytesTask, StorageService.getExportsDir());
      this.scansBytes = scans as number;
      this.exportsBytes = exportsSize as number;
    } catch (err) {
      Logger.warn('SettingsPage', `refreshStorage failed: ${JSON.stringify(err)}`);
    }
  }

  private async handleLoadDemoData(): Promise<void> {
    if (this.isLoadingDemo) {
      return;
    }
    const context: common.UIAbilityContext | null = UiFeedback.getHostAbilityContext(this.getUIContext());
    if (context === null) {
      return;
    }
    this.isLoadingDemo = true;
    try {
      const res: DemoLoadResult = await DemoDataService.loadDemoData(context);
      await this.refreshStorage();
      if (res.addedDocs > 0) {
        UiFeedback.showToast(this.getUIContext(), `已加载 ${res.addedDocs} 份演示文档与示例 PDF`);
      } else {
        UiFeedback.showToast(this.getUIContext(), '演示文档已存在，可在首页直接体验');
      }
    } catch (err) {
      Logger.warn('SettingsPage', `handleLoadDemoData failed: ${JSON.stringify(err)}`);
      UiFeedback.showToast(this.getUIContext(), '演示数据加载失败，请重试');
    } finally {
      this.isLoadingDemo = false;
    }
  }

  private confirmClearAll(): void {
    UiFeedback.showConfirmDialog(
      this.getUIContext(),
      '清除全部数据',
      '将永久删除本机所有扫描文档、识别文字、手写签名与导出文件，且无法恢复。',
      '取消',
      '全部删除',
      true,
      async () => {
        await DocumentRepository.getInstance().clearAllDocuments();
        await this.refreshStorage();
        UiFeedback.showToast(this.getUIContext(), '已清除全部数据');
      }
    );
  }

  /** 撤回隐私同意：清除同意状态并退出应用，下次启动重新弹出隐私政策。 */
  private confirmWithdrawConsent(): void {
    UiFeedback.showConfirmDialog(
      this.getUIContext(),
      '撤回隐私政策同意',
      '撤回后将退出应用，下次打开需要重新阅读并同意《隐私政策》后才能继续使用。本机已保存的文档不会被删除。',
      '取消',
      '撤回并退出',
      true,
      async () => {
        const context: common.UIAbilityContext | null = UiFeedback.getHostAbilityContext(this.getUIContext());
        if (context === null) {
          return;
        }
        await DocumentRepository.getInstance().setPrivacyAgreed(context, false);
        context.terminateSelf().catch((err: Error) => {
          Logger.warn('SettingsPage', `terminateSelf failed: ${err.message}`);
        });
      }
    );
  }

  @Builder
  private linkRow(label: string, color: ResourceColor, onTap: () => void) {
    Row() {
      Text(label)
        .fontSize(15)
        .fontColor(color)
        .layoutWeight(1)
      SymbolGlyph($r('sys.symbol.chevron_right'))
        .fontSize(16)
        .fontColor([$r('app.color.ink_tertiary')])
    }
    .width('100%')
    .constraintSize({ minHeight: 52 })
    .padding({ left: 14, right: 14, top: 12, bottom: 12 })
    .clickEffect(AppMotion.CLICK_CARD)
    .accessibilityText(label)
    .onClick(() => {
      onTap();
    })
  }

  private async save(next: AppSettings): Promise<void> {
    this.settings = next;
    await DocumentRepository.getInstance().updateSettings(next);
  }

  private cyclePageSize(): void {
    const next: AppSettings = DocumentRepository.getInstance().getSettings();
    if (next.pageSize === PdfPageSize.A4) {
      next.pageSize = PdfPageSize.LETTER;
    } else if (next.pageSize === PdfPageSize.LETTER) {
      next.pageSize = PdfPageSize.FIT_IMAGE;
    } else {
      next.pageSize = PdfPageSize.A4;
    }
    this.save(next);
  }

  private getPageSizeLabel(size: PdfPageSize): string {
    if (size === PdfPageSize.LETTER) {
      return 'Letter';
    }
    if (size === PdfPageSize.FIT_IMAGE) {
      return '自适应原图';
    }
    return 'A4 标准';
  }

  private cycleQuality(): void {
    const next: AppSettings = DocumentRepository.getInstance().getSettings();
    if (next.jpegQuality >= 92) {
      next.jpegQuality = 78;
    } else if (next.jpegQuality >= 84) {
      next.jpegQuality = 95;
    } else {
      next.jpegQuality = 88;
    }
    this.save(next);
  }

  @Builder
  private sectionTitle(text: string) {
    Text(text)
      .fontSize(13)
      .fontWeight(FontWeight.Medium)
      .fontColor($r('app.color.ink_tertiary'))
      .width('100%')
      .padding({ left: 4, top: 8, bottom: 2 })
  }

  @Builder
  private settingRow(title: string, desc: string, valueText: string, onTap: () => void) {
    Row() {
      Column({ space: 2 }) {
        Text(title)
          .fontSize(15)
          .fontColor($r('app.color.ink_primary'))
        if (desc.length > 0) {
          Text(desc)
            .fontSize(12)
            .fontColor($r('app.color.ink_tertiary'))
        }
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)

      Text(valueText)
        .fontSize(13)
        .fontColor($r('app.color.brand_primary'))
        .margin({ right: 6 })
      SymbolGlyph($r('sys.symbol.chevron_right'))
        .fontSize(16)
        .fontColor([$r('app.color.ink_tertiary')])
    }
    .width('100%')
    .constraintSize({ minHeight: 52 })
    .padding({ left: 14, right: 14, top: 13, bottom: 13 })
    .clickEffect(AppMotion.CLICK_CARD)
    .onClick(() => {
      onTap();
    })
  }

  @Builder
  private watermarkSheetBuilder() {
    Column({ space: 14 }) {
      Text('设置 PDF 默认水印')
        .fontSize(17)
        .fontWeight(FontWeight.Bold)
        .fontColor($r('app.color.ink_primary'))
        .width('100%')
      Text('为兼容标准 PDF 内置 Helvetica 字体，导出 PDF 时仅对英文/数字 ASCII 水印执行文字叠加，留空表示不添加。')
        .fontSize(12)
        .fontColor($r('app.color.ink_secondary'))
        .lineHeight(18)
        .width('100%')

      TextInput({ text: this.watermarkDraft, placeholder: '例如：CONFIDENTIAL 或 FOR COPY ONLY' })
        .height(46)
        .borderRadius(12)
        .backgroundColor($r('app.color.surface_input'))
        .onChange((val: string) => {
          this.watermarkDraft = val;
        })

      Row({ space: 12 }) {
        Button('清除水印')
          .layoutWeight(1)
          .height(44)
          .fontColor($r('app.color.ink_primary'))
          .backgroundColor($r('app.color.surface_card'))
          .borderRadius(22)
          .clickEffect(AppMotion.CLICK_BTN)
          .onClick(() => {
            const next = DocumentRepository.getInstance().getSettings();
            next.watermarkText = '';
            this.save(next);
            this.showWatermarkSheet = false;
          })

        Button('保存')
          .layoutWeight(1)
          .height(44)
          .fontColor(Color.White)
          .backgroundColor($r('app.color.brand_primary'))
          .borderRadius(22)
          .clickEffect(AppMotion.CLICK_BTN)
          .onClick(() => {
            const next = DocumentRepository.getInstance().getSettings();
            next.watermarkText = this.watermarkDraft.trim();
            this.save(next);
            this.showWatermarkSheet = false;
            UiFeedback.showToast(this.getUIContext(), '水印设置已保存');
          })
      }
      .width('100%')
    }
    .width('100%')
    .padding({ left: 20, right: 20, top: 12, bottom: Math.max(24, this.bottomInsetVp + 16) })
  }

  build() {
    Scroll() {
      Column({ space: 12 }) {
        Text('设置与偏好')
          .fontSize(24)
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.ink_primary'))
          .width('100%')
          .padding({ top: Math.max(12, this.topInsetVp + 8), bottom: 4 })

        this.sectionTitle('扫描默认参数')
        Column() {
          // Default filter chip selector
          Column({ space: 8 }) {
            Row() {
              Text('默认增强滤镜')
                .fontSize(15)
                .fontColor($r('app.color.ink_primary'))
              Blank()
              Text(getFilterLabel(this.settings.defaultFilter))
                .fontSize(13)
                .fontColor($r('app.color.brand_primary'))
            }
            .width('100%')

            Scroll() {
              Row({ space: 8 }) {
                ForEach(FILTER_PRESETS, (p: FilterPresetMeta) => {
                  Text(p.label)
                    .fontSize(12)
                    .fontColor(this.settings.defaultFilter === p.id ? Color.White : $r('app.color.ink_secondary'))
                    .padding({ left: 12, right: 12, top: 8, bottom: 8 })
                    .constraintSize({ minHeight: 40 })
                    .textAlign(TextAlign.Center)
                    .borderRadius(14)
                    .backgroundColor(
                      this.settings.defaultFilter === p.id
                        ? $r('app.color.brand_primary')
                        : $r('app.color.surface_input')
                    )
                    .animation({ duration: 160, curve: Curve.EaseOut })
                    .clickEffect(AppMotion.CLICK_CHIP)
                    .onClick(() => {
                      const next = DocumentRepository.getInstance().getSettings();
                      next.defaultFilter = p.id as ScanFilterType;
                      this.save(next);
                    })
                }, (p: FilterPresetMeta) => p.id)
              }
            }
            .scrollable(ScrollDirection.Horizontal)
            .scrollBar(BarState.Off)
            .width('100%')
          }
          .padding(14)

          Divider().color($r('app.color.border_subtle')).margin({ left: 14, right: 14 })

          Row() {
            Column({ space: 2 }) {
              Text('自动边缘检测与裁剪')
                .fontSize(15)
                .fontColor($r('app.color.ink_primary'))
              Text('导入图片后自动识别纸张四角')
                .fontSize(12)
                .fontColor($r('app.color.ink_tertiary'))
            }
            .alignItems(HorizontalAlign.Start)
            .layoutWeight(1)

            Toggle({ type: ToggleType.Switch, isOn: this.settings.autoCrop })
              .selectedColor($r('app.color.brand_primary'))
              .onChange((isOn: boolean) => {
                const next = DocumentRepository.getInstance().getSettings();
                next.autoCrop = isOn;
                this.save(next);
              })
          }
          .width('100%')
          .padding(14)
        }
        .width('100%')
        .borderRadius(16)
        .backgroundColor($r('app.color.surface_card'))
        .border({ width: 0.6, color: $r('app.color.border_subtle') })

        this.sectionTitle('PDF 导出设置')
        Column() {
          this.settingRow(
            '默认纸张尺寸',
            'A4 横竖向会自动跟随扫描图方向',
            this.getPageSizeLabel(this.settings.pageSize),
            () => {
              this.cyclePageSize();
            }
          )
          Divider().color($r('app.color.border_subtle')).margin({ left: 14, right: 14 })

          this.settingRow(
            '扫描图像压缩质量',
            '高质量适合打印，均衡质量体积更小',
            `${this.settings.jpegQuality}%`,
            () => {
              this.cycleQuality();
            }
          )
          Divider().color($r('app.color.border_subtle')).margin({ left: 14, right: 14 })

          this.settingRow(
            'PDF 水印文字',
            '导出 PDF 时在每页斜向叠加半透明文字',
            this.settings.watermarkText.length > 0 ? this.settings.watermarkText : '未设置',
            () => {
              this.watermarkDraft = this.settings.watermarkText;
              this.showWatermarkSheet = true;
            }
          )
          Divider().color($r('app.color.border_subtle')).margin({ left: 14, right: 14 })

          Row() {
            Text('导出时显示页码（如 1 / 3）')
              .fontSize(15)
              .fontColor($r('app.color.ink_primary'))
              .layoutWeight(1)
            Toggle({ type: ToggleType.Switch, isOn: this.settings.includePageNumbers })
              .selectedColor($r('app.color.brand_primary'))
              .onChange((isOn: boolean) => {
                const next = DocumentRepository.getInstance().getSettings();
                next.includePageNumbers = isOn;
                this.save(next);
              })
          }
          .width('100%')
          .padding(14)
        }
        .width('100%')
        .borderRadius(16)
        .backgroundColor($r('app.color.surface_card'))
        .border({ width: 0.6, color: $r('app.color.border_subtle') })

        this.sectionTitle('存储空间与演示数据')
        Column() {
          Row() {
            Column({ space: 2 }) {
              Text('已保存扫描件')
                .fontSize(15)
                .fontColor($r('app.color.ink_primary'))
              Text(`导出缓存：${formatFileSize(this.exportsBytes)}`)
                .fontSize(12)
                .fontColor($r('app.color.ink_tertiary'))
            }
            .alignItems(HorizontalAlign.Start)
            .layoutWeight(1)

            Text(formatFileSize(this.scansBytes))
              .fontSize(14)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.ink_secondary'))
          }
          .width('100%')
          .padding(14)

          Divider().color($r('app.color.border_subtle')).margin({ left: 14, right: 14 })

          this.settingRow(
            '加载演示数据与示例文件',
            '导入 5 份分类示例扫描件、多页 PDF 与示范签名',
            this.isLoadingDemo ? '加载中...' : '一键加载',
            () => {
              this.handleLoadDemoData();
            }
          )

          Divider().color($r('app.color.border_subtle')).margin({ left: 14, right: 14 })

          Row() {
            Text('清理 PDF 临时导出缓存')
              .fontSize(15)
              .fontColor($r('app.color.danger'))
              .layoutWeight(1)
            Text('清理')
              .fontSize(13)
              .fontColor($r('app.color.danger'))
          }
          .width('100%')
          .constraintSize({ minHeight: 52 })
          .padding(14)
          .clickEffect(AppMotion.CLICK_CARD)
          .onClick(async () => {
            const freed: number = await StorageService.clearExportsCacheAsync();
            await this.refreshStorage();
            UiFeedback.showToast(this.getUIContext(), `已清理 ${formatFileSize(freed)} 缓存`);
          })

          Divider().color($r('app.color.border_subtle')).margin({ left: 14, right: 14 })

          this.linkRow('清除全部数据', $r('app.color.danger'), () => {
            this.confirmClearAll();
          })
        }
        .width('100%')
        .borderRadius(16)
        .backgroundColor($r('app.color.surface_card'))
        .border({ width: 0.6, color: $r('app.color.border_subtle') })

        this.sectionTitle('隐私')
        Column() {
          this.linkRow('隐私政策', $r('app.color.ink_primary'), () => {
            this.pageStack.pushPathByName(RouteName.PRIVACY_POLICY, '');
          })
          Divider().color($r('app.color.border_subtle')).margin({ left: 14, right: 14 })
          this.linkRow('撤回隐私政策同意', $r('app.color.ink_primary'), () => {
            this.confirmWithdrawConsent();
          })
        }
        .width('100%')
        .borderRadius(16)
        .backgroundColor($r('app.color.surface_card'))
        .border({ width: 0.6, color: $r('app.color.border_subtle') })

        this.sectionTitle('关于')
        Column({ space: 6 }) {
          Row() {
            Text('智扫扫描 SmartScan').fontSize(15).fontWeight(FontWeight.Bold).fontColor($r('app.color.ink_primary'))
            Blank()
            Text('v1.0.0').fontSize(13).fontColor($r('app.color.ink_tertiary'))
          }.width('100%')
          Text('适配 HarmonyOS 5.0+（API 12）Stage 模型 · 全部扫描与 OCR 均在本地端侧完成，零数据上传，保护隐私安全。')
            .fontSize(12)
            .fontColor($r('app.color.ink_secondary'))
            .lineHeight(18)
            .width('100%')
        }
        .width('100%')
        .padding(14)
        .borderRadius(16)
        .backgroundColor($r('app.color.surface_card'))
        .border({ width: 0.6, color: $r('app.color.border_subtle') })
      }
      .width('100%')
      .constraintSize({ maxWidth: 840 })
      .padding({ left: 16, right: 16, bottom: 28 })
    }
    .width('100%')
    .height('100%')
    .scrollBar(BarState.Off)
    .backgroundColor($r('app.color.surface_page'))
    .bindSheet($$this.showWatermarkSheet, this.watermarkSheetBuilder(), {
      detents: [SheetSize.FIT_CONTENT],
      dragBar: true,
      backgroundColor: $r('app.color.surface_page')
    })
  }
}
