import { common } from '@kit.AbilityKit';
import { fileIo, picker } from '@kit.CoreFileKit';
import { photoAccessHelper } from '@kit.MediaLibraryKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { encodeBase64 } from '../crypto/NoiseCrypto';
import { guessMimeType, PendingComposerAttachment } from '../model/PaseoModels';

const DOMAIN = 0x0000;
const TAG = 'PaseoFilePicker';
const MAX_ATTACHMENT_BYTES = 16 * 1024 * 1024;

export class FilePickerService {
  /**
   * 桥接 ArkWeb 的 onShowFileSelector，自动区分图库与通用文档选择器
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

  /**
   * 原生对话页：从相册选择图片并读取字节与 Base64
   */
  public static async pickImagesAsAttachments(maxCount: number = 4): Promise<Array<PendingComposerAttachment>> {
    const uris = await FilePickerService.pickImageUris(maxCount);
    const results: Array<PendingComposerAttachment> = [];
    for (let i = 0; i < uris.length; i++) {
      const att = FilePickerService.readUriToAttachment(uris[i], true);
      if (att) {
        results.push(att);
      }
    }
    return results;
  }

  /**
   * 原生对话页：从文件管理器选择任意文档并读取字节
   */
  public static async pickDocumentsAsAttachments(
    context: common.UIAbilityContext,
    maxCount: number = 4
  ): Promise<Array<PendingComposerAttachment>> {
    const uris = await FilePickerService.pickDocuments(context, maxCount);
    const results: Array<PendingComposerAttachment> = [];
    for (let i = 0; i < uris.length; i++) {
      const att = FilePickerService.readUriToAttachment(uris[i], false);
      if (att) {
        results.push(att);
      }
    }
    return results;
  }

  private static readUriToAttachment(uri: string, isImageHint: boolean): PendingComposerAttachment | null {
    let openedFile: fileIo.File | null = null;
    try {
      openedFile = fileIo.openSync(uri, fileIo.OpenMode.READ_ONLY);
      const stat = fileIo.statSync(openedFile.fd);
      const size = stat.size;
      if (size <= 0 || size > MAX_ATTACHMENT_BYTES) {
        hilog.warn(DOMAIN, TAG, 'Skipped attachment due to invalid size: %{public}d', size);
        return null;
      }
      const buffer = new ArrayBuffer(size);
      const readLen = fileIo.readSync(openedFile.fd, buffer);
      const bytes = new Uint8Array(buffer, 0, readLen);
      const fileName = FilePickerService.extractFileName(uri, isImageHint);
      const mimeType = guessMimeType(fileName, isImageHint);
      const isImg = mimeType.startsWith('image/');
      const b64 = (isImg && readLen <= 4 * 1024 * 1024) ? encodeBase64(bytes) : '';
      return new PendingComposerAttachment(
        `att_${Date.now()}_${Math.floor(Math.random() * 10000)}`,
        uri,
        fileName,
        mimeType,
        readLen,
        isImg,
        bytes,
        b64
      );
    } catch (e) {
      const err = e as BusinessError;
      hilog.error(DOMAIN, TAG, 'readUriToAttachment failed: %{public}s', err.message);
      return null;
    } finally {
      if (openedFile) {
        try {
          fileIo.closeSync(openedFile);
        } catch (_e) {
          // ignore
        }
      }
    }
  }

  private static extractFileName(uri: string, isImageHint: boolean): string {
    let clean = uri;
    const qIdx = clean.indexOf('?');
    if (qIdx >= 0) {
      clean = clean.substring(0, qIdx);
    }
    const lastSlash = clean.lastIndexOf('/');
    let name = lastSlash >= 0 ? clean.substring(lastSlash + 1) : clean;
    try {
      name = decodeURIComponent(name);
    } catch (_e) {
      // ignore
    }
    if (name.trim().length === 0) {
      return isImageHint ? `image_${Date.now()}.jpg` : `document_${Date.now()}.bin`;
    }
    return name;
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
        return false;
      }
    }
    return hasMedia;
  }

  private static async pickImageUris(maxCount: number): Promise<Array<string>> {
    try {
      const options = new photoAccessHelper.PhotoSelectOptions();
      options.MIMEType = photoAccessHelper.PhotoViewMIMETypes.IMAGE_TYPE;
      options.maxSelectNumber = maxCount;
      const photoPicker = new photoAccessHelper.PhotoViewPicker();
      const result = await photoPicker.select(options);
      return result.photoUris ? result.photoUris : [];
    } catch (e) {
      const err = e as BusinessError;
      hilog.warn(DOMAIN, TAG, 'pickImageUris cancelled or failed: %{public}s', err.message);
      return [];
    }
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
