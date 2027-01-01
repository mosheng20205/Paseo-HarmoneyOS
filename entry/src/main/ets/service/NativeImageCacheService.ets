import { common } from '@kit.AbilityKit';
import { fileIo, fileUri } from '@kit.CoreFileKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { decodeBase64, sha256, utf8Encode } from '../crypto/NoiseCrypto';
import { DaemonReadFileResult, PaseoNativeClient } from './PaseoNativeClient';

const DOMAIN = 0x0000;
const TAG = 'NativeImageCache';
const CACHE_SUBDIR = 'paseo_img_cache';
const MAX_IMAGE_BYTES = 16 * 1024 * 1024;
const MAX_MEMORY_ENTRIES = 240;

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

  const noQf = stripQueryAndFragment(trimmed);
  const extDrive = /^[\\/]{2}\?[\\/]([A-Za-z]:[\\/].*)$/.exec(noQf);
  if (extDrive && extDrive[1]) {
    return extDrive[1].replace(/\\/g, '/');
  }
  if (/^[A-Za-z]:[\\/]/.test(noQf)) {
    return noQf.replace(/\\/g, '/');
  }
  if (noQf.startsWith('/')) {
    return noQf;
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
    const conn = client.getConnectionState();
    const serverId = conn.serverId.length > 0 ? conn.serverId : 'local';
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
    const fileResult: DaemonReadFileResult = await client.readFile(
      target.cwd,
      target.path,
      MAX_IMAGE_BYTES,
      35000
    );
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
