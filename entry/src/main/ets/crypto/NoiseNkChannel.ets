import {
  chacha20Poly1305Decrypt,
  chacha20Poly1305Encrypt,
  concatBytes,
  decodeBase64,
  encodeBase64,
  hmacSha256,
  isAllZero,
  randomBytes,
  sha256,
  utf8Decode,
  utf8Encode,
  x25519GetPublicKey,
  x25519ScalarMult
} from './NoiseCrypto';

/**
 * 严格兼容 @getpaseo/relay 的 Noise_NK_25519_ChaChaPoly_SHA256 + Protected Record Framing 实现
 * 协议版本：protected v1，prologue = "paseo-relay-e2ee/1"
 */

export const NOISE_NK_PROTOCOL_NAME = 'Noise_NK_25519_ChaChaPoly_SHA256';
export const NOISE_PROLOGUE_TEXT = 'paseo-relay-e2ee/1';
export const NOISE_TAG_BYTES = 16;
export const NOISE_MAX_MESSAGE_BYTES = 65535;
const HEADER_BYTES = 6;
const LENGTH_PREFIX_BYTES = 2;
const KIND_TEXT = 0x00;
const KIND_BINARY = 0x01;
const FLAG_FIRST = 0x01;
const FLAG_FINAL = 0x02;
const MAX_CHUNK_DATA_BYTES = NOISE_MAX_MESSAGE_BYTES - NOISE_TAG_BYTES - HEADER_BYTES;
const CHUNK_OVERHEAD_BYTES = LENGTH_PREFIX_BYTES + HEADER_BYTES + NOISE_TAG_BYTES;
const MAX_NONCE: bigint = (1n << 64n) - 1n;
const EMPTY_BYTES: Uint8Array = new Uint8Array(0);
const PARAMS_VERSION = 0x01;
const PARAM_FLAG_BINARY_CIPHERTEXT = 0x01;

export interface NoiseKeyPair {
  publicKey: Uint8Array;
  secretKey: Uint8Array;
}

export interface NoiseTransportPair {
  send: NoiseCipherState;
  receive: NoiseCipherState;
}

export interface DecodedRelayFrame {
  isBinary: boolean;
  text: string;
  binary: Uint8Array;
}

export interface ProtectedHelloPayload {
  v: number;
  message: string;
}

export interface E2eeHelloCapabilities {
  binaryCiphertext: boolean;
}

export interface E2eeHelloEnvelope {
  type: string;
  key: string;
  capabilities: E2eeHelloCapabilities;
  protected: ProtectedHelloPayload;
}

function encodeNoiseNonce(n: bigint): Uint8Array {
  const nonce = new Uint8Array(12);
  let value = n;
  for (let i = 4; i < 12; i++) {
    nonce[i] = Number(value & 0xffn);
    value >>= 8n;
  }
  return nonce;
}

function writeU16BE(target: Uint8Array, offset: number, value: number): void {
  target[offset] = (value >>> 8) & 0xff;
  target[offset + 1] = value & 0xff;
}

function readU16BE(source: Uint8Array, offset: number): number {
  return (source[offset] << 8) | source[offset + 1];
}

function writeU32BE(target: Uint8Array, offset: number, value: number): void {
  target[offset] = (value >>> 24) & 0xff;
  target[offset + 1] = (value >>> 16) & 0xff;
  target[offset + 2] = (value >>> 8) & 0xff;
  target[offset + 3] = value & 0xff;
}

function readU32BE(source: Uint8Array, offset: number): number {
  return (
    ((source[offset] << 24) >>> 0) +
    (source[offset + 1] << 16) +
    (source[offset + 2] << 8) +
    source[offset + 3]
  );
}

export class NoiseCipherState {
  private key: Uint8Array | null = null;
  private nonceCounter: bigint = 0n;

  public initializeKey(key: Uint8Array | null, nonce: bigint = 0n): void {
    this.key = key;
    this.nonceCounter = nonce;
  }

  public encryptWithAd(ad: Uint8Array, plaintext: Uint8Array): Uint8Array {
    if (this.key === null) {
      return plaintext;
    }
    if (this.nonceCounter === MAX_NONCE) {
      throw new Error('Noise nonce exhausted');
    }
    const nonce = encodeNoiseNonce(this.nonceCounter);
    this.nonceCounter += 1n;
    return chacha20Poly1305Encrypt(this.key, nonce, ad, plaintext);
  }

