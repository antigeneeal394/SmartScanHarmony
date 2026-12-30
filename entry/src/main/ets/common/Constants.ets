export class StorageKey {
  public static readonly TOP_INSET_VP: string = 'topInsetVp';
  public static readonly BOTTOM_INSET_VP: string = 'bottomInsetVp';
  public static readonly LEFT_INSET_VP: string = 'leftInsetVp';
  public static readonly RIGHT_INSET_VP: string = 'rightInsetVp';
  public static readonly WINDOW_WIDTH_VP: string = 'windowWidthVp';
  public static readonly WINDOW_HEIGHT_VP: string = 'windowHeightVp';
  public static readonly DOCS_VERSION: string = 'docsVersion';
  public static readonly SETTINGS_VERSION: string = 'settingsVersion';
}

export class RouteName {
  public static readonly SMART_SCAN: string = 'SmartScanPage';
  public static readonly CROP_ENHANCE: string = 'CropEnhancePage';
  public static readonly DOCUMENT_DETAIL: string = 'DocumentDetailPage';
  public static readonly OCR_RESULT: string = 'OcrResultPage';
  public static readonly ID_CARD_SCAN: string = 'IdCardScanPage';
  public static readonly PDF_PREVIEW: string = 'PdfPreviewPage';
  public static readonly PRIVACY_POLICY: string = 'PrivacyPolicyPage';
  public static readonly PAGE_ANNOTATE: string = 'PageAnnotatePage';
  public static readonly BOOK_SPLIT: string = 'BookSplitPage';
}

export class FolderId {
  public static readonly ALL: string = 'all';
  public static readonly DEFAULT: string = 'default';
  public static readonly CONTRACTS: string = 'contracts';
  public static readonly INVOICES: string = 'invoices';
  public static readonly ID_CARDS: string = 'id_cards';
  public static readonly NOTES: string = 'notes';
}

export class AppConstants {
  public static readonly PREFS_NAME: string = 'smartscan_store_v1';
  public static readonly PREF_KEY_DOCUMENTS: string = 'documents_json';
  public static readonly PREF_KEY_FOLDERS: string = 'folders_json';
  public static readonly PREF_KEY_SETTINGS: string = 'settings_json';
  public static readonly PREF_KEY_PRIVACY_VERSION: string = 'privacy_agreed_version';
  public static readonly PREF_KEY_SIGNATURES: string = 'saved_signatures_json';
  /** 隐私政策版本号：政策内容更新时 +1，已同意旧版本的用户会被重新询问。 */
  public static readonly PRIVACY_POLICY_VERSION: number = 3; // v3：个人开发者上架合规版（含敏感信息显著提示、剪贴板/系统备份、未成年人保护）
  public static readonly PRIVACY_UPDATED_DATE: string = '2026年12月30日';
  public static readonly PRIVACY_EFFECTIVE_DATE: string = '2026年12月30日';
  /** 个人开发者主体名称（已同步 GitHub 账号；华为上架时若需与实名一致可直接替换为真实姓名）。 */
  public static readonly DEVELOPER_NAME: string = 'antigeneeal394';
  /** 个人开发者联系邮箱（已同步 GitHub 账号邮箱；如需接收外部邮件可替换为个人常用邮箱）。 */
  public static readonly DEVELOPER_EMAIL: string = '368874013+antigeneeal394@users.noreply.github.com';
  /** 开源项目问题与隐私反馈通道。 */
  public static readonly DEVELOPER_ISSUES_URL: string = 'https://github.com/antigeneeal394/SmartScanHarmony/issues';
  public static readonly PRIVACY_RESPONSE_DAYS: string = '15 个工作日内';
  public static readonly MAX_PROCESSING_SIDE: number = 1800;
  public static readonly THUMBNAIL_MAX_SIDE: number = 480;
  public static readonly DEFAULT_JPEG_QUALITY: number = 88;
  public static readonly A4_WIDTH_PT: number = 595.28;
  public static readonly A4_HEIGHT_PT: number = 841.89;
  public static readonly LETTER_WIDTH_PT: number = 612.0;
  public static readonly LETTER_HEIGHT_PT: number = 792.0;
  public static readonly SCANS_DIR: string = 'scans';
  public static readonly EXPORTS_DIR: string = 'exports';
  public static readonly COMPACT_WIDTH_VP: number = 340;
  public static readonly WIDE_BREAKPOINT_VP: number = 600;
  public static readonly LARGE_BREAKPOINT_VP: number = 840;
  public static readonly COMPACT_HEIGHT_VP: number = 500;
  public static readonly MAX_BATCH_IMPORT: number = 12;
  public static readonly MAX_SAVED_SIGNATURES: number = 5;
}
