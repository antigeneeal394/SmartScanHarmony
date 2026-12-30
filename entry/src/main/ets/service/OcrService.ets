import { textRecognition } from '@kit.CoreVisionKit';
import { image } from '@kit.ImageKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { Logger } from '../common/Logger';
import { OcrFormatter } from '../core/OcrFormatter';
import { ImageIOService } from './ImageIOService';

export interface OcrRecognizeOutput {
  success: boolean;
  rawText: string;
  formattedText: string;
  blockCount: number;
  errorMessage: string;
}

const OCR_SYSCAP: string = 'SystemCapability.AI.OCR.TextRecognition';

/**
 * Offline on-device OCR service backed by HarmonyOS 5.0+ @kit.CoreVisionKit textRecognition.
 * Supports Simplified/Traditional Chinese, English, Japanese, and Korean.
 */
export class OcrService {
  private static initialized: boolean = false;

  public static isSupported(): boolean {
    try {
      return canIUse(OCR_SYSCAP);
    } catch (err) {
      Logger.warn('OcrService', `canIUse OCR failed: ${JSON.stringify(err)}`);
      return false;
    }
  }

  public static async ensureInit(): Promise<boolean> {
    if (!OcrService.isSupported()) {
      return false;
    }
    if (OcrService.initialized) {
      return true;
    }
    try {
      const ready: boolean = await textRecognition.init();
      OcrService.initialized = ready;
      return ready;
    } catch (err) {
      const be: BusinessError = err as BusinessError;
      Logger.warn('OcrService', `textRecognition.init failed: code=${be.code}, msg=${be.message}`);
      return false;
    }
  }

  public static async recognizeImageFile(filePath: string): Promise<OcrRecognizeOutput> {
    let pixelMap: image.PixelMap | null = null;
    try {
      const ready: boolean = await OcrService.ensureInit();
      if (!ready) {
        return {
          success: false,
          rawText: '',
          formattedText: '',
          blockCount: 0,
          errorMessage: '当前设备暂不支持离线 OCR 模型（请在搭载 HarmonyOS 5.0+ 的真机上体验）'
        };
      }

      // 离线自适应前置增强（最高 2048px，遇到暗光/低对比/阴影自动去阴影并微锐化，提升小字识别率）
      pixelMap = await ImageIOService.decodeAndPrepareOcrPixelMap(filePath);
      const visionInfo: textRecognition.VisionInfo = {
        pixelMap: pixelMap
      };
      const config: textRecognition.TextRecognitionConfiguration = {
        isDirectionDetectionSupported: true
      };

      const result: textRecognition.TextRecognitionResult =
        await textRecognition.recognizeText(visionInfo, config);
      const rawText: string = result.value ? result.value : '';
      const formattedText: string = OcrFormatter.cleanAndFormat(rawText);
      const blockCount: number = result.blocks ? result.blocks.length : 0;

      return {
        success: true,
        rawText: rawText,
        formattedText: formattedText,
        blockCount: blockCount,
        errorMessage: ''
      };
    } catch (err) {
      const be: BusinessError = err as BusinessError;
      Logger.error('OcrService', `recognizeImageFile error: code=${be.code}, msg=${be.message}`);
      return {
        success: false,
        rawText: '',
        formattedText: '',
        blockCount: 0,
        errorMessage: `文字识别失败（错误码 ${be.code}）：${be.message || '请确认图片清晰并重试'}`
      };
    } finally {
      if (pixelMap !== null) {
        try {
          await pixelMap.release();
        } catch (e) {
          Logger.warn('OcrService', `pixelMap release failed: ${JSON.stringify(e)}`);
        }
      }
    }
  }

  public static releaseEngine(): void {
    if (!OcrService.initialized || !OcrService.isSupported()) {
      OcrService.initialized = false;
      return;
    }
    OcrService.initialized = false;
    try {
      textRecognition.release().catch((err: Error) => {
        Logger.warn('OcrService', `releaseEngine async failed: ${err.message}`);
      });
    } catch (err) {
      Logger.warn('OcrService', `releaseEngine failed: ${JSON.stringify(err)}`);
    }
  }
}