  public decryptWithAd(ad: Uint8Array, ciphertext: Uint8Array): Uint8Array {
    if (this.key === null) {
      return ciphertext;
    }
    if (this.nonceCounter === MAX_NONCE) {
      throw new Error('Noise nonce exhausted');
    }
    const nonce = encodeNoiseNonce(this.nonceCounter);
    const plaintext = chacha20Poly1305Decrypt(this.key, nonce, ad, ciphertext);
    if (plaintext === null) {
      throw new Error('Noise AEAD authentication failed');
    }
    this.nonceCounter += 1n;
    return plaintext;
  }

  public clear(): void {
    if (this.key !== null) {
      this.key.fill(0);
    }
    this.key = null;
    this.nonceCounter = MAX_NONCE;
  }
}

class NoiseSymmetricState {
  public readonly cipher: NoiseCipherState = new NoiseCipherState();
  private ck: Uint8Array;
  private h: Uint8Array;

  constructor(protocolName: string) {
    const nameBytes = utf8Encode(protocolName);
    if (nameBytes.byteLength <= 32) {
      this.h = new Uint8Array(32);
      this.h.set(nameBytes, 0);
    } else {
      this.h = sha256(nameBytes);
    }
    this.ck = new Uint8Array(this.h.byteLength);
    this.ck.set(this.h, 0);
    this.cipher.initializeKey(null);
  }

  public mixKey(ikm: Uint8Array): void {
    const out = this.hkdf2(this.ck, ikm);
    this.ck = out[0];
    this.cipher.initializeKey(out[1]);
  }

  public mixHash(data: Uint8Array): void {
    this.h = sha256(concatBytes([this.h, data]));
  }

  public encryptAndHash(plaintext: Uint8Array): Uint8Array {
    const ct = this.cipher.encryptWithAd(this.h, plaintext);
    this.mixHash(ct);
    return ct;
  }

  public decryptAndHash(ciphertext: Uint8Array): Uint8Array {
    const pt = this.cipher.decryptWithAd(this.h, ciphertext);
    this.mixHash(ciphertext);
    return pt;
  }

  public split(): Array<NoiseCipherState> {
    const keys = this.hkdf2(this.ck, EMPTY_BYTES);
    const c1 = new NoiseCipherState();
    const c2 = new NoiseCipherState();
    c1.initializeKey(keys[0]);
    c2.initializeKey(keys[1]);
    this.ck.fill(0);
    this.cipher.clear();
    return [c1, c2];
  }

  private hkdf2(chainingKey: Uint8Array, ikm: Uint8Array): Array<Uint8Array> {
    const tempKey = hmacSha256(chainingKey, ikm);
    const b1 = new Uint8Array(1);
    b1[0] = 0x01;
    const output1 = hmacSha256(tempKey, b1);
    const b2 = new Uint8Array(1);
    b2[0] = 0x02;
    const output2 = hmacSha256(tempKey, concatBytes([output1, b2]));
    tempKey.fill(0);
    return [output1, output2];
  }
}

export function generateX25519KeyPair(): NoiseKeyPair {
  const secretKey = randomBytes(32);
  const publicKey = x25519GetPublicKey(secretKey);
  return { publicKey: publicKey, secretKey: secretKey };
}

export class NoiseNkClientSession {
  private symmetric: NoiseSymmetricState;
  private remoteStatic: Uint8Array;
  private ephemeral: NoiseKeyPair;
  private sendCipher: NoiseCipherState | null = null;
  private recvCipher: NoiseCipherState | null = null;
  private ready: boolean = false;
  private binaryCiphertext: boolean = true;
  private helloJsonCache: string = '';

  constructor(daemonPublicKeyB64: string) {
    const remoteStatic = decodeBase64(daemonPublicKeyB64.trim());
    if (remoteStatic.byteLength !== 32) {
      throw new Error('Invalid daemon public key length (expected 32 bytes)');
    }
    this.remoteStatic = remoteStatic;
    this.ephemeral = generateX25519KeyPair();
    this.symmetric = new NoiseSymmetricState(NOISE_NK_PROTOCOL_NAME);
    this.symmetric.mixHash(utf8Encode(NOISE_PROLOGUE_TEXT));
    // Pre-message "<- s"
    this.symmetric.mixHash(this.remoteStatic);
  }

  public isReady(): boolean {
    return this.ready;
  }

  public usesBinaryCiphertext(): boolean {
    return this.binaryCiphertext;
  }

