import { cryptoFramework } from '@kit.CryptoArchitectureKit';
import { util } from '@kit.ArkTS';

/**
 * 纯 ArkTS 实现的密码学原语（严格静态类型，零第三方依赖）：
 * - SHA-256 / HMAC-SHA256
 * - RFC 8439 ChaCha20-Poly1305 AEAD
 * - RFC 7748 X25519（Curve25519 Montgomery ladder）
 * - UTF-8 / Base64 / 密码学安全随机数
 */

const SHA256_K: Uint32Array = new Uint32Array([
  0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
  0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
  0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
  0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
  0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
  0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
  0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
  0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2
]);

const P25519: bigint = (1n << 255n) - 19n;
const A24: bigint = 121665n;

const utf8Encoder: util.TextEncoder = new util.TextEncoder('utf-8');
const utf8Decoder: util.TextDecoder = util.TextDecoder.create('utf-8', { ignoreBOM: true });
const base64Helper: util.Base64Helper = new util.Base64Helper();

export function utf8Encode(text: string): Uint8Array {
  return utf8Encoder.encodeInto(text);
}

export function utf8Decode(bytes: Uint8Array): string {
  return utf8Decoder.decodeToString(bytes);
}

export function encodeBase64(bytes: Uint8Array): string {
  return base64Helper.encodeToStringSync(bytes);
}

export function decodeBase64(b64: string): Uint8Array {
  return base64Helper.decodeSync(b64);
}

export function randomBytes(length: number): Uint8Array {
  const rand = cryptoFramework.createRandom();
  const blob = rand.generateRandomSync(length);
  const out = new Uint8Array(length);
  out.set(blob.data);
  return out;
}

export function concatBytes(parts: Array<Uint8Array>): Uint8Array {
  let total = 0;
  for (let i = 0; i < parts.length; i++) {
    total += parts[i].byteLength;
  }
  const out = new Uint8Array(total);
  let offset = 0;
  for (let i = 0; i < parts.length; i++) {
    out.set(parts[i], offset);
    offset += parts[i].byteLength;
  }
  return out;
}

export function constantTimeEqual(a: Uint8Array, b: Uint8Array): boolean {
  if (a.byteLength !== b.byteLength) {
    return false;
  }
  let diff = 0;
  for (let i = 0; i < a.byteLength; i++) {
    diff |= a[i] ^ b[i];
  }
  return diff === 0;
}

export function isAllZero(bytes: Uint8Array): boolean {
  let acc = 0;
  for (let i = 0; i < bytes.byteLength; i++) {
    acc |= bytes[i];
  }
  return acc === 0;
}

function rotr32(x: number, n: number): number {
  return ((x >>> n) | (x << (32 - n))) >>> 0;
}

function rotl32(x: number, n: number): number {
  return ((x << n) | (x >>> (32 - n))) >>> 0;
}

