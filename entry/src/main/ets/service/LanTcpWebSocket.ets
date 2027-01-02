import { connection, socket } from '@kit.NetworkKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { encodeBase64, utf8Decode, utf8Encode } from '../crypto/NoiseCrypto';

const DOMAIN = 0x0000;
const TAG = 'LanTcpWebSocket';

export interface LanTcpWebSocketCallbacks {
  onOpen: () => void;
  onMessage: (data: string | ArrayBuffer) => void;
  onClose: (code: number, reason: string) => void;
  onError: (code: number, message: string) => void;
}

/**
 * 纯 ArkTS RFC 6455 WebSocket 客户端（基于 @kit.NetworkKit TCPSocket）。
 * 用于规避 OpenHarmony 系统 webSocket (libwebsockets) 在非 80 端口明文 ws:// 连接时
 * 强制附加无端口 `Origin: http://<ip>` 导致 Paseo 服务端返回 403 Origin not allowed 的问题。
 */
export class LanTcpWebSocket {
  private tcp: socket.TCPSocket | null = null;
  private callbacks: LanTcpWebSocketCallbacks;
  private closed: boolean = false;
  private handshakeDone: boolean = false;
  private rxBuf: Uint8Array = new Uint8Array(0);
  private fragOpcode: number = 0;
  private fragChunks: Array<Uint8Array> = [];
  private fragTotalBytes: number = 0;
  private sendChain: Promise<void> = Promise.resolve();
  private connectTimer: number = -1;

  constructor(callbacks: LanTcpWebSocketCallbacks) {
    this.callbacks = callbacks;
  }

  public static probeTcp(endpoint: string, timeoutMs: number = 750): Promise<number> {
    const parsed = LanTcpWebSocket.parseHostPortStatic(endpoint, 6767);
    if (!parsed) {
      return Promise.resolve(-2);
    }
    return new Promise<number>((resolve) => {
      let settled = false;
      let sock: socket.TCPSocket | null = null;
      const startedAt = Date.now();
      const finish = (ms: number) => {
        if (settled) {
          return;
        }
        settled = true;
        if (timerId >= 0) {
          clearTimeout(timerId);
          timerId = -1;
        }
        if (sock) {
          const target = sock;
          sock = null;
          try {
            target.close().catch(() => {});
          } catch (_e) {
            // ignore
          }
        }
        resolve(ms);
      };

      let timerId = setTimeout(() => {
        finish(-2);
      }, timeoutMs);

      LanTcpWebSocket.resolveHostIpStatic(parsed.host)
        .then((resolvedIp: string) => {
          if (settled) {
            return;
          }
          const tcp = socket.constructTCPSocketInstance();
          sock = tcp;
          const isIpv6 = resolvedIp.indexOf(':') >= 0;
          const connectOpts: socket.TCPConnectOptions = {
            address: {
              address: resolvedIp,
              port: parsed.port,
              family: isIpv6 ? 2 : 1
            },
            timeout: timeoutMs
          };
          tcp.connect(connectOpts)
            .then(() => {
              finish(Math.max(1, Date.now() - startedAt));
            })
            .catch(() => {
              finish(-2);
            });
        })
        .catch(() => {
          finish(-2);
        });
    });
  }

  public isOpen(): boolean {
    return !this.closed && this.handshakeDone && this.tcp !== null;
  }