  /**
   * 构造首次发送的 e2ee_hello JSON（可重复重发同一份握手消息以兼容中继重连）
   */
  public getOrBuildHelloJson(): string {
    if (this.helloJsonCache.length > 0) {
      return this.helloJsonCache;
    }
    // -> e, es
    this.symmetric.mixHash(this.ephemeral.publicKey);
    const sharedEs = x25519ScalarMult(this.ephemeral.secretKey, this.remoteStatic);
    if (isAllZero(sharedEs)) {
      throw new Error('Invalid daemon static public key (zero DH)');
    }
    this.symmetric.mixKey(sharedEs);
    sharedEs.fill(0);

    const offeredParams = new Uint8Array(2);
    offeredParams[0] = PARAMS_VERSION;
    offeredParams[1] = PARAM_FLAG_BINARY_CIPHERTEXT;
    const encryptedPayload = this.symmetric.encryptAndHash(offeredParams);
    const msg1 = concatBytes([this.ephemeral.publicKey, encryptedPayload]);

    const legacyDummyKey = generateX25519KeyPair();
    const hello: E2eeHelloEnvelope = {
      type: 'e2ee_hello',
      key: encodeBase64(legacyDummyKey.publicKey),
      capabilities: { binaryCiphertext: true },
      protected: {
        v: 1,
        message: encodeBase64(msg1)
      }
    };
    this.helloJsonCache = JSON.stringify(hello);
    return this.helloJsonCache;
  }

  /**
   * 处理服务端返回的 e2ee_ready 消息中的 protected.message（base64）
   */
  public acceptReadyMessageB64(msg2B64: string): void {
    if (this.ready) {
      return;
    }
    const msg2 = decodeBase64(msg2B64);
    if (msg2.byteLength < 32 + NOISE_TAG_BYTES) {
      throw new Error('Handshake msg2 truncated');
    }
    // <- e, ee
    const remoteEphemeral = msg2.subarray(0, 32);
    this.symmetric.mixHash(remoteEphemeral);
    const sharedEe = x25519ScalarMult(this.ephemeral.secretKey, remoteEphemeral);
    if (isAllZero(sharedEe)) {
      throw new Error('Invalid remote ephemeral key (zero DH)');
    }
    this.symmetric.mixKey(sharedEe);
    sharedEe.fill(0);

    const payload = this.symmetric.decryptAndHash(msg2.subarray(32));
    if (payload.byteLength !== 2 || payload[0] !== PARAMS_VERSION) {
      throw new Error('Invalid negotiated relay parameters');
    }
    this.binaryCiphertext = (payload[1] & PARAM_FLAG_BINARY_CIPHERTEXT) !== 0;

    const splitCiphers = this.symmetric.split();
    this.sendCipher = splitCiphers[0];
    this.recvCipher = splitCiphers[1];
    this.ephemeral.secretKey.fill(0);
    this.ready = true;
  }

  public encryptTextFrame(text: string): Uint8Array {
    if (!this.ready || !this.sendCipher) {
      throw new Error('Noise session not ready');
    }
    const frameBytes = utf8Encode(text);
    return encodeProtectedRecord(false, frameBytes, this.sendCipher);
  }

  public encryptBinaryFrame(bytes: Uint8Array): Uint8Array {
    if (!this.ready || !this.sendCipher) {
      throw new Error('Noise session not ready');
    }
    return encodeProtectedRecord(true, bytes, this.sendCipher);
  }

  public decryptRecord(recordBytes: Uint8Array): DecodedRelayFrame {
    if (!this.ready || !this.recvCipher) {
      throw new Error('Noise session not ready');
    }
    return decodeProtectedRecord(recordBytes, this.recvCipher);
  }

  public close(): void {
    this.ready = false;
    if (this.sendCipher) {
      this.sendCipher.clear();
      this.sendCipher = null;
    }
    if (this.recvCipher) {
      this.recvCipher.clear();
      this.recvCipher = null;
    }
    this.ephemeral.secretKey.fill(0);
  }
}

function calcChunkCount(frameBytes: number): number {
  const c = Math.ceil(frameBytes / MAX_CHUNK_DATA_BYTES);
  return c < 1 ? 1 : c;
}

function calcProtectedRecordByteLength(frameBytes: number): number {
  return frameBytes + calcChunkCount(frameBytes) * CHUNK_OVERHEAD_BYTES;
}