export function sha256(data: Uint8Array): Uint8Array {
  const msgLen = data.byteLength;
  const totalLen = ((msgLen + 9 + 63) >> 6) << 6;
  const padded = new Uint8Array(totalLen);
  padded.set(data, 0);
  padded[msgLen] = 0x80;

  const bitLenHi = Math.floor(msgLen / 0x20000000) >>> 0;
  const bitLenLo = (msgLen << 3) >>> 0;
  padded[totalLen - 8] = (bitLenHi >>> 24) & 0xff;
  padded[totalLen - 7] = (bitLenHi >>> 16) & 0xff;
  padded[totalLen - 6] = (bitLenHi >>> 8) & 0xff;
  padded[totalLen - 5] = bitLenHi & 0xff;
  padded[totalLen - 4] = (bitLenLo >>> 24) & 0xff;
  padded[totalLen - 3] = (bitLenLo >>> 16) & 0xff;
  padded[totalLen - 2] = (bitLenLo >>> 8) & 0xff;
  padded[totalLen - 1] = bitLenLo & 0xff;

  let h0 = 0x6a09e667;
  let h1 = 0xbb67ae85;
  let h2 = 0x3c6ef372;
  let h3 = 0xa54ff53a;
  let h4 = 0x510e527f;
  let h5 = 0x9b05688c;
  let h6 = 0x1f83d9ab;
  let h7 = 0x5be0cd19;

  const w = new Uint32Array(64);
  for (let offset = 0; offset < totalLen; offset += 64) {
    for (let i = 0; i < 16; i++) {
      const p = offset + i * 4;
      w[i] = ((padded[p] << 24) | (padded[p + 1] << 16) | (padded[p + 2] << 8) | padded[p + 3]) >>> 0;
    }
    for (let i = 16; i < 64; i++) {
      const s0 = (rotr32(w[i - 15], 7) ^ rotr32(w[i - 15], 18) ^ (w[i - 15] >>> 3)) >>> 0;
      const s1 = (rotr32(w[i - 2], 17) ^ rotr32(w[i - 2], 19) ^ (w[i - 2] >>> 10)) >>> 0;
      w[i] = (w[i - 16] + s0 + w[i - 7] + s1) >>> 0;
    }

    let a = h0;
    let b = h1;
    let c = h2;
    let d = h3;
    let e = h4;
    let f = h5;
    let g = h6;
    let h = h7;

    for (let i = 0; i < 64; i++) {
      const S1 = (rotr32(e, 6) ^ rotr32(e, 11) ^ rotr32(e, 25)) >>> 0;
      const ch = ((e & f) ^ ((~e) & g)) >>> 0;
      const temp1 = (h + S1 + ch + SHA256_K[i] + w[i]) >>> 0;
      const S0 = (rotr32(a, 2) ^ rotr32(a, 13) ^ rotr32(a, 22)) >>> 0;
      const maj = ((a & b) ^ (a & c) ^ (b & c)) >>> 0;
      const temp2 = (S0 + maj) >>> 0;

      h = g;
      g = f;
      f = e;
      e = (d + temp1) >>> 0;
      d = c;
      c = b;
      b = a;
      a = (temp1 + temp2) >>> 0;
    }

    h0 = (h0 + a) >>> 0;
    h1 = (h1 + b) >>> 0;
    h2 = (h2 + c) >>> 0;
    h3 = (h3 + d) >>> 0;
    h4 = (h4 + e) >>> 0;
    h5 = (h5 + f) >>> 0;
    h6 = (h6 + g) >>> 0;
    h7 = (h7 + h) >>> 0;
  }

  const out = new Uint8Array(32);
  const hs: Array<number> = [h0, h1, h2, h3, h4, h5, h6, h7];
  for (let i = 0; i < 8; i++) {
    const v = hs[i];
    out[i * 4] = (v >>> 24) & 0xff;
    out[i * 4 + 1] = (v >>> 16) & 0xff;
    out[i * 4 + 2] = (v >>> 8) & 0xff;
    out[i * 4 + 3] = v & 0xff;
  }
  return out;
}

export function hmacSha256(key: Uint8Array, data: Uint8Array): Uint8Array {
  const blockSize = 64;
  let k = key;
  if (k.byteLength > blockSize) {
    k = sha256(k);
  }
  const keyBlock = new Uint8Array(blockSize);
  keyBlock.set(k, 0);

  const ipad = new Uint8Array(blockSize);
  const opad = new Uint8Array(blockSize);
  for (let i = 0; i < blockSize; i++) {
    ipad[i] = keyBlock[i] ^ 0x36;
    opad[i] = keyBlock[i] ^ 0x5c;
  }
  const inner = sha256(concatBytes([ipad, data]));
  return sha256(concatBytes([opad, inner]));
}

function readU32LE(src: Uint8Array, offset: number): number {
  return (
    (src[offset] |
      (src[offset + 1] << 8) |
      (src[offset + 2] << 16) |
      (src[offset + 3] << 24)) >>> 0
  );
}

function writeU32LE(dst: Uint8Array, offset: number, v: number): void {
  dst[offset] = v & 0xff;
  dst[offset + 1] = (v >>> 8) & 0xff;
  dst[offset + 2] = (v >>> 16) & 0xff;
  dst[offset + 3] = (v >>> 24) & 0xff;
}

