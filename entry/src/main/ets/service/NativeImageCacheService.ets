import { common } from '@kit.AbilityKit';
import { fileIo, fileUri } from '@kit.CoreFileKit';
import { photoAccessHelper } from '@kit.MediaLibraryKit';
import { http } from '@kit.NetworkKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { decodeBase64, sha256, utf8Encode } from '../crypto/NoiseCrypto';
import { DaemonReadFileResult, PaseoNativeClient } from './PaseoNativeClient';

const DOMAIN = 0x0000;
const TAG = 'NativeImageCache';
const CACHE_SUBDIR = 'paseo_img_cache';
const MAX_IMAGE_BYTES = 16 * 1024 * 1024;
const MAX_MEMORY_ENTRIES = 240;
const MAX_CONCURRENT_IMAGE_FETCHES = 3;

export function isPermanentImageError(message: string): boolean {
  const lower = (message || '').toLowerCase();
  return (
    lower.indexOf('enoent') >= 0 ||
    lower.indexOf('no such file') >= 0 ||
    lower.indexOf('not a file') >= 0 ||
    lower.indexOf('文件不存在') >= 0 ||
    lower.indexOf('outside') >= 0 ||
    lower.indexOf('permission denied') >= 0 ||
    lower.indexOf('eacces') >= 0 ||
    lower.indexOf('eperm') >= 0 ||
    lower.indexOf('too large') >= 0 ||
    lower.indexOf('文件过大') >= 0 ||
    lower.indexOf('无法解析图片路径') >= 0 ||
    lower.indexOf('图片地址为空') >= 0 ||
    lower.indexOf('图片地址无效') >= 0 ||
    lower.indexOf('图片内容为空') >= 0 ||
    lower.indexOf('文件编码不支持') >= 0
  );
}

export function isTransientImageError(message: string): boolean {
  if (isPermanentImageError(message)) {
    return false;
  }
  const lower = (message || '').toLowerCase();
  return (
    lower.indexOf('尚未连接') >= 0 ||
    lower.indexOf('正在切换通道') >= 0 ||
    lower.indexOf('连接已断开') >= 0 ||
    lower.indexOf('连接已关闭') >= 0 ||
    lower.indexOf('超时') >= 0 ||
    lower.indexOf('e2ee') >= 0 ||
    lower.indexOf('中继连接已切换') >= 0 ||
    lower.indexOf('websocket') >= 0 ||
    lower.indexOf('文件下载不完整') >= 0
  );
}