function encodeProtectedRecord(isBinary: boolean, frame: Uint8Array, sender: NoiseCipherState): Uint8Array {
  const chunks = calcChunkCount(frame.byteLength);
  const out = new Uint8Array(calcProtectedRecordByteLength(frame.byteLength));
  let offset = 0;
  for (let index = 0; index < chunks; index++) {
    const start = index * MAX_CHUNK_DATA_BYTES;
    const end = Math.min(frame.byteLength, start + MAX_CHUNK_DATA_BYTES);
    const dataSlice = frame.subarray(start, end);
    const plaintext = new Uint8Array(HEADER_BYTES + dataSlice.byteLength);
    plaintext[0] = isBinary ? KIND_BINARY : KIND_TEXT;
    const flags = (index === 0 ? FLAG_FIRST : 0) | (index === chunks - 1 ? FLAG_FINAL : 0);
    plaintext[1] = flags;
    writeU32BE(plaintext, 2, frame.byteLength);
    plaintext.set(dataSlice, HEADER_BYTES);

    const ciphertext = sender.encryptWithAd(EMPTY_BYTES, plaintext);
    writeU16BE(out, offset, ciphertext.byteLength);
    out.set(ciphertext, offset + LENGTH_PREFIX_BYTES);
    offset += LENGTH_PREFIX_BYTES + ciphertext.byteLength;
  }
  return out;
}

function decodeProtectedRecord(record: Uint8Array, receiver: NoiseCipherState): DecodedRelayFrame {
  let offset = 0;
  let initialized = false;
  let isBinary = false;
  let totalLength = 0;
  let expectedChunks = 0;
  let assembled = new Uint8Array(0);
  let written = 0;
  let chunkIndex = 0;

  while (offset < record.byteLength) {
    if (initialized && chunkIndex >= expectedChunks) {
      throw new Error('Unexpected chunk after final');
    }
    if (record.byteLength - offset < LENGTH_PREFIX_BYTES) {
      throw new Error('Protected record truncated');
    }
    const ctLen = readU16BE(record, offset);
    const ctStart = offset + LENGTH_PREFIX_BYTES;
    if (ctLen < NOISE_TAG_BYTES + HEADER_BYTES || ctLen > NOISE_MAX_MESSAGE_BYTES) {
      throw new Error('Invalid chunk ciphertext length');
    }
    if (record.byteLength - ctStart < ctLen) {
      throw new Error('Protected record chunk truncated');
    }
    const plaintext = receiver.decryptWithAd(EMPTY_BYTES, record.subarray(ctStart, ctStart + ctLen));
    offset = ctStart + ctLen;

    const kindByte = plaintext[0];
    if (kindByte !== KIND_TEXT && kindByte !== KIND_BINARY) {
      throw new Error('Invalid frame kind');
    }
    const chunkIsBinary = kindByte === KIND_BINARY;
    const flags = plaintext[1];
    if ((flags & ~(FLAG_FIRST | FLAG_FINAL)) !== 0) {
      throw new Error('Reserved flag set');
    }
    const isFirst = (flags & FLAG_FIRST) !== 0;
    const isFinal = (flags & FLAG_FINAL) !== 0;
    const claimedTotalLen = readU32BE(plaintext, 2);
    const chunkData = plaintext.subarray(HEADER_BYTES);

    if (!initialized) {
      if (!isFirst) {
        throw new Error('Record does not start with FIRST');
      }
      if (calcProtectedRecordByteLength(claimedTotalLen) !== record.byteLength) {
        throw new Error('Record length mismatch');
      }
      initialized = true;
      isBinary = chunkIsBinary;
      totalLength = claimedTotalLen;
      expectedChunks = calcChunkCount(claimedTotalLen);
      assembled = new Uint8Array(claimedTotalLen);
    } else {
      if (isFirst || chunkIsBinary !== isBinary || claimedTotalLen !== totalLength) {
        throw new Error('Inconsistent chunk header');
      }
    }

    const isLastExpected = chunkIndex === expectedChunks - 1;
    if (isFinal !== isLastExpected) {
      throw new Error('FINAL flag mismatch');
    }
    const expectedData = isLastExpected
      ? totalLength - chunkIndex * MAX_CHUNK_DATA_BYTES
      : MAX_CHUNK_DATA_BYTES;
    if (chunkData.byteLength !== expectedData) {
      throw new Error('Chunk size mismatch');
    }
    assembled.set(chunkData, written);
    written += chunkData.byteLength;
    chunkIndex += 1;
  }

  if (!initialized || chunkIndex !== expectedChunks || written !== totalLength) {
    throw new Error('Protected record incomplete');
  }

  return {
    isBinary: isBinary,
    text: isBinary ? '' : utf8Decode(assembled),
    binary: assembled
  };
}