function chachaQuarterRound(s: Uint32Array, a: number, b: number, c: number, d: number): void {
  s[a] = (s[a] + s[b]) >>> 0;
  s[d] = rotl32((s[d] ^ s[a]) >>> 0, 16);
  s[c] = (s[c] + s[d]) >>> 0;
  s[b] = rotl32((s[b] ^ s[c]) >>> 0, 12);
  s[a] = (s[a] + s[b]) >>> 0;
  s[d] = rotl32((s[d] ^ s[a]) >>> 0, 8);
  s[c] = (s[c] + s[d]) >>> 0;
  s[b] = rotl32((s[b] ^ s[c]) >>> 0, 7);
}

function chacha20BlockInto(
  state: Uint32Array,
  working: Uint32Array,
  out: Uint8Array,
  counter: number
): void {
  state[12] = counter >>> 0;
  for (let i = 0; i < 16; i++) {
    working[i] = state[i];
  }

  for (let round = 0; round < 10; round++) {
    chachaQuarterRound(working, 0, 4, 8, 12);
    chachaQuarterRound(working, 1, 5, 9, 13);
    chachaQuarterRound(working, 2, 6, 10, 14);
    chachaQuarterRound(working, 3, 7, 11, 15);
    chachaQuarterRound(working, 0, 5, 10, 15);
    chachaQuarterRound(working, 1, 6, 11, 12);
    chachaQuarterRound(working, 2, 7, 8, 13);
    chachaQuarterRound(working, 3, 4, 9, 14);
  }

  for (let i = 0; i < 16; i++) {
    writeU32LE(out, i * 4, (working[i] + state[i]) >>> 0);
  }
}

function initChaChaState(key: Uint8Array, counter: number, nonce: Uint8Array): Uint32Array {
  const state = new Uint32Array(16);
  state[0] = 0x61707865;
  state[1] = 0x3320646e;
  state[2] = 0x79622d32;
  state[3] = 0x6b206574;
  for (let i = 0; i < 8; i++) {
    state[4 + i] = readU32LE(key, i * 4);
  }
  state[12] = counter >>> 0;
  state[13] = readU32LE(nonce, 0);
  state[14] = readU32LE(nonce, 4);
  state[15] = readU32LE(nonce, 8);
  return state;
}

function chacha20Block(key: Uint8Array, counter: number, nonce: Uint8Array): Uint8Array {
  const state = initChaChaState(key, counter, nonce);
  const working = new Uint32Array(16);
  const out = new Uint8Array(64);
  chacha20BlockInto(state, working, out, counter);
  return out;
}

function chacha20Xor(key: Uint8Array, counter: number, nonce: Uint8Array, input: Uint8Array): Uint8Array {
  const out = new Uint8Array(input.byteLength);
  if (input.byteLength === 0) {
    return out;
  }
  const state = initChaChaState(key, counter, nonce);
  const working = new Uint32Array(16);
  const keystream = new Uint8Array(64);
  let blockCounter = counter >>> 0;
  let offset = 0;
  while (offset < input.byteLength) {
    chacha20BlockInto(state, working, keystream, blockCounter);
    blockCounter = (blockCounter + 1) >>> 0;
    const take = Math.min(64, input.byteLength - offset);
    for (let i = 0; i < take; i++) {
      out[offset + i] = input[offset + i] ^ keystream[i];
    }
    offset += take;
  }
  return out;
}

function leBytesToBigInt(bytes: Uint8Array, offset: number, length: number): bigint {
  let result = 0n;
  for (let i = length - 1; i >= 0; i--) {
    result = (result << 8n) | BigInt(bytes[offset + i]);
  }
  return result;
}

function bigIntToLeBytes(value: bigint, length: number): Uint8Array {
  const out = new Uint8Array(length);
  let v = value;
  for (let i = 0; i < length; i++) {
    out[i] = Number(v & 0xffn);
    v >>= 8n;
  }
  return out;
}

/**
 * RFC 8439 Poly1305 MAC（10×13-bit limb 纯整数实现：中间项最大值 < 2^32 << 2^53，零 BigInt 分配、零精度丢失）
 */
