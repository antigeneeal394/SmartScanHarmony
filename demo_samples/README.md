# SmartScanHarmony 演示数据与测试素材包

本目录提供与 **智扫扫描（SmartScan）** 配套的高清原始测试照片、真实导出的 PDF 样张以及 OCR Markdown 样例。全部人名、证号、发票号与企业名称均为虚构演示数据，不含任何真实个人敏感信息。

> 本目录位于仓库根目录，**不会打入 HAP 安装包**；App 内「一键加载演示数据」使用的是精简打包在 [`entry/src/main/resources/rawfile/demo/`](../entry/src/main/resources/rawfile/demo/) 中的 7 张扫描图（总计约 767 KB）。

---

## 文件清单与对应测试场景

| 文件名 | 类型 / 尺寸 | 适用测试功能 |
| --- | --- | --- |
| `01_tilted_contract_shadow.jpg` | JPG · 1440×1920 | **AI 边缘检测 + 透视拉直 + 去阴影增强**（木纹桌面 35° 斜拍 + 暖色台灯阴影） |
| `02_handwritten_exam_paper.jpg` | JPG · 1200×1697 | **试卷去手写**（含蓝色钢笔解答、铅笔草稿与红色批改分数/对勾） |
| `03_book_double_spread.jpg` | JPG · 1600×1120 | **书籍拆页 + 中缝去影 + 曲面展平**（对开两页 + 书脊棕灰折影） |
| `04_whiteboard_meeting.jpg` | JPG · 1600×1060 | **白板/PPT 增强**（反光灰底会议白板 + 红/蓝/绿/黑马克笔框图） |
| `05_sample_card_front.jpg` | JPG · 856×540 | **证件 1:1 合成（正面）**（虚构园区员工通行证，非真实身份证） |
| `06_sample_card_back.jpg` | JPG · 856×540 | **证件 1:1 合成（反面）**（配合正面测试 A4 1:1 排布与防盗水印） |
| `sample_contract_exported.pdf` | PDF 1.4 · 2 页 | 本项目 `PdfGenerator` 实测导出的多页 A4 合同（带页码与 `SMARTSCAN DEMO` 斜向水印） |
| `sample_invoice_exported.pdf` | PDF 1.4 · 1 页 | 本项目 `PdfGenerator` 实测导出的横向 A4 电子发票 |
| `sample_ocr_export.md` | Markdown | 本项目 `OcrFormatter` 导出的结构化 OCR 识别文本样例 |

---

## 使用方式

### 方式一：App 内一键加载（推荐，零配置）
1. 启动 App 并同意隐私政策后，在**首页空态**点击 **「加载演示文档」**，或在 **「设置 → 演示与测试数据 → 加载演示数据与示例文件」** 中点击加载；
2. 应用会自动导入 5 份分类演示文档（合同 2 页含真实 PDF、发票、去手写试卷、架构笔记、虚构证件拼版）及 1 个可复用手写电子签名；
3. 体验完毕后可随时在 **「设置 → 清除全部数据」** 一键清空。

### 方式二：推送高清原始素材到 HarmonyOS 真机 / 模拟器相册
在 DevEco Studio 终端或命令行执行（Windows / macOS / Linux 通用）：

```bash
# 将 6 张高清测试原图推送至设备公共图片目录，便于从 App「相册导入」直接实测离线算法
hdc file send demo_samples/01_tilted_contract_shadow.jpg /storage/media/100/local/files/Pictures/
hdc file send demo_samples/02_handwritten_exam_paper.jpg /storage/media/100/local/files/Pictures/
hdc file send demo_samples/03_book_double_spread.jpg /storage/media/100/local/files/Pictures/
hdc file send demo_samples/04_whiteboard_meeting.jpg /storage/media/100/local/files/Pictures/
hdc file send demo_samples/05_sample_card_front.jpg /storage/media/100/local/files/Pictures/
hdc file send demo_samples/06_sample_card_back.jpg /storage/media/100/local/files/Pictures/
```
