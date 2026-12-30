import { common } from '@kit.AbilityKit';
import { AppConstants, FolderId } from '../common/Constants';
import { Logger } from '../common/Logger';
import { PdfBuildOptions, PdfGenerator, PdfImageInput } from '../core/PdfGenerator';
import {
  PdfPageSize,
  SavedSignature,
  ScanDocument,
  ScanFilterType,
  ScanPage,
  SignatureStroke,
  createDefaultCorners,
  createDefaultTune,
  generateId
} from '../model/ScanModels';
import { DocumentRepository } from './DocumentRepository';
import { StorageService } from './StorageService';

export interface DemoLoadResult {
  addedDocs: number;
  skippedDocs: number;
  addedSignatures: number;
  generatedPdf: boolean;
}

interface DemoPageSpec {
  rawOriginal: string;
  rawProcessed: string;
  width: number;
  height: number;
  filter: ScanFilterType;
  ocrText: string;
}

interface DemoDocSpec {
  title: string;
  folderId: string;
  starred: boolean;
  buildSamplePdf: boolean;
  pages: DemoPageSpec[];
}

const TAG: string = 'DemoDataService';

/**
 * 演示数据与示例文件加载服务（全部为 100% 虚构样本，仅用户主动点击时从 rawfile/demo/ 写入本机沙箱）。
 *
 * 包含：
 * 1. 房屋租赁合同（2 页、标星、带真实 OCR 与预生成多页 PDF 1.4 样张）→ 合同协议；
 * 2. 电子普通发票（1 页、带税号/金额 OCR）→ 票据发票；
 * 3. 高等数学随堂测验卷（原图含蓝红手写笔迹 + 增强图为去手写效果，支持重裁剪实测）→ 笔记书籍；
 * 4. HarmonyOS 5.0 架构笔记（1 页、带完整技术要点 OCR）→ 笔记书籍；
 * 5. 示例工作证 1:1 拼版（虚构员工通行证，非真实身份证，含防盗斜水印）→ 证件资料；
 * 6. 1 个可复用示范手写签名（纯矢量笔画），方便直接体验「签字涂抹」。
 */