function poly1305Mac(oneTimeKey: Uint8Array, msg: Uint8Array): Uint8Array {
  const rb = new Uint8Array(16);
  for (let i = 0; i < 16; i++) {
    rb[i] = oneTimeKey[i];
  }
  rb[3] &= 15;
  rb[7] &= 15;
  rb[11] &= 15;
  rb[15] &= 15;
  rb[4] &= 252;
  rb[8] &= 252;
  rb[12] &= 252;

  const r0 = (rb[0] | (rb[1] << 8)) & 0x1fff;
  const r1 = ((rb[1] >>> 5) | (rb[2] << 3) | (rb[3] << 11)) & 0x1fff;
  const r2 = ((rb[3] >>> 2) | (rb[4] << 6)) & 0x1fff;
  const r3 = ((rb[4] >>> 7) | (rb[5] << 1) | (rb[6] << 9)) & 0x1fff;
  const r4 = ((rb[6] >>> 4) | (rb[7] << 4) | (rb[8] << 12)) & 0x1fff;
  const r5 = ((rb[8] >>> 1) | (rb[9] << 7)) & 0x1fff;
  const r6 = ((rb[9] >>> 6) | (rb[10] << 2) | (rb[11] << 10)) & 0x1fff;
  const r7 = ((rb[11] >>> 3) | (rb[12] << 5)) & 0x1fff;
  const r8 = (rb[13] | (rb[14] << 8)) & 0x1fff;
  const r9 = ((rb[14] >>> 5) | (rb[15] << 3)) & 0x1fff;

  const s1 = r1 * 5;
  const s2 = r2 * 5;
  const s3 = r3 * 5;
  const s4 = r4 * 5;
  const s5 = r5 * 5;
  const s6 = r6 * 5;
  const s7 = r7 * 5;
  const s8 = r8 * 5;
  const s9 = r9 * 5;

  let h0 = 0;
  let h1 = 0;
  let h2 = 0;
  let h3 = 0;
  let h4 = 0;
  let h5 = 0;
  let h6 = 0;
  let h7 = 0;
  let h8 = 0;
  let h9 = 0;

  const tail = new Uint8Array(16);
  const totalLen = msg.byteLength;
  let offset = 0;

  while (offset < totalLen) {
    const remaining = totalLen - offset;
    let src: Uint8Array = msg;
    let p = offset;
    let hibit = 1 << 11; // bit 128 sits at bit 11 of limb 9 (117 + 11 = 128)
    if (remaining < 16) {
      tail.fill(0);
      for (let i = 0; i < remaining; i++) {
        tail[i] = msg[offset + i];
      }
      tail[remaining] = 1;
      src = tail;
      p = 0;
      hibit = 0;
    }

    h0 += (src[p] | (src[p + 1] << 8)) & 0x1fff;
    h1 += ((src[p + 1] >>> 5) | (src[p + 2] << 3) | (src[p + 3] << 11)) & 0x1fff;
    h2 += ((src[p + 3] >>> 2) | (src[p + 4] << 6)) & 0x1fff;
    h3 += ((src[p + 4] >>> 7) | (src[p + 5] << 1) | (src[p + 6] << 9)) & 0x1fff;
    h4 += ((src[p + 6] >>> 4) | (src[p + 7] << 4) | (src[p + 8] << 12)) & 0x1fff;
    h5 += ((src[p + 8] >>> 1) | (src[p + 9] << 7)) & 0x1fff;
    h6 += ((src[p + 9] >>> 6) | (src[p + 10] << 2) | (src[p + 11] << 10)) & 0x1fff;
    h7 += ((src[p + 11] >>> 3) | (src[p + 12] << 5)) & 0x1fff;
    h8 += (src[p + 13] | (src[p + 14] << 8)) & 0x1fff;
    h9 += (((src[p + 14] >>> 5) | (src[p + 15] << 3)) & 0x1fff) | hibit;

    const d0 = h0 * r0 + h1 * s9 + h2 * s8 + h3 * s7 + h4 * s6 + h5 * s5 + h6 * s4 + h7 * s3 + h8 * s2 + h9 * s1;
    const d1 = h0 * r1 + h1 * r0 + h2 * s9 + h3 * s8 + h4 * s7 + h5 * s6 + h6 * s5 + h7 * s4 + h8 * s3 + h9 * s2;
    const d2 = h0 * r2 + h1 * r1 + h2 * r0 + h3 * s9 + h4 * s8 + h5 * s7 + h6 * s6 + h7 * s5 + h8 * s4 + h9 * s3;
    const d3 = h0 * r3 + h1 * r2 + h2 * r1 + h3 * r0 + h4 * s9 + h5 * s8 + h6 * s7 + h7 * s6 + h8 * s5 + h9 * s4;
    const d4 = h0 * r4 + h1 * r3 + h2 * r2 + h3 * r1 + h4 * r0 + h5 * s9 + h6 * s8 + h7 * s7 + h8 * s6 + h9 * s5;
    const d5 = h0 * r5 + h1 * r4 + h2 * r3 + h3 * r2 + h4 * r1 + h5 * r0 + h6 * s9 + h7 * s8 + h8 * s7 + h9 * s6;
    const d6 = h0 * r6 + h1 * r5 + h2 * r4 + h3 * r3 + h4 * r2 + h5 * r1 + h6 * r0 + h7 * s9 + h8 * s8 + h9 * s7;
    const d7 = h0 * r7 + h1 * r6 + h2 * r5 + h3 * r4 + h4 * r3 + h5 * r2 + h6 * r1 + h7 * r0 + h8 * s9 + h9 * s8;
    const d8 = h0 * r8 + h1 * r7 + h2 * r6 + h3 * r5 + h4 * r4 + h5 * r3 + h6 * r2 + h7 * r1 + h8 * r0 + h9 * s9;
    const d9 = h0 * r9 + h1 * r8 + h2 * r7 + h3 * r6 + h4 * r5 + h5 * r4 + h6 * r3 + h7 * r2 + h8 * r1 + h9 * r0;

    let c = Math.floor(d0 / 8192);
    h0 = d0 - c * 8192;
    const t1 = d1 + c;
    c = Math.floor(t1 / 8192);
    h1 = t1 - c * 8192;
    const t2 = d2 + c;
    c = Math.floor(t2 / 8192);
    h2 = t2 - c * 8192;
    const t3 = d3 + c;
    c = Math.floor(t3 / 8192);
    h3 = t3 - c * 8192;
    const t4 = d4 + c;
    c = Math.floor(t4 / 8192);
    h4 = t4 - c * 8192;
    const t5 = d5 + c;
    c = Math.floor(t5 / 8192);
    h5 = t5 - c * 8192;
    const t6 = d6 + c;
    c = Math.floor(t6 / 8192);
    h6 = t6 - c * 8192;
    const t7 = d7 + c;
    c = Math.floor(t7 / 8192);
    h7 = t7 - c * 8192;
    const t8 = d8 + c;
    c = Math.floor(t8 / 8192);
    h8 = t8 - c * 8192;
    const t9 = d9 + c;
    c = Math.floor(t9 / 8192);
    h9 = t9 - c * 8192;

    h0 += c * 5;
    c = h0 >>> 13;
    h0 &= 0x1fff;
    h1 += c;

    offset += 16;
  }

  let c = h1 >>> 13;
  h1 &= 0x1fff;
  h2 += c;
  c = h2 >>> 13;
  h2 &= 0x1fff;
  h3 += c;
  c = h3 >>> 13;
  h3 &= 0x1fff;
  h4 += c;
  c = h4 >>> 13;
  h4 &= 0x1fff;
  h5 += c;
  c = h5 >>> 13;
  h5 &= 0x1fff;
  h6 += c;
  c = h6 >>> 13;
  h6 &= 0x1fff;
  h7 += c;
  c = h7 >>> 13;
  h7 &= 0x1fff;
  h8 += c;
  c = h8 >>> 13;
  h8 &= 0x1fff;
  h9 += c;
  c = h9 >>> 13;
  h9 &= 0x1fff;
  h0 += c * 5;
  c = h0 >>> 13;
  h0 &= 0x1fff;
  h1 += c;

  // Final conditional subtraction of p = 2^130 - 5
  let g0 = h0 + 5;
  c = g0 >>> 13;
  g0 &= 0x1fff;
  let g1 = h1 + c;
  c = g1 >>> 13;
  g1 &= 0x1fff;
  let g2 = h2 + c;
  c = g2 >>> 13;
  g2 &= 0x1fff;
  let g3 = h3 + c;
  c = g3 >>> 13;
  g3 &= 0x1fff;
  let g4 = h4 + c;
  c = g4 >>> 13;
  g4 &= 0x1fff;
  let g5 = h5 + c;
  c = g5 >>> 13;
  g5 &= 0x1fff;
  let g6 = h6 + c;
  c = g6 >>> 13;
  g6 &= 0x1fff;
  let g7 = h7 + c;
  c = g7 >>> 13;
  g7 &= 0x1fff;
  let g8 = h8 + c;
  c = g8 >>> 13;
  g8 &= 0x1fff;
  let g9 = (h9 + c - 8192) | 0;

  const mask = (g9 >>> 31) - 1;
  const nmask = ~mask;
  h0 = (h0 & nmask) | (g0 & mask);
  h1 = (h1 & nmask) | (g1 & mask);
  h2 = (h2 & nmask) | (g2 & mask);
  h3 = (h3 & nmask) | (g3 & mask);
  h4 = (h4 & nmask) | (g4 & mask);
  h5 = (h5 & nmask) | (g5 & mask);
  h6 = (h6 & nmask) | (g6 & mask);
  h7 = (h7 & nmask) | (g7 & mask);
  h8 = (h8 & nmask) | (g8 & mask);
  h9 = (h9 & nmask) | (g9 & mask);

  // Convert 13-bit limbs back to 16 little-endian bytes and add s (oneTimeKey[16..31]) mod 2^128
  const hBytes = new Uint8Array(16);
  hBytes[0] = h0 & 0xff;
  hBytes[1] = ((h0 >>> 8) | (h1 << 5)) & 0xff;
  hBytes[2] = (h1 >>> 3) & 0xff;
  hBytes[3] = ((h1 >>> 11) | (h2 << 2)) & 0xff;
  hBytes[4] = ((h2 >>> 6) | (h3 << 7)) & 0xff;
  hBytes[5] = (h3 >>> 1) & 0xff;
  hBytes[6] = ((h3 >>> 9) | (h4 << 4)) & 0xff;
  hBytes[7] = (h4 >>> 4) & 0xff;
  hBytes[8] = ((h4 >>> 12) | (h5 << 1)) & 0xff;
  hBytes[9] = ((h5 >>> 7) | (h6 << 6)) & 0xff;
  hBytes[10] = (h6 >>> 2) & 0xff;
  hBytes[11] = ((h6 >>> 10) | (h7 << 3)) & 0xff;
  hBytes[12] = (h7 >>> 5) & 0xff;
  hBytes[13] = h8 & 0xff;
  hBytes[14] = ((h8 >>> 8) | (h9 << 5)) & 0xff;
  hBytes[15] = (h9 >>> 3) & 0xff;

  const out = new Uint8Array(16);
  let carry = 0;
  for (let i = 0; i < 16; i++) {
    const sum = hBytes[i] + oneTimeKey[16 + i] + carry;
    out[i] = sum & 0xff;
    carry = sum >>> 8;
  }
  return out;
}

