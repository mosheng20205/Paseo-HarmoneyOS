import { common } from '@kit.AbilityKit';
import { hilog } from '@kit.PerformanceAnalysisKit';

const DOMAIN = 0x0000;
const TAG = 'PaseoOfflineAsset';

export const OFFLINE_VIRTUAL_ORIGIN = 'https://app.paseo.sh';
export const OFFLINE_ENTRY_URL = 'https://app.paseo.sh/';
const RAWFILE_ROOT = 'paseo-web';

export class OfflineAssetService {
  private static assetCache: Map<string, ArrayBuffer> = new Map<string, ArrayBuffer>();

  public static isOfflineUrl(url: string): boolean {
    return url === OFFLINE_VIRTUAL_ORIGIN || url.startsWith(`${OFFLINE_VIRTUAL_ORIGIN}/`);
  }

  public static intercept(
    context: common.UIAbilityContext | null,
    requestUrl: string
  ): WebResourceResponse | null {
    if (!context || !OfflineAssetService.isOfflineUrl(requestUrl)) {
      return null;
    }

    const relPath = OfflineAssetService.extractRelativePath(requestUrl);
    if (relPath.indexOf('..') >= 0) {
      return OfflineAssetService.createNotFoundResponse();
    }

    const targetPath = relPath.length > 0 ? relPath : 'index.html';
    const directBuffer = OfflineAssetService.tryReadRawFileBuffer(context, `${RAWFILE_ROOT}/${targetPath}`);
    if (directBuffer !== null) {
      return OfflineAssetService.buildSuccessResponse(directBuffer, targetPath);
    }

    // SPA 路由回退：无扩展名路径（如 /hosts、/workspace/xxx）回退到 index.html
    if (!OfflineAssetService.hasFileExtension(targetPath)) {
      const indexBuffer = OfflineAssetService.tryReadRawFileBuffer(context, `${RAWFILE_ROOT}/index.html`);
      if (indexBuffer !== null) {
        return OfflineAssetService.buildSuccessResponse(indexBuffer, 'index.html');
      }
    }

    hilog.warn(DOMAIN, TAG, 'Offline asset not found: %{public}s', targetPath);
    return OfflineAssetService.createNotFoundResponse();
  }

  private static extractRelativePath(url: string): string {
    let pathPart = url.substring(OFFLINE_VIRTUAL_ORIGIN.length);
    const hashIdx = pathPart.indexOf('#');
    if (hashIdx >= 0) {
      pathPart = pathPart.substring(0, hashIdx);
    }
    const queryIdx = pathPart.indexOf('?');
    if (queryIdx >= 0) {
      pathPart = pathPart.substring(0, queryIdx);
    }
    while (pathPart.startsWith('/')) {
      pathPart = pathPart.substring(1);
    }
    try {
      return decodeURIComponent(pathPart);
    } catch (_e) {
      return pathPart;
    }
  }

  private static hasFileExtension(pathStr: string): boolean {
    const lastSlash = pathStr.lastIndexOf('/');
    const fileName = lastSlash >= 0 ? pathStr.substring(lastSlash + 1) : pathStr;
    const dotIdx = fileName.lastIndexOf('.');
    return dotIdx > 0 && dotIdx < fileName.length - 1;
  }

  private static tryReadRawFileBuffer(context: common.UIAbilityContext, rawPath: string): ArrayBuffer | null {
    const cached = OfflineAssetService.assetCache.get(rawPath);
    if (cached !== undefined) {
      return cached;
    }
    try {
      const bytes: Uint8Array = context.resourceManager.getRawFileContentSync(rawPath);
      const rawBuf: ArrayBuffer = bytes.buffer as ArrayBuffer;
      const buffer: ArrayBuffer =
        (bytes.byteOffset === 0 && bytes.byteLength === rawBuf.byteLength)
          ? rawBuf
          : rawBuf.slice(bytes.byteOffset, bytes.byteOffset + bytes.byteLength);
      OfflineAssetService.assetCache.set(rawPath, buffer);
      return buffer;
    } catch (_e) {
      return null;
    }
  }

  private static buildSuccessResponse(buffer: ArrayBuffer, filePath: string): WebResourceResponse {
    const mime = OfflineAssetService.getMimeType(filePath);
    const encoding = OfflineAssetService.isTextMime(mime) ? 'utf-8' : '';

    const headers: Array<Header> = [
      { headerKey: 'Content-Type', headerValue: encoding.length > 0 ? `${mime}; charset=utf-8` : mime },
      { headerKey: 'Access-Control-Allow-Origin', headerValue: '*' },
      { headerKey: 'Cache-Control', headerValue: filePath.endsWith('.html') ? 'no-cache' : 'public, max-age=31536000' }
    ];

    const response = new WebResourceResponse();
    response.setResponseData(buffer);
    response.setResponseMimeType(mime);
    response.setResponseEncoding(encoding);
    response.setResponseCode(200);
    response.setReasonMessage('OK');
    response.setResponseHeader(headers);
    response.setResponseIsReady(true);
    return response;
  }

  private static createNotFoundResponse(): WebResourceResponse {
    const response = new WebResourceResponse();
    response.setResponseData('Not Found');
    response.setResponseMimeType('text/plain');
    response.setResponseEncoding('utf-8');
    response.setResponseCode(404);
    response.setReasonMessage('Not Found');
    response.setResponseIsReady(true);
    return response;
  }

  private static isTextMime(mime: string): boolean {
    return (
      mime.startsWith('text/') ||
      mime === 'application/javascript' ||
      mime === 'application/json' ||
      mime === 'image/svg+xml'
    );
  }

  private static getMimeType(filePath: string): string {
    const lower = filePath.toLowerCase();
    if (lower.endsWith('.html') || lower.endsWith('.htm')) {
      return 'text/html';
    }
    if (lower.endsWith('.js') || lower.endsWith('.mjs') || lower.endsWith('.cjs')) {
      return 'application/javascript';
    }
    if (lower.endsWith('.css')) {
      return 'text/css';
    }
    if (lower.endsWith('.json') || lower.endsWith('.map')) {
      return 'application/json';
    }
    if (lower.endsWith('.wasm')) {
      return 'application/wasm';
    }
    if (lower.endsWith('.svg')) {
      return 'image/svg+xml';
    }
    if (lower.endsWith('.png')) {
      return 'image/png';
    }
    if (lower.endsWith('.jpg') || lower.endsWith('.jpeg')) {
      return 'image/jpeg';
    }
    if (lower.endsWith('.webp')) {
      return 'image/webp';
    }
    if (lower.endsWith('.gif')) {
      return 'image/gif';
    }
    if (lower.endsWith('.ico')) {
      return 'image/x-icon';
    }
    if (lower.endsWith('.woff2')) {
      return 'font/woff2';
    }
    if (lower.endsWith('.woff')) {
      return 'font/woff';
    }
    if (lower.endsWith('.ttf')) {
      return 'font/ttf';
    }
    if (lower.endsWith('.otf')) {
      return 'font/otf';
    }
    if (lower.endsWith('.mp3')) {
      return 'audio/mpeg';
    }
    if (lower.endsWith('.wav')) {
      return 'audio/wav';
    }
    if (lower.endsWith('.ogg')) {
      return 'audio/ogg';
    }
    if (lower.endsWith('.txt') || lower.endsWith('.md')) {
      return 'text/plain';
    }
    return 'application/octet-stream';
  }
}