  public connect(endpoint: string, path: string = '/ws', timeoutMs: number = 3000): void {
    const parsed = this.parseHostPort(endpoint, 6767);
    if (!parsed) {
      this.emitError(400, `无效的局域网地址: ${endpoint}`);
      return;
    }
    const host = parsed.host;
    const port = parsed.port;
    const hostHeader = `${host}:${port}`;

    this.clearConnectTimer();
    if (timeoutMs > 0) {
      this.connectTimer = setTimeout(() => {
        this.connectTimer = -1;
        if (!this.closed && !this.handshakeDone) {
          this.emitError(-2, `局域网连接超时 (${timeoutMs}ms)`);
        }
      }, timeoutMs);
    }

    this.resolveHostIp(host)
      .then((resolvedIp: string) => {
        if (this.closed) {
          return;
        }
        const sock = socket.constructTCPSocketInstance();
        this.tcp = sock;

        sock.on('message', (info: socket.SocketMessageInfo) => {
          if (this.closed || !info || !info.message) {
            return;
          }
          this.handleTcpBytes(new Uint8Array(info.message));
        });

        sock.on('close', () => {
          if (this.closed) {
            return;
          }
          this.closed = true;
          this.cleanupTcp();
          this.callbacks.onClose(1006, '连接已关闭');
        });

        sock.on('error', (err: BusinessError) => {
          if (this.closed) {
            return;
          }
          const code = err && err.code !== undefined ? err.code : -1;
          const msg = err && err.message ? err.message : `TCP 错误 (${code})`;
          this.emitError(code, msg);
        });

        const isIpv6 = resolvedIp.indexOf(':') >= 0;
        const connectOpts: socket.TCPConnectOptions = {
          address: {
            address: resolvedIp,
            port: port,
            family: isIpv6 ? 2 : 1
          },
          timeout: timeoutMs
        };

        sock.connect(connectOpts)
          .then(() => {
            if (this.closed) {
              return;
            }
            try {
              sock.setExtraOptions({ TCPNoDelay: true, keepAlive: true }).catch(() => {});
            } catch (_optErr) {
              // ignore
            }
            const keyBytes = this.randomBytes(16);
            const wsKey = encodeBase64(keyBytes);
            const reqText =
              `GET ${path} HTTP/1.1\r\n` +
              `Host: ${hostHeader}\r\n` +
              `Upgrade: websocket\r\n` +
              `Connection: Upgrade\r\n` +
              `Sec-WebSocket-Key: ${wsKey}\r\n` +
              `Sec-WebSocket-Version: 13\r\n` +
              `\r\n`;
            return this.enqueueRawSend(utf8Encode(reqText));
          })
          .catch((err: BusinessError) => {
            if (this.closed) {
              return;
            }
            const code = err && err.code !== undefined ? err.code : -1;
            const msg = err && err.message ? err.message : `局域网 TCP 连接失败 (${code})`;
            this.emitError(code, msg);
          });
      })
      .catch((err: Error) => {
        if (!this.closed) {
          this.emitError(-1, err.message.length > 0 ? err.message : '局域网地址解析失败');
        }
      });
  }

  public sendText(text: string): Promise<void> {
    if (!this.isOpen()) {
      return Promise.reject(new Error('LAN WebSocket 未就绪'));
    }
    const payload = utf8Encode(text);
    const frame = this.encodeClientFrame(0x01, payload);
    return this.enqueueRawSend(frame);
  }

  public sendBinary(bytes: Uint8Array): Promise<void> {
    if (!this.isOpen()) {
      return Promise.reject(new Error('LAN WebSocket 未就绪'));
    }
    const frame = this.encodeClientFrame(0x02, bytes);
    return this.enqueueRawSend(frame);
  }

  public close(): void {
    if (this.closed) {
      return;
    }
    this.closed = true;
    this.clearConnectTimer();
    const sock = this.tcp;
    this.tcp = null;
    if (sock) {
      try {
        if (this.handshakeDone) {
          const closeFrame = this.encodeClientFrame(0x08, new Uint8Array([0x03, 0xe8]));
          const buf = closeFrame.buffer.slice(closeFrame.byteOffset, closeFrame.byteOffset + closeFrame.byteLength);
          sock.send({ data: buf }).catch(() => {});
        }
      } catch (_e) {
        // ignore
      }
      try {
        sock.off('message');
        sock.off('close');
        sock.off('error');
        sock.close().catch(() => {});
      } catch (_e) {
        // ignore
      }
    }
    this.rxBuf = new Uint8Array(0);
    this.fragChunks = [];
    this.fragTotalBytes = 0;
  }