function pad16Length(len: number): number {
  const rem = len & 15;
  return rem === 0 ? 0 : 16 - rem;
}

function buildPoly1305Input(ad: Uint8Array, ciphertext: Uint8Array): Uint8Array {
  const adPad = pad16Length(ad.byteLength);
  const ctPad = pad16Length(ciphertext.byteLength);
  const total = ad.byteLength + adPad + ciphertext.byteLength + ctPad + 16;
  const macData = new Uint8Array(total);
  let pos = 0;
  macData.set(ad, pos);
  pos += ad.byteLength + adPad;
  macData.set(ciphertext, pos);
  pos += ciphertext.byteLength + ctPad;

  const adLenBig = BigInt(ad.byteLength);
  const ctLenBig = BigInt(ciphertext.byteLength);
  macData.set(bigIntToLeBytes(adLenBig, 8), pos);
  macData.set(bigIntToLeBytes(ctLenBig, 8), pos + 8);
  return macData;
}

export function chacha20Poly1305Encrypt(
  key: Uint8Array,
  nonce: Uint8Array,
  ad: Uint8Array,
  plaintext: Uint8Array
): Uint8Array {
  const polyKeyBlock = chacha20Block(key, 0, nonce);
  const otk = polyKeyBlock.subarray(0, 32);
  const ciphertext = chacha20Xor(key, 1, nonce, plaintext);
  const macData = buildPoly1305Input(ad, ciphertext);
  const tag = poly1305Mac(otk, macData);
  const out = new Uint8Array(ciphertext.byteLength + 16);
  out.set(ciphertext, 0);
  out.set(tag, ciphertext.byteLength);
  return out;
}