export class DemoDataService {
  private static readonly DEMO_SPECS: DemoDocSpec[] = [
    {
      title: '房屋租赁合同（演示）',
      folderId: FolderId.CONTRACTS,
      starred: true,
      buildSamplePdf: true,
      pages: [
        {
          rawOriginal: 'demo/demo_contract_p1.jpg',
          rawProcessed: 'demo/demo_contract_p1.jpg',
          width: 960,
          height: 1358,
          filter: ScanFilterType.ENHANCED,
          ocrText:
            '合同编号：SS-2026-0816\n房屋租赁合同（演示样本）\n甲方（出租方）：星海商业管理有限公司（示例主体）\n乙方（承租方）：林晓明（演示样本，非真实身份）\n联系电话：138-0013-8000    签约日期：2026年12月20日\n租赁房屋地址：示例市高新区云创科技园 B 座 12 层 1208 室\n第一条 租赁期限与用途\n1.1 本合同租赁期限共计 12 个月，自 2027年01月01日 起至 2027年12月31日 止。\n第二条 租金标准与支付方式\n2.1 月租金为人民币 ¥6,800.00 元，物业管理费 ¥420.00 元/月，押金 ¥6,800.00 元，按季度预付。'
        },
        {
          rawOriginal: 'demo/demo_contract_p2.jpg',
          rawProcessed: 'demo/demo_contract_p2.jpg',
          width: 960,
          height: 1358,
          filter: ScanFilterType.ENHANCED,
          ocrText:
            '第四条 违约责任与提前解约\n4.1 任意一方如需提前解除本合同，应至少提前 30 日以书面形式通知对方。\n第五条 保密条款与争议解决\n5.3 本合同一式两份，甲乙双方各执一份，自双方签字或盖章之日起生效。\n甲方（盖章）：星海商业管理有限公司（合同专用章）\n乙方（签字）：林晓明    日期：2026年12月20日'
        }
      ]
    },
    {
      title: '电子普通发票（演示）',
      folderId: FolderId.INVOICES,
      starred: false,
      buildSamplePdf: false,
      pages: [
        {
          rawOriginal: 'demo/demo_invoice_p1.jpg',
          rawProcessed: 'demo/demo_invoice_p1.jpg',
          width: 1280,
          height: 820,
          filter: ScanFilterType.ENHANCED,
          ocrText:
            '电子发票（普通发票 · 演示样本）\n发票号码：26312000000099881234    开票日期：2026年12月22日\n购买方：云创智扫软件工作室（示例）\n销售方：蓝鲸办公设备科技股份有限公司（示例）\n项目明细：高白度 A4 复印纸 4箱 ¥500.00；便携高速扫描底座 1套 ¥680.00；年度云端存储扩容 ¥320.00\n价税合计（大写）：壹仟陆佰柒拾贰元陆角整（小写）¥1,672.60\n报销单号：EXP-20261222-042    经办人：林晓明'
        }
      ]
    },
    {
      title: '高等数学随堂测验卷（演示）',
      folderId: FolderId.NOTES,
      starred: false,
      buildSamplePdf: false,
      pages: [
        {
          rawOriginal: 'demo/demo_exam_raw.jpg',
          rawProcessed: 'demo/demo_exam_clean.jpg',
          width: 960,
          height: 1358,
          filter: ScanFilterType.REMOVE_HANDWRITING,
          ocrText:
            '高等数学随堂测验卷（演示样本）\n一、选择题（每题 15 分，共 30 分）\n1. 当 x → 0 时，函数 f(x) = sin(3x) / x 的极限值为（ ）。\n2. 设函数 y = e^(2x) + x^3，则其一阶导数 y\' 等于（ ）。\n二、计算题（每题 35 分，共 70 分）\n3. 计算定积分：∫[0 → 1] (3x^2 + 2x + 1) dx。\n4. 求曲线 y = x^2 - 4x + 5 在点 (3, 2) 处的切线方程与法线方程。'
        }
      ]
    },
    {
      title: 'HarmonyOS 5.0 架构笔记（演示）',
      folderId: FolderId.NOTES,
      starred: true,
      buildSamplePdf: false,
      pages: [
        {
          rawOriginal: 'demo/demo_note_p1.jpg',
          rawProcessed: 'demo/demo_note_p1.jpg',
          width: 960,
          height: 1358,
          filter: ScanFilterType.DE_SHADOW,
          ocrText:
            'HarmonyOS 5.0 架构与端侧扫描笔记\n日期：2026-12-26 · 标签：#Stage模型 #TaskPool #离线CV\n1. Stage 模型与零权限安全控件：DocumentScanner + PhotoViewPicker + DocumentViewPicker，RDB SecurityLevel.S3。\n2. 端侧离线 CV 管线：RANSAC 边缘检测、张正友 3D 纵横比恢复、二维形态学 RGB 去阴影。\n3. 性能与分享：TaskPool 异步并发、两阶段预览缓存 < 15ms、Share Kit 碰一碰离线直连。'
        }
      ]
    },
    {
      title: '示例工作证 1:1 拼版（演示）',
      folderId: FolderId.ID_CARDS,
      starred: false,
      buildSamplePdf: false,
      pages: [
        {
          rawOriginal: 'demo/demo_id_sheet.jpg',
          rawProcessed: 'demo/demo_id_sheet.jpg',
          width: 960,
          height: 1358,
          filter: ScanFilterType.ORIGINAL,
          ocrText:
            '云创科技园 · 员工通行证（示例卡片）\n姓名：林晓明（虚构演示）\n部门：鸿蒙应用研发部\n工号：DEMO-2026-0001\n有效期：2026.01.01 - 2029.12.31\n水印提示：仅作演示样本 · 复印无效'
        }
      ]
    }
  ];