  private enqueueRawSend(bytes: Uint8Array): Promise<void> {
    const buf = bytes.buffer.slice(bytes.byteOffset, bytes.byteOffset + bytes.byteLength);
    const task = this.sendChain.then(() => {
      if (this.closed || !this.tcp) {
        return;
      }
      return this.tcp.send({ data: buf });
    });
    this.sendChain = task.catch(() => {});
    return task;
  }

  private handleTcpBytes(chunk: Uint8Array): void {
    if (chunk.byteLength === 0) {
      return;
    }
    this.rxBuf = this.appendBytes(this.rxBuf, chunk);

    if (!this.handshakeDone) {
      const sepIdx = this.findHeaderEnd(this.rxBuf);
      if (sepIdx < 0) {
        if (this.rxBuf.byteLength > 16384) {
          this.emitError(400, 'WebSocket 握手响应头过大');
        }
        return;
      }
      const headerText = utf8Decode(this.rxBuf.subarray(0, sepIdx));
      this.rxBuf = this.rxBuf.subarray(sepIdx + 4);
      const firstLineEnd = headerText.indexOf('\r\n');
      const statusLine = firstLineEnd >= 0 ? headerText.substring(0, firstLineEnd) : headerText;
      if (statusLine.indexOf(' 101') < 0) {
        hilog.warn(DOMAIN, TAG, 'LAN WS upgrade rejected: %{public}s', statusLine);
        this.emitError(403, `局域网握手被拒 (${statusLine})`);
        return;
      }
      this.handshakeDone = true;
      this.clearConnectTimer();
      this.callbacks.onOpen();
    }

    this.drainFrames();
  }

  private drainFrames(): void {
    while (!this.closed && this.rxBuf.byteLength >= 2) {
      const b0 = this.rxBuf[0];
      const b1 = this.rxBuf[1];
      const fin = (b0 & 0x80) !== 0;
      const opcode = b0 & 0x0f;
      const masked = (b1 & 0x80) !== 0;
      let payloadLen = b1 & 0x7f;
      let offset = 2;

      if (payloadLen === 126) {
        if (this.rxBuf.byteLength < offset + 2) {
          return;
        }
        payloadLen = ((this.rxBuf[offset] << 8) | this.rxBuf[offset + 1]) >>> 0;
        offset += 2;
      } else if (payloadLen === 127) {
        if (this.rxBuf.byteLength < offset + 8) {
          return;
        }
        const hi =
          ((this.rxBuf[offset] << 24) |
            (this.rxBuf[offset + 1] << 16) |
            (this.rxBuf[offset + 2] << 8) |
            this.rxBuf[offset + 3]) >>> 0;
        const lo =
          ((this.rxBuf[offset + 4] << 24) |
            (this.rxBuf[offset + 5] << 16) |
            (this.rxBuf[offset + 6] << 8) |
            this.rxBuf[offset + 7]) >>> 0;
        payloadLen = hi * 4294967296 + lo;
        offset += 8;
      }

      let maskKey: Uint8Array | null = null;
      if (masked) {
        if (this.rxBuf.byteLength < offset + 4) {
          return;
        }
        maskKey = this.rxBuf.subarray(offset, offset + 4);
        offset += 4;
      }

      if (this.rxBuf.byteLength < offset + payloadLen) {
        return;
      }

      const payload = new Uint8Array(payloadLen);
      payload.set(this.rxBuf.subarray(offset, offset + payloadLen));
      if (maskKey) {
        for (let i = 0; i < payloadLen; i++) {
          payload[i] = payload[i] ^ maskKey[i & 3];
        }
      }
      this.rxBuf = this.rxBuf.subarray(offset + payloadLen);

      if (opcode === 0x08) {
        let closeCode = 1000;
        let closeReason = '';
        if (payload.byteLength >= 2) {
          closeCode = ((payload[0] << 8) | payload[1]) >>> 0;
          if (payload.byteLength > 2) {
            closeReason = utf8Decode(payload.subarray(2));
          }
        }
        this.closed = true;
        this.cleanupTcp();
        this.callbacks.onClose(closeCode, closeReason);
        return;
      }

      if (opcode === 0x09) {
        // Ping -> 立即回 Pong
        const pongFrame = this.encodeClientFrame(0x0a, payload);
        this.enqueueRawSend(pongFrame).catch(() => {});
        continue;
      }

      if (opcode === 0x0a) {
        // Pong
        continue;
      }

      if (opcode === 0x01 || opcode === 0x02) {
        if (fin && this.fragChunks.length === 0) {
          this.deliverMessage(opcode, payload);
        } else {
          this.fragOpcode = opcode;
          this.fragChunks = [payload];
          this.fragTotalBytes = payload.byteLength;
          if (fin) {
            const merged = this.mergeFragments();
            this.deliverMessage(this.fragOpcode, merged);
          }
        }
        continue;
      }

      if (opcode === 0x00 && this.fragOpcode !== 0) {
        this.fragChunks.push(payload);
        this.fragTotalBytes += payload.byteLength;
        if (fin) {
          const op = this.fragOpcode;
          const merged = this.mergeFragments();
          this.deliverMessage(op, merged);
        }
      }
    }
  }