export function chacha20Poly1305Decrypt(
  key: Uint8Array,
  nonce: Uint8Array,
  ad: Uint8Array,
  ciphertextWithTag: Uint8Array
): Uint8Array | null {
  if (ciphertextWithTag.byteLength < 16) {
    return null;
  }
  const ctLen = ciphertextWithTag.byteLength - 16;
  const ciphertext = ciphertextWithTag.subarray(0, ctLen);
  const providedTag = ciphertextWithTag.subarray(ctLen);
  const polyKeyBlock = chacha20Block(key, 0, nonce);
  const otk = polyKeyBlock.subarray(0, 32);
  const macData = buildPoly1305Input(ad, ciphertext);
  const expectedTag = poly1305Mac(otk, macData);
  if (!constantTimeEqual(providedTag, expectedTag)) {
    return null;
  }
  return chacha20Xor(key, 1, nonce, ciphertext);
}

function modP(x: bigint): bigint {
  const r = x % P25519;
  return r >= 0n ? r : r + P25519;
}

function modPow(base: bigint, exp: bigint, mod: bigint): bigint {
  let result = 1n;
  let b = base % mod;
  let e = exp;
  while (e > 0n) {
    if ((e & 1n) === 1n) {
      result = (result * b) % mod;
    }
    b = (b * b) % mod;
    e >>= 1n;
  }
  return result;
}