  /**
   * 幂等加载演示文档、真实 PDF 样张与示范手写签名。
   * 已存在同名演示文档时自动跳过，避免重复灌入。
   */
  public static async loadDemoData(context: common.UIAbilityContext): Promise<DemoLoadResult> {
    const repo: DocumentRepository = DocumentRepository.getInstance();
    const existingDocs: ScanDocument[] = repo.getAllDocuments();
    const existingTitles: Set<string> = new Set<string>();
    for (let i = 0; i < existingDocs.length; i++) {
      existingTitles.add(existingDocs[i].title);
    }

    let addedDocs: number = 0;
    let skippedDocs: number = 0;
    let generatedPdf: boolean = false;
    const now: number = Date.now();

    // 逆序创建，确保「房屋租赁合同（演示）」排在列表最前
    for (let i = DemoDataService.DEMO_SPECS.length - 1; i >= 0; i--) {
      const spec: DemoDocSpec = DemoDataService.DEMO_SPECS[i];
      if (existingTitles.has(spec.title)) {
        skippedDocs++;
        continue;
      }

      const pages: ScanPage[] = [];
      const pdfInputs: PdfImageInput[] = [];
      for (let p = 0; p < spec.pages.length; p++) {
        const ps: DemoPageSpec = spec.pages[p];
        const origBytes: Uint8Array = await DemoDataService.readRawBytes(context, ps.rawOriginal);
        const origPath: string = StorageService.buildScanFilePath(`${generateId('demo_orig')}.jpg`);
        await StorageService.writeBytesAsync(origPath, origBytes);

        let procPath: string = origPath;
        let procBytes: Uint8Array = origBytes;
        if (ps.rawProcessed !== ps.rawOriginal) {
          procBytes = await DemoDataService.readRawBytes(context, ps.rawProcessed);
          procPath = StorageService.buildScanFilePath(`${generateId('demo_proc')}.jpg`);
          await StorageService.writeBytesAsync(procPath, procBytes);
        }

        if (spec.buildSamplePdf) {
          pdfInputs.push({ jpegBytes: procBytes, width: ps.width, height: ps.height });
        }

        pages.push({
          id: generateId('pg'),
          originalPath: origPath,
          processedPath: procPath,
          width: ps.width,
          height: ps.height,
          rotation: 0,
          filter: ps.filter,
          corners: createDefaultCorners(),
          ocrText: ps.ocrText,
          createdAt: now - i * 60000 + p * 1000,
          tune: createDefaultTune()
        });
      }

      const created: ScanDocument = await repo.createDocument(spec.title, pages, spec.folderId);
      if (spec.starred) {
        await repo.toggleStar(created.id);
      }
      if (spec.buildSamplePdf && pdfInputs.length > 0) {
        try {
          const pdfOpts: PdfBuildOptions = {
            title: spec.title,
            pageSize: PdfPageSize.A4,
            includePageNumbers: true,
            watermarkText: 'SMARTSCAN DEMO',
            author: AppConstants.DEVELOPER_NAME
          };
          const pdfBytes: Uint8Array = PdfGenerator.buildPdf(pdfInputs, pdfOpts);
          const pdfPath: string = StorageService.buildExportFilePath(`${generateId('demo_pdf')}.pdf`);
          await StorageService.writeBytesAsync(pdfPath, pdfBytes);
          await repo.setDocumentPdfPath(created.id, pdfPath);
          generatedPdf = true;
        } catch (err) {
          Logger.warn(TAG, `build demo pdf failed: ${JSON.stringify(err)}`);
        }
      }
      addedDocs++;
    }

    let addedSignatures: number = 0;
    if (repo.getSignatures().length === 0) {
      await repo.addSignature(DemoDataService.createDemoSignature(now));
      addedSignatures = 1;
    }

    Logger.info(TAG, `loadDemoData done: added=${addedDocs}, skipped=${skippedDocs}, sig=${addedSignatures}`);
    return {
      addedDocs: addedDocs,
      skippedDocs: skippedDocs,
      addedSignatures: addedSignatures,
      generatedPdf: generatedPdf
    };
  }

  private static async readRawBytes(context: common.UIAbilityContext, rawPath: string): Promise<Uint8Array> {
    try {
      const data: Uint8Array = await context.resourceManager.getRawFileContent(rawPath);
      return data;
    } catch (err) {
      Logger.error(TAG, `readRawBytes failed for ${rawPath}: ${JSON.stringify(err)}`);
      throw new Error(`无法读取演示素材: ${rawPath}`);
    }
  }

  /** 生成 1 份简洁自然的示范矢量手写签名笔画（纯虚构示范，可随时删除）。 */
  private static createDemoSignature(timestamp: number): SavedSignature {
    const strokes: SignatureStroke[] = [
      // 首笔起锋
      {
        points: [
          { x: 0.08, y: 0.56 }, { x: 0.16, y: 0.34 }, { x: 0.23, y: 0.62 },
          { x: 0.30, y: 0.28 }, { x: 0.35, y: 0.72 }
        ]
      },
      // 中段连笔
      {
        points: [
          { x: 0.39, y: 0.48 }, { x: 0.48, y: 0.36 }, { x: 0.56, y: 0.60 },
          { x: 0.64, y: 0.34 }, { x: 0.72, y: 0.56 }, { x: 0.80, y: 0.42 },
          { x: 0.90, y: 0.46 }
        ]
      },
      // 落笔轻挑下划线
      {
        points: [
          { x: 0.14, y: 0.80 }, { x: 0.46, y: 0.74 }, { x: 0.86, y: 0.78 }
        ]
      }
    ];
    return {
      id: generateId('sig'),
      name: '示范签名（林晓明）',
      inkHex: '#1A3A7E',
      aspectRatio: 2.6,
      strokes: strokes,
      createdAt: timestamp
    };
  }
}