  private mergeFragments(): Uint8Array {
    const out = new Uint8Array(this.fragTotalBytes);
    let pos = 0;
    for (let i = 0; i < this.fragChunks.length; i++) {
      out.set(this.fragChunks[i], pos);
      pos += this.fragChunks[i].byteLength;
    }
    this.fragOpcode = 0;
    this.fragChunks = [];
    this.fragTotalBytes = 0;
    return out;
  }

  private deliverMessage(opcode: number, payload: Uint8Array): void {
    if (opcode === 0x01) {
      this.callbacks.onMessage(utf8Decode(payload));
    } else if (opcode === 0x02) {
      const ab = payload.buffer.slice(payload.byteOffset, payload.byteOffset + payload.byteLength);
      this.callbacks.onMessage(ab);
    }
  }

  private encodeClientFrame(opcode: number, payload: Uint8Array): Uint8Array {
    const len = payload.byteLength;
    let headerLen = 2 + 4;
    if (len >= 126 && len <= 65535) {
      headerLen = 4 + 4;
    } else if (len > 65535) {
      headerLen = 10 + 4;
    }
    const out = new Uint8Array(headerLen + len);
    out[0] = 0x80 | (opcode & 0x0f);
    let offset = 2;
    if (len < 126) {
      out[1] = 0x80 | len;
    } else if (len <= 65535) {
      out[1] = 0x80 | 126;
      out[2] = (len >>> 8) & 0xff;
      out[3] = len & 0xff;
      offset = 4;
    } else {
      out[1] = 0x80 | 127;
      const hi = Math.floor(len / 4294967296);
      const lo = len >>> 0;
      out[2] = (hi >>> 24) & 0xff;
      out[3] = (hi >>> 16) & 0xff;
      out[4] = (hi >>> 8) & 0xff;
      out[5] = hi & 0xff;
      out[6] = (lo >>> 24) & 0xff;
      out[7] = (lo >>> 16) & 0xff;
      out[8] = (lo >>> 8) & 0xff;
      out[9] = lo & 0xff;
      offset = 10;
    }
    const mask = this.randomBytes(4);
    out[offset] = mask[0];
    out[offset + 1] = mask[1];
    out[offset + 2] = mask[2];
    out[offset + 3] = mask[3];
    offset += 4;
    for (let i = 0; i < len; i++) {
      out[offset + i] = payload[i] ^ mask[i & 3];
    }
    return out;
  }