export function x25519ScalarMult(scalar: Uint8Array, uBytes: Uint8Array): Uint8Array {
  const k = new Uint8Array(32);
  k.set(scalar.subarray(0, 32), 0);
  k[0] &= 248;
  k[31] &= 127;
  k[31] |= 64;

  const uCopy = new Uint8Array(32);
  uCopy.set(uBytes.subarray(0, 32), 0);
  uCopy[31] &= 127;

  const kInt = leBytesToBigInt(k, 0, 32);
  const x1 = modP(leBytesToBigInt(uCopy, 0, 32));

  let x2 = 1n;
  let z2 = 0n;
  let x3 = x1;
  let z3 = 1n;
  let swap = 0n;

  for (let t = 254; t >= 0; t--) {
    const kt = (kInt >> BigInt(t)) & 1n;
    swap ^= kt;
    if (swap === 1n) {
      const tx = x2;
      x2 = x3;
      x3 = tx;
      const tz = z2;
      z2 = z3;
      z3 = tz;
    }
    swap = kt;

    const A = modP(x2 + z2);
    const AA = modP(A * A);
    const B = modP(x2 - z2);
    const BB = modP(B * B);
    const E = modP(AA - BB);
    const C = modP(x3 + z3);
    const D = modP(x3 - z3);
    const DA = modP(D * A);
    const CB = modP(C * B);
    const sumDaCb = modP(DA + CB);
    const diffDaCb = modP(DA - CB);
    x3 = modP(sumDaCb * sumDaCb);
    z3 = modP(x1 * modP(diffDaCb * diffDaCb));
    x2 = modP(AA * BB);
    z2 = modP(E * modP(AA + modP(A24 * E)));
  }

  if (swap === 1n) {
    const tx = x2;
    x2 = x3;
    x3 = tx;
    const tz = z2;
    z2 = z3;
    z3 = tz;
  }

  const z2Inv = modPow(z2, P25519 - 2n, P25519);
  const result = modP(x2 * z2Inv);
  return bigIntToLeBytes(result, 32);
}

export function x25519GetPublicKey(secretKey: Uint8Array): Uint8Array {
  const basePoint = new Uint8Array(32);
  basePoint[0] = 9;
  return x25519ScalarMult(secretKey, basePoint);
}