function isPlaceholderImagePath(raw: string): boolean {
  const trimmed = raw.trim();
  if (trimmed.length === 0) {
    return true;
  }
  if (/^data:image\//i.test(trimmed)) {
    return false;
  }
  // 过滤示例代码/注释中的省略号或模板占位路径，如 file:///C:/Users/.../v2_chat_idle.jpeg、${dir}/a.png、<path>/a.png
  if (
    trimmed.indexOf('...') >= 0 ||
    trimmed.indexOf('…') >= 0 ||
    trimmed.indexOf('${') >= 0 ||
    trimmed.indexOf('{{') >= 0 ||
    trimmed.indexOf('}}') >= 0 ||
    trimmed.indexOf('*') >= 0
  ) {
    return true;
  }
  const noScheme = trimmed.replace(/^[a-zA-Z]+:\/\//, '');
  if (/[<>]/.test(noScheme)) {
    return true;
  }
  return false;
}

export class ExtractedImageRef {
  url: string = '';
  alt: string = '';

  constructor(url: string, alt: string = '') {
    this.url = url;
    this.alt = alt;
  }
}

export function isImageUrlOrPath(raw: string): boolean {
  let trimmed = raw.trim();
  if (trimmed.length === 0) {
    return false;
  }
  if (trimmed.startsWith('<') && trimmed.endsWith('>') && trimmed.length > 2) {
    trimmed = trimmed.substring(1, trimmed.length - 1).trim();
  }
  if (/^data:image\//i.test(trimmed)) {
    return true;
  }
  const clean = trimmed.replace(/[?#].*$/, '').toLowerCase();
  return /\.(png|jpe?g|webp|gif|bmp|heic|heif|avif|svg)$/.test(clean);
}

export function extractImageLabel(raw: string): string {
  const clean = raw.trim().replace(/^<|>$/g, '').replace(/[?#].*$/, '').replace(/\\/g, '/');
  const slashIdx = clean.lastIndexOf('/');
  if (slashIdx >= 0 && slashIdx < clean.length - 1) {
    return safeDecodeUriComponent(clean.substring(slashIdx + 1));
  }
  return clean.length > 0 ? clean : '图片';
}

function normalizeImageDedupKey(raw: string): string {
  const norm = normalizeLocalHostPath(raw).replace(/\/{2,}/g, '/');
  return norm.length > 0 ? norm.toLowerCase() : raw.trim().toLowerCase();
}

/**
 * 从任意文本（思考过程、工具入参/输出、Markdown 段落）中提取去重后的图片引用：
 * 支持 ![alt](url)、[label](url)、file:///...、/C:/...、C:\...、/Users/...、http(s)://... 等图片路径
 */
export function extractImageRefsFromText(text: string): Array<ExtractedImageRef> {
  const out: Array<ExtractedImageRef> = [];
  if (!text || text.trim().length === 0) {
    return out;
  }
  const seen: Set<string> = new Set<string>();
  const pushRef = (rawUrl: string, rawAlt: string = '') => {
    const cleaned = rawUrl.trim().replace(/^['"`<]+|['"`>,.;:)\]]+$/g, '');
    if (cleaned.length === 0 || !isImageUrlOrPath(cleaned) || isPlaceholderImagePath(cleaned)) {
      return;
    }
    const key = normalizeImageDedupKey(cleaned);
    if (seen.has(key)) {
      return;
    }
    seen.add(key);
    const label = rawAlt.trim().length > 0 ? rawAlt.trim() : extractImageLabel(cleaned);
    out.push(new ExtractedImageRef(cleaned, label));
  };

  // 1. Markdown 图片或链接：![alt](url) / [label](url)
  const mdLinkRe = /!?\[([^\]]*)\]\(([^)\r\n]+)\)/g;
  let m: RegExpExecArray | null = mdLinkRe.exec(text);
  while (m !== null) {
    const alt = m[1] ?? '';
    let url = (m[2] ?? '').trim();
    const titleQuote = url.match(/^(.+?)\s+["'][^"']*["']$/);
    if (titleQuote && titleQuote[1]) {
      url = titleQuote[1].trim();
    }
    pushRef(url, alt);
    m = mdLinkRe.exec(text);
  }

  // 2. file:// URI（例如 file:///C:/Users/.../v2_chat_idle.jpeg）
  const fileUriRe = /file:\/\/\/[^\s"'<>()\[\]{}`]+?\.(?:png|jpe?g|webp|gif|bmp|heic|heif|avif|svg)(?:[?#][^\s"'<>()\[\]{}`]*)?/gi;
  m = fileUriRe.exec(text);
  while (m !== null) {
    pushRef(m[0], '');
    m = fileUriRe.exec(text);
  }

  // 3. Windows 绝对路径（支持 /C:/...、C:/...、C:\...）
  const winPathRe = /(?:^|[\s"'`(\[{=:])(\/?[A-Za-z]:[\\/][^\r\n"'<>|*?`]+?\.(?:png|jpe?g|webp|gif|bmp|heic|heif|avif|svg))/gi;
  m = winPathRe.exec(text);
  while (m !== null) {
    if (m[1]) {
      pushRef(m[1], '');
    }
    m = winPathRe.exec(text);
  }

  // 4. Unix / Home 绝对图片路径（排除紧跟 Windows 盘符冒号后的 :/Users/... 片段，防止同一路径被重复匹配）
  const unixPathRe = /(?:^|[\s"'`(\[{=])((?:~\/|\/(?:Users|home|tmp|var|opt|mnt|Volumes|root|srv|Workspace|workspace|app)\/)[^\s"'<>()\[\]{}`]+?\.(?:png|jpe?g|webp|gif|bmp|heic|heif|avif|svg))/gi;
  m = unixPathRe.exec(text);
  while (m !== null) {
    if (m[1]) {
      pushRef(m[1], '');
    }
    m = unixPathRe.exec(text);
  }

  // 5. HTTP(S) 图片直链
  const httpRe = /https?:\/\/[^\s"'<>()\[\]{}`]+?\.(?:png|jpe?g|webp|gif|bmp|webp|avif)(?:[?#][^\s"'<>()\[\]{}`]*)?/gi;
  m = httpRe.exec(text);
  while (m !== null) {
    pushRef(m[0], '');
    m = httpRe.exec(text);
  }

  return out;
}

function isCodeOrFileInspectionTool(toolName: string): boolean {
  const lower = toolName.trim().toLowerCase();
  if (lower.length === 0) {
    return false;
  }
  return (
    lower === 'read' ||
    lower === 'read_file' ||
    lower === 'view_file' ||
    lower === 'edit' ||
    lower === 'edit_file' ||
    lower === 'write' ||
    lower === 'write_file' ||
    lower === 'multi_edit' ||
    lower === 'apply_patch' ||
    lower === 'search' ||
    lower === 'grep' ||
    lower === 'grep_search' ||
    lower === 'find' ||
    lower === 'find_by_name' ||
    lower === 'glob' ||
    lower === 'list_dir' ||
    lower.endsWith(':read_file') ||
    lower.endsWith(':edit_file') ||
    lower.endsWith(':write_file') ||
    lower.endsWith(':grep_search')
  );
}

/**
 * 从工具调用卡片提取真实图片引用：
 * - 对于 read / edit / write / search 等代码/文件读写工具，若目标路径本身不是图片文件，
 *   禁止从源码内容或 diff 中正则误匹配字符串字面量/注释（如 "C:\\qr.png" 或注释中的 ".../v2_chat_idle.jpeg"）。
 * - 若目标路径本身是图片，或属于 shell / fetch / 生成图片等工具，正常提取真实图片引用。
 */
export function extractToolCardImageRefs(
  toolName: string,
  summaryText: string,
  detailText: string
): Array<ExtractedImageRef> {
  if (isCodeOrFileInspectionTool(toolName)) {
    return extractImageRefsFromText(summaryText);
  }
  const combined = detailText.length > 0 ? `${summaryText}\n${detailText}` : summaryText;
  return extractImageRefsFromText(combined);
}

interface FileReadTarget {
  cwd: string;
  path: string;
}

function bytesToHex(bytes: Uint8Array): string {
  const hexChars = '0123456789abcdef';
  let out = '';
  for (let i = 0; i < bytes.byteLength; i++) {
    const b = bytes[i];
    out += hexChars.charAt((b >>> 4) & 0x0f);
    out += hexChars.charAt(b & 0x0f);
  }
  return out;
}

function sha256Hex(input: string): string {
  return bytesToHex(sha256(utf8Encode(input)));
}

function safeDecodeUriComponent(val: string): string {
  try {
    return decodeURIComponent(val);
  } catch (_e) {
    return val;
  }
}

function isAbsoluteHostPath(p: string): boolean {
  if (p.startsWith('/')) {
    return true;
  }
  if (/^[A-Za-z]:[\\/]/.test(p)) {
    return true;
  }
  if (/^[\\/]{2}[^\\/]+[\\/][^\\/]+/.test(p)) {
    return true;
  }
  return false;
}

function isHomeRelativePath(p: string): boolean {
  return p === '~' || p.startsWith('~/') || p.startsWith('~\\');
}

function trimTrailingSlashes(value: string): string {
  if (value === '/' || /^[A-Za-z]:[\\/]?$/.test(value)) {
    return value.replace(/\\/g, '/');
  }
  return value.replace(/[\\/]+$/, '');
}

function normalizeForComparison(value: string): string {
  const normalized = trimTrailingSlashes(value.replace(/\\/g, '/'));
  if (/^[A-Za-z]:\//.test(normalized)) {
    return `${normalized.slice(0, 1).toUpperCase()}${normalized.slice(1)}`;
  }
  return normalized;
}

function isPathWithinRoot(candidatePath: string, rootPath: string): boolean {
  const candidate = normalizeForComparison(candidatePath);
  const root = normalizeForComparison(rootPath);
  if (candidate.length === 0 || root.length === 0) {
    return false;
  }
  if (root === '/') {
    return candidate.startsWith('/');
  }
  if (candidate === root) {
    return true;
  }
  return candidate.startsWith(`${root}/`);
}

function deriveFilesystemRoot(value: string): string {
  if (value.startsWith('/')) {
    return '/';
  }
  const driveMatch = /^([A-Za-z]:)[\\/]/.exec(value);
  if (driveMatch && driveMatch[1]) {
    return `${driveMatch[1]}/`;
  }
  const uncMatch = /^(\\\\[^\\]+\\[^\\]+)/.exec(value);
  if (uncMatch && uncMatch[1]) {
    return uncMatch[1];
  }
  return '';
}

function stripQueryAndFragment(source: string): string {
  if (/^[\\/]{2}\?[\\/]/.test(source)) {
    return `${source.slice(0, 4)}${source.slice(4).replace(/[?#].*$/, '')}`;
  }
  return source.replace(/[?#].*$/, '');
}

function unescapeMarkdownSource(source: string): string {
  return source
    .replace(/\\\)/g, ')')
    .replace(/\\\(/g, '(')
    .replace(/\\\\/g, '\\');
}

function normalizeLocalHostPath(rawSource: string): string {
  let trimmed = rawSource.trim();
  if (trimmed.startsWith('<') && trimmed.endsWith('>') && trimmed.length > 2) {
    trimmed = trimmed.substring(1, trimmed.length - 1).trim();
  }
  trimmed = unescapeMarkdownSource(trimmed);
  if (trimmed.length === 0) {
    return '';
  }

  if (/^file:/i.test(trimmed)) {
    const withoutQf = trimmed.replace(/[?#].*$/, '');
    if (/^file:\/\/\//i.test(withoutQf)) {
      const decoded = safeDecodeUriComponent(withoutQf.substring('file://'.length));
      const driveMatch = /^\/([A-Za-z]:[\\/].*)$/.exec(decoded);
      if (driveMatch && driveMatch[1]) {
        return driveMatch[1].replace(/\\/g, '/');
      }
      if (/^\/[\\/]/.test(decoded)) {
        return decoded.startsWith('/\\') ? decoded.substring(1) : decoded;
      }
      return decoded;
    }
    if (/^file:\/\//i.test(withoutQf)) {
      const decoded = safeDecodeUriComponent(withoutQf.substring('file://'.length));
      return `\\\\${decoded.replace(/\//g, '\\')}`;
    }
    return '';
  }

  const noQf = stripQueryAndFragment(trimmed).replace(/\\\\/g, '\\');
  const extDrive = /^[\\/]{2}\?[\\/]([A-Za-z]:[\\/].*)$/.exec(noQf);
  if (extDrive && extDrive[1]) {
    return extDrive[1].replace(/\\/g, '/').replace(/\/{2,}/g, '/');
  }
  const leadingSlashDrive = /^\/+([A-Za-z]:[\\/].*)$/.exec(noQf);
  if (leadingSlashDrive && leadingSlashDrive[1]) {
    return safeDecodeUriComponent(leadingSlashDrive[1]).replace(/\\/g, '/').replace(/\/{2,}/g, '/');
  }
  if (/^[A-Za-z]:[\\/]/.test(noQf)) {
    return safeDecodeUriComponent(noQf).replace(/\\/g, '/').replace(/\/{2,}/g, '/');
  }
  if (noQf.startsWith('/')) {
    return safeDecodeUriComponent(noQf).replace(/\/{2,}/g, '/');
  }
  if (/^[\\/]{2}/.test(noQf)) {
    return noQf.replace(/\//g, '\\');
  }
  return safeDecodeUriComponent(noQf).replace(/\\/g, '/');
}

function resolveReadTarget(rawSource: string, workspaceRoot: string): FileReadTarget | null {
  const localPath = normalizeLocalHostPath(rawSource);
  if (localPath.length === 0) {
    return null;
  }
  if (isHomeRelativePath(localPath)) {
    return { cwd: '~', path: localPath };
  }
  const wsRoot = workspaceRoot.trim();
  if (!isAbsoluteHostPath(localPath)) {
    if (wsRoot.length === 0 || !isAbsoluteHostPath(wsRoot)) {
      return null;
    }
    return { cwd: wsRoot, path: localPath };
  }
  if (wsRoot.length > 0 && isAbsoluteHostPath(wsRoot) && isPathWithinRoot(localPath, wsRoot)) {
    return { cwd: wsRoot, path: localPath };
  }
  const fsRoot = deriveFilesystemRoot(localPath);
  if (fsRoot.length === 0) {
    return null;
  }
  return { cwd: fsRoot, path: localPath };
}

function extFromMime(mime: string): string {
  const m = mime.toLowerCase().trim();
  if (m.indexOf('png') >= 0) {
    return 'png';
  }
  if (m.indexOf('jpeg') >= 0 || m.indexOf('jpg') >= 0) {
    return 'jpg';
  }
  if (m.indexOf('webp') >= 0) {
    return 'webp';
  }
  if (m.indexOf('gif') >= 0) {
    return 'gif';
  }
  if (m.indexOf('bmp') >= 0) {
    return 'bmp';
  }
  if (m.indexOf('svg') >= 0) {
    return 'svg';
  }
  return '';
}

function extFromPath(pathStr: string): string {
  const clean = stripQueryAndFragment(pathStr).toLowerCase();
  const dotIdx = clean.lastIndexOf('.');
  if (dotIdx < 0 || dotIdx === clean.length - 1) {
    return '';
  }
  const ext = clean.substring(dotIdx + 1);
  if (ext === 'png' || ext === 'jpg' || ext === 'jpeg' || ext === 'webp' || ext === 'gif' || ext === 'bmp' || ext === 'svg') {
    return ext === 'jpeg' ? 'jpg' : ext;
  }
  return '';
}

function sniffExtFromBytes(bytes: Uint8Array): string {
  if (bytes.byteLength >= 4) {
    if (bytes[0] === 0x89 && bytes[1] === 0x50 && bytes[2] === 0x4e && bytes[3] === 0x47) {
      return 'png';
    }
    if (bytes[0] === 0xff && bytes[1] === 0xd8) {
      return 'jpg';
    }
    if (bytes[0] === 0x47 && bytes[1] === 0x49 && bytes[2] === 0x46) {
      return 'gif';
    }
    if (
      bytes.byteLength >= 12 &&
      bytes[0] === 0x52 && bytes[1] === 0x49 && bytes[2] === 0x46 && bytes[3] === 0x46 &&
      bytes[8] === 0x57 && bytes[9] === 0x45 && bytes[10] === 0x42 && bytes[11] === 0x50
    ) {
      return 'webp';
    }
    if (bytes[0] === 0x42 && bytes[1] === 0x4d) {
      return 'bmp';
    }
  }
  return 'png';
}

export class NativeImageCacheService {
  private static instance: NativeImageCacheService | null = null;

  public static getInstance(): NativeImageCacheService {
    if (!NativeImageCacheService.instance) {
      NativeImageCacheService.instance = new NativeImageCacheService();
    }
    return NativeImageCacheService.instance;
  }

  private resolvedUriCache: Map<string, string> = new Map<string, string>();
  private inFlight: Map<string, Promise<string>> = new Map<string, Promise<string>>();
  private cacheDirReady: boolean = false;
  private activeFetchCount: number = 0;
  private fetchWaitQueue: Array<() => void> = [];

  private async acquireFetchSlot(): Promise<void> {
    if (this.activeFetchCount < MAX_CONCURRENT_IMAGE_FETCHES) {
      this.activeFetchCount += 1;
      return;
    }
    await new Promise<void>((resolve) => {
      this.fetchWaitQueue.push(() => {
        this.activeFetchCount += 1;
        resolve();
      });
    });
  }

  private releaseFetchSlot(): void {
    this.activeFetchCount = Math.max(0, this.activeFetchCount - 1);
    if (this.fetchWaitQueue.length > 0 && this.activeFetchCount < MAX_CONCURRENT_IMAGE_FETCHES) {
      const next = this.fetchWaitQueue.shift();
      if (next) {
        next();
      }
    }
  }

  public peekCachedUri(source: string, workspaceRoot: string = ''): string {
    const trimmed = source.trim();
    if (trimmed.length === 0) {
      return '';
    }
    if (/^https?:\/\//i.test(trimmed)) {
      return trimmed;
    }
    const key = this.buildCacheKey(trimmed, workspaceRoot);
    return this.resolvedUriCache.get(key) ?? '';
  }

  public async resolveImageUri(
    source: string,
    workspaceRoot: string = '',
    localUriHint: string = '',
    forceRefresh: boolean = false
  ): Promise<string> {
    if (localUriHint.trim().length > 0) {
      return localUriHint.trim();
    }
    const trimmed = source.trim();
    if (trimmed.length === 0) {
      throw new Error('图片地址为空');
    }
    if (/^https?:\/\//i.test(trimmed)) {
      return trimmed;
    }

    const cacheKey = this.buildCacheKey(trimmed, workspaceRoot);
    if (!forceRefresh) {
      const memHit = this.resolvedUriCache.get(cacheKey);
      if (memHit && memHit.length > 0) {
        return memHit;
      }
      const existingPromise = this.inFlight.get(cacheKey);
      if (existingPromise) {
        return existingPromise;
      }
    }

    const task = this.fetchAndCache(trimmed, workspaceRoot, cacheKey, forceRefresh)
      .finally(() => {
        this.inFlight.delete(cacheKey);
      });
    this.inFlight.set(cacheKey, task);
    return task;
  }

  private buildCacheKey(source: string, workspaceRoot: string): string {
    const client = PaseoNativeClient.getInstance();
    const serverId = client.getStableServerId();
    if (/^data:image\//i.test(source)) {
      return `data|${sha256Hex(source)}`;
    }
    const target = resolveReadTarget(source, workspaceRoot);
    if (target) {
      return `${serverId}|${target.cwd}|${target.path}`;
    }
    return `${serverId}|raw|${source}`;
  }

  private async fetchAndCache(
    source: string,
    workspaceRoot: string,
    cacheKey: string,
    forceRefresh: boolean
  ): Promise<string> {
    const ctx = PaseoNativeClient.getInstance().getContext();
    const hash = sha256Hex(cacheKey);

    // 1. data:image/...;base64,...
    if (/^data:image\//i.test(source)) {
      const sepIdx = source.indexOf(';base64,');
      if (sepIdx < 0) {
        return source;
      }
      const mime = source.substring(5, sepIdx);
      const ext = extFromMime(mime) || 'png';
      if (ctx) {
        const existingUri = !forceRefresh ? this.findDiskCachedUri(ctx, hash, ext) : '';
        if (existingUri.length > 0) {
          this.rememberUri(cacheKey, existingUri);
          return existingUri;
        }
        const b64Body = source.substring(sepIdx + 8);
        const bytes = decodeBase64(b64Body);
        const finalExt = ext.length > 0 ? ext : sniffExtFromBytes(bytes);
        const uri = this.writeBytesToDiskCache(ctx, hash, finalExt, bytes);
        this.rememberUri(cacheKey, uri);
        return uri;
      }
      return source;
    }

    // 2. 宿主机路径 -> file_explorer_request
    const target = resolveReadTarget(source, workspaceRoot);
    if (!target) {
      throw new Error('无法解析图片路径');
    }
    const preferredExt = extFromPath(target.path);
    if (ctx && !forceRefresh) {
      const diskHit = this.findDiskCachedUri(ctx, hash, preferredExt);
      if (diskHit.length > 0) {
        this.rememberUri(cacheKey, diskHit);
        return diskHit;
      }
    }

    const client = PaseoNativeClient.getInstance();
    await this.acquireFetchSlot();
    let fileResult: DaemonReadFileResult;
    try {
      try {
        fileResult = await client.readFile(
          target.cwd,
          target.path,
          MAX_IMAGE_BYTES,
          35000
        );
      } catch (firstErr) {
        const firstMsg = firstErr instanceof Error ? firstErr.message : String(firstErr);
        if (!isTransientImageError(firstMsg)) {
          throw firstErr instanceof Error ? firstErr : new Error(firstMsg);
        }
        hilog.warn(DOMAIN, TAG, 'Transient image fetch error (%{public}s), waiting for reconnect and retrying: %{public}s',
          firstMsg, target.path);
        await client.waitForConnection(12000);
        fileResult = await client.readFile(
          target.cwd,
          target.path,
          MAX_IMAGE_BYTES,
          35000
        );
      }
    } finally {
      this.releaseFetchSlot();
    }
    if (fileResult.bytes.byteLength === 0) {
      throw new Error('图片内容为空');
    }

    const finalExt = extFromMime(fileResult.mime) || preferredExt || sniffExtFromBytes(fileResult.bytes);
    if (!ctx) {
      throw new Error('缓存上下文未就绪');
    }
    const uri = this.writeBytesToDiskCache(ctx, hash, finalExt, fileResult.bytes);
    this.rememberUri(cacheKey, uri);
    return uri;
  }

  public async saveImageToGallery(
    ctx: common.UIAbilityContext,
    resolvedUri: string,
    altHint: string = ''
  ): Promise<string> {
    const uri = resolvedUri.trim();
    if (uri.length === 0) {
      throw new Error('图片尚未加载完成');
    }

    let bytes: Uint8Array;
    if (/^https?:\/\//i.test(uri)) {
      bytes = await this.downloadHttpImageBytes(uri);
    } else if (/^data:image\//i.test(uri)) {
      const sepIdx = uri.indexOf(';base64,');
      if (sepIdx < 0) {
        throw new Error('不支持的图片数据格式');
      }
      bytes = decodeBase64(uri.substring(sepIdx + 8));
    } else {
      bytes = this.readLocalUriBytes(uri);
    }

    if (bytes.byteLength === 0) {
      throw new Error('图片内容为空');
    }

    let ext = extFromPath(uri);
    if (ext.length === 0 && altHint.length > 0) {
      ext = extFromPath(altHint);
    }
    if (ext.length === 0 || ext === 'svg') {
      ext = sniffExtFromBytes(bytes);
    }
    if (ext === 'jpeg' || ext.length === 0) {
      ext = 'jpg';
    }

    const helper = photoAccessHelper.getPhotoAccessHelper(ctx);
    const assetUri = await helper.createAsset(photoAccessHelper.PhotoType.IMAGE, ext);
    let dstFile: fileIo.File | null = null;
    try {
      dstFile = fileIo.openSync(assetUri, fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.CREATE);
      const buf: ArrayBuffer = bytes.buffer.slice(
        bytes.byteOffset,
        bytes.byteOffset + bytes.byteLength
      );
      fileIo.writeSync(dstFile.fd, buf);
      return assetUri;
    } finally {
      if (dstFile) {
        try {
          fileIo.closeSync(dstFile);
        } catch (_e) {
          // ignore
        }
      }
    }
  }

  private readLocalUriBytes(uri: string): Uint8Array {
    let srcFile: fileIo.File | null = null;
    try {
      srcFile = fileIo.openSync(uri, fileIo.OpenMode.READ_ONLY);
      const stat = fileIo.statSync(srcFile.fd);
      if (stat.size <= 0 || stat.size > MAX_IMAGE_BYTES) {
        throw new Error('图片文件大小异常');
      }
      const buf = new ArrayBuffer(stat.size);
      const readLen = fileIo.readSync(srcFile.fd, buf);
      return new Uint8Array(buf, 0, readLen);
    } finally {
      if (srcFile) {
        try {
          fileIo.closeSync(srcFile);
        } catch (_e) {
          // ignore
        }
      }
    }
  }

  private async downloadHttpImageBytes(url: string): Promise<Uint8Array> {
    const req = http.createHttp();
    try {
      const resp = await req.request(url, {
        method: http.RequestMethod.GET,
        expectDataType: http.HttpDataType.ARRAY_BUFFER,
        connectTimeout: 15000,
        readTimeout: 25000
      });
      if (resp.responseCode < 200 || resp.responseCode >= 300) {
        throw new Error(`下载失败 (HTTP ${resp.responseCode})`);
      }
      if (resp.result instanceof ArrayBuffer) {
        return new Uint8Array(resp.result);
      }
      throw new Error('服务端未返回有效图片字节');
    } finally {
      req.destroy();
    }
  }

  private rememberUri(key: string, uri: string): void {
    if (this.resolvedUriCache.size >= MAX_MEMORY_ENTRIES) {
      const firstKey = this.resolvedUriCache.keys().next().value as string | undefined;
      if (firstKey !== undefined) {
        this.resolvedUriCache.delete(firstKey);
      }
    }
    this.resolvedUriCache.set(key, uri);
  }

  private ensureCacheDir(ctx: common.UIAbilityContext): string {
    const dir = `${ctx.cacheDir}/${CACHE_SUBDIR}`;
    if (!this.cacheDirReady) {
      try {
        if (!fileIo.accessSync(dir)) {
          fileIo.mkdirSync(dir);
        }
        this.cacheDirReady = true;
      } catch (e) {
        const err = e as BusinessError;
        if (err.code === 13900015) {
          this.cacheDirReady = true;
        } else {
          hilog.warn(DOMAIN, TAG, 'mkdir cache dir warning: %{public}s', err.message);
        }
      }
    }
    return dir;
  }

  private findDiskCachedUri(ctx: common.UIAbilityContext, hash: string, preferredExt: string): string {
    const dir = this.ensureCacheDir(ctx);
    const candidates: Array<string> = [];
    if (preferredExt.length > 0) {
      candidates.push(preferredExt);
    }
    const fallbacks: Array<string> = ['png', 'jpg', 'webp', 'gif', 'bmp', 'svg'];
    for (let i = 0; i < fallbacks.length; i++) {
      if (candidates.indexOf(fallbacks[i]) < 0) {
        candidates.push(fallbacks[i]);
      }
    }
    for (let i = 0; i < candidates.length; i++) {
      const fullPath = `${dir}/${hash}.${candidates[i]}`;
      try {
        if (fileIo.accessSync(fullPath)) {
          const st = fileIo.statSync(fullPath);
          if (st.size > 0) {
            return fileUri.getUriFromPath(fullPath);
          }
        }
      } catch (_e) {
        // continue
      }
    }
    return '';
  }

  private writeBytesToDiskCache(
    ctx: common.UIAbilityContext,
    hash: string,
    ext: string,
    bytes: Uint8Array
  ): string {
    const dir = this.ensureCacheDir(ctx);
    const safeExt = ext.length > 0 ? ext : 'png';
    const finalPath = `${dir}/${hash}.${safeExt}`;
    const tmpPath = `${dir}/${hash}.${Date.now()}.tmp`;
    let file: fileIo.File | null = null;
    try {
      file = fileIo.openSync(
        tmpPath,
        fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC | fileIo.OpenMode.WRITE_ONLY
      );
      const buf: ArrayBuffer = bytes.buffer.slice(
        bytes.byteOffset,
        bytes.byteOffset + bytes.byteLength
      );
      fileIo.writeSync(file.fd, buf);
      fileIo.closeSync(file);
      file = null;
      try {
        if (fileIo.accessSync(finalPath)) {
          fileIo.unlinkSync(finalPath);
        }
      } catch (_e) {
        // ignore
      }
      fileIo.renameSync(tmpPath, finalPath);
      return fileUri.getUriFromPath(finalPath);
    } catch (e) {
      const err = e as BusinessError;
      hilog.error(DOMAIN, TAG, 'writeBytesToDiskCache failed: %{public}s', err.message);
      if (file) {
        try {
          fileIo.closeSync(file);
        } catch (_ce) {
          // ignore
        }
      }
      try {
        if (fileIo.accessSync(tmpPath)) {
          fileIo.unlinkSync(tmpPath);
        }
      } catch (_ue) {
        // ignore
      }
      throw new Error(`图片写入缓存失败: ${err.message}`);
    }
  }
}