  private findHeaderEnd(buf: Uint8Array): number {
    for (let i = 0; i <= buf.byteLength - 4; i++) {
      if (buf[i] === 13 && buf[i + 1] === 10 && buf[i + 2] === 13 && buf[i + 3] === 10) {
        return i;
      }
    }
    return -1;
  }

  private appendBytes(a: Uint8Array, b: Uint8Array): Uint8Array {
    if (a.byteLength === 0) {
      const copy = new Uint8Array(b.byteLength);
      copy.set(b);
      return copy;
    }
    const out = new Uint8Array(a.byteLength + b.byteLength);
    out.set(a, 0);
    out.set(b, a.byteLength);
    return out;
  }

  private randomBytes(len: number): Uint8Array {
    const out = new Uint8Array(len);
    for (let i = 0; i < len; i++) {
      out[i] = Math.floor(Math.random() * 256) & 0xff;
    }
    return out;
  }

  private parseHostPort(endpoint: string, defaultPort: number): HostPortPair | null {
    return LanTcpWebSocket.parseHostPortStatic(endpoint, defaultPort);
  }

  private static parseHostPortStatic(endpoint: string, defaultPort: number): HostPortPair | null {
    const cleaned = endpoint.trim().replace(/^wss?:\/\//i, '').replace(/\/.*$/, '');
    if (cleaned.length === 0) {
      return null;
    }
    if (cleaned.startsWith('[')) {
      const endBracket = cleaned.indexOf(']');
      if (endBracket < 0) {
        return null;
      }
      const host = cleaned.substring(1, endBracket);
      let port = defaultPort;
      if (endBracket + 1 < cleaned.length && cleaned.charAt(endBracket + 1) === ':') {
        const parsedPort = parseInt(cleaned.substring(endBracket + 2), 10);
        if (!isNaN(parsedPort) && parsedPort > 0 && parsedPort <= 65535) {
          port = parsedPort;
        }
      }
      return { host: host, port: port };
    }
    const colonIdx = cleaned.lastIndexOf(':');
    if (colonIdx > 0 && cleaned.indexOf(':') === colonIdx) {
      const host = cleaned.substring(0, colonIdx).trim();
      const parsedPort = parseInt(cleaned.substring(colonIdx + 1).trim(), 10);
      const port = (!isNaN(parsedPort) && parsedPort > 0 && parsedPort <= 65535) ? parsedPort : defaultPort;
      return host.length > 0 ? { host: host, port: port } : null;
    }
    return { host: cleaned, port: defaultPort };
  }

  private async resolveHostIp(host: string): Promise<string> {
    return LanTcpWebSocket.resolveHostIpStatic(host);
  }

  private static async resolveHostIpStatic(host: string): Promise<string> {
    if (/^\d{1,3}(\.\d{1,3}){3}$/.test(host) || host.indexOf(':') >= 0) {
      return host;
    }
    const list = await connection.getAddressesByName(host);
    if (list && list.length > 0 && list[0].address && list[0].address.length > 0) {
      return list[0].address;
    }
    return host;
  }

  private clearConnectTimer(): void {
    if (this.connectTimer >= 0) {
      clearTimeout(this.connectTimer);
      this.connectTimer = -1;
    }
  }

  private emitError(code: number, message: string): void {
    if (this.closed) {
      return;
    }
    this.closed = true;
    this.clearConnectTimer();
    this.cleanupTcp();
    this.callbacks.onError(code, message);
  }

  private cleanupTcp(): void {
    this.clearConnectTimer();
    const sock = this.tcp;
    this.tcp = null;
    if (sock) {
      try {
        sock.off('message');
        sock.off('close');
        sock.off('error');
        sock.close().catch(() => {});
      } catch (_e) {
        // ignore
      }
    }
  }
}

interface HostPortPair {
  host: string;
  port: number;
}
