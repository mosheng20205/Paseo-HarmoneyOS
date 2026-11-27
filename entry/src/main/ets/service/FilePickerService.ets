import { common } from '@kit.AbilityKit';
import { picker } from '@kit.CoreFileKit';
import { photoAccessHelper } from '@kit.MediaLibraryKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { BusinessError } from '@kit.BasicServicesKit';

const DOMAIN = 0x0000;
const TAG = 'PaseoFilePicker';

export class FilePickerService {
  /**
   * 桥接 ArkWeb 的 onShowFileSelector，自动区分图库与通用文档选择器
   * 注意：无论用户是否取消选择，调用方都必须将返回的数组（哪怕为空数组）传给 handleFileList，
   * 否则 ArkWeb 的 <input type="file"> 后续点击将不再响应。
   */
  public static async pickFiles(
    context: common.UIAbilityContext,
    acceptTypes: Array<string>,
    allowMultiple: boolean
  ): Promise<Array<string>> {
    const isMediaOnly = FilePickerService.isMediaAccept(acceptTypes);
    const maxCount = allowMultiple ? 9 : 1;

    if (isMediaOnly) {
      return FilePickerService.pickFromGallery(maxCount);
    }
    return FilePickerService.pickDocuments(context, maxCount);
  }

  private static isMediaAccept(acceptTypes: Array<string>): boolean {
    if (!acceptTypes || acceptTypes.length === 0) {
      return false;
    }
    let hasMedia = false;
    for (let i = 0; i < acceptTypes.length; i++) {
      const t = acceptTypes[i].toLowerCase().trim();
      if (t.length === 0) {
        continue;
      }
      if (
        t.startsWith('image/') ||
        t.startsWith('video/') ||
        t === '.png' ||
        t === '.jpg' ||
        t === '.jpeg' ||
        t === '.webp' ||
        t === '.gif' ||
        t === '.mp4'
      ) {
        hasMedia = true;
      } else {
        // 包含非媒体文件类型时，回退到通用文档选择器（同时可访问图库和本地文件）
        return false;
      }
    }
    return hasMedia;
  }

  private static async pickFromGallery(maxCount: number): Promise<Array<string>> {
    try {
      const options = new photoAccessHelper.PhotoSelectOptions();
      options.MIMEType = photoAccessHelper.PhotoViewMIMETypes.IMAGE_VIDEO_TYPE;
      options.maxSelectNumber = maxCount;
      const photoPicker = new photoAccessHelper.PhotoViewPicker();
      const result = await photoPicker.select(options);
      return result.photoUris ? result.photoUris : [];
    } catch (e) {
      const err = e as BusinessError;
      hilog.warn(DOMAIN, TAG, 'PhotoViewPicker cancelled or failed: %{public}s', err.message);
      return [];
    }
  }

  private static async pickDocuments(
    context: common.UIAbilityContext,
    maxCount: number
  ): Promise<Array<string>> {
    try {
      const options = new picker.DocumentSelectOptions();
      options.maxSelectNumber = maxCount;
      const docPicker = new picker.DocumentViewPicker(context);
      const uris: Array<string> = await docPicker.select(options);
      return uris ? uris : [];
    } catch (e) {
      const err = e as BusinessError;
      hilog.warn(DOMAIN, TAG, 'DocumentViewPicker cancelled or failed: %{public}s', err.message);
      return [];
    }
  }
}
