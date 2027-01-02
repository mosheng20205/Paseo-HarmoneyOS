import { pasteboard } from '@kit.BasicServicesKit';
import { NativeImageView } from './NativeImageView';
import {
  ExtractedImageRef,
  extractImageLabel,
  isImageUrlOrPath
} from '../service/NativeImageCacheService';
import { PaseoColors, PaseoRadius } from '../theme/DesignTokens';

/**
 * 纯 ArkUI 原生 Markdown 渲染组件（零 WebView 开销，支持流式增量更新）：
 * 支持标题(#~####)、代码块(``` + 一键复制)、表格(|...|)、引用(> )、图片(![alt](url))、
 * 无序/有序列表、分割线(---)、以及行内 **加粗** / `行内代码` / *斜体* / ~~删除线~~ / [链接](url)。
 */

type MdBlockType = 'paragraph' | 'heading' | 'code' | 'quote' | 'list' | 'table' | 'hr' | 'image';
type MdSpanStyle = 'normal' | 'bold' | 'code' | 'italic' | 'strike' | 'link';

interface ParsedImageToken {
  alt: string;
  url: string;
  endIndex: number;
}

class MdSpan {
  style: MdSpanStyle = 'normal';
  text: string = '';
  url: string = '';
  isImageLink: boolean = false;

  constructor(style: MdSpanStyle, text: string, url: string = '', isImageLink: boolean = false) {
    this.style = style;
    this.text = text;
    this.url = url;
    this.isImageLink = isImageLink;
  }
}

class MdListEntry {
  marker: string = '•';
  spans: Array<MdSpan> = [];
  images: Array<ExtractedImageRef> = [];

  constructor(marker: string, spans: Array<MdSpan>, images: Array<ExtractedImageRef> = []) {
    this.marker = marker;
    this.spans = spans;
    this.images = images;
  }
}

class MdBlock {
  type: MdBlockType = 'paragraph';
  level: number = 0;
  lang: string = '';
  rawText: string = '';
  imageUrl: string = '';
  imageAlt: string = '';
  spans: Array<MdSpan> = [];
  inlineImages: Array<ExtractedImageRef> = [];
  listItems: Array<MdListEntry> = [];
  tableHeaders: Array<string> = [];
  tableRows: Array<Array<string>> = [];

  constructor(type: MdBlockType) {
    this.type = type;
  }
}

function collectImageRefsFromSpans(spans: Array<MdSpan>): Array<ExtractedImageRef> {
  const out: Array<ExtractedImageRef> = [];
  const seen: Set<string> = new Set<string>();
  for (let i = 0; i < spans.length; i++) {
    const sp = spans[i];
    if (sp.isImageLink && sp.url.length > 0) {
      const key = sp.url.trim().toLowerCase();
      if (!seen.has(key)) {
        seen.add(key);
        out.push(new ExtractedImageRef(sp.url, sp.text.length > 0 ? sp.text : extractImageLabel(sp.url)));
      }
    }
  }
  return out;
}

/**
 * 解析从 startIdx 开始的 Markdown 图片语法 ![alt](url) 或 ![alt](<url>)，支持转义字符与可选标题
 */
function parseMarkdownImageAt(input: string, startIdx: number): ParsedImageToken | null {
  const len = input.length;
  if (startIdx + 4 >= len || input.charAt(startIdx) !== '!' || input.charAt(startIdx + 1) !== '[') {
    return null;
  }
  let altEnd = -1;
  let idx = startIdx + 2;
  while (idx < len) {
    const c = input.charAt(idx);
    if (c === '\\' && idx + 1 < len) {
      idx += 2;
      continue;
    }
    if (c === ']') {
      altEnd = idx;
      break;
    }
    if (c === '\n') {
      return null;
    }
    idx += 1;
  }
  if (altEnd < 0 || altEnd + 1 >= len || input.charAt(altEnd + 1) !== '(') {
    return null;
  }

  let urlStart = altEnd + 2;
  while (urlStart < len && input.charAt(urlStart) === ' ') {
    urlStart += 1;
  }
  if (urlStart >= len) {
    return null;
  }

  let url = '';
  let closeParen = -1;

  if (input.charAt(urlStart) === '<') {
    const closeAngle = input.indexOf('>', urlStart + 1);
    if (closeAngle < 0) {
      return null;
    }
    url = input.substring(urlStart + 1, closeAngle).trim();
    let p = closeAngle + 1;
    while (p < len && input.charAt(p) !== ')') {
      if (input.charAt(p) === '\n') {
        return null;
      }
      p += 1;
    }
    if (p >= len) {
      return null;
    }
    closeParen = p;
  } else {
    let p = urlStart;
    let depth = 0;
    while (p < len) {
      const c = input.charAt(p);
      if (c === '\\' && p + 1 < len) {
        p += 2;
        continue;
      }
      if (c === '\n') {
        return null;
      }
      if (c === '(') {
        depth += 1;
      } else if (c === ')') {
        if (depth === 0) {
          closeParen = p;
          break;
        }
        depth -= 1;
      }
      p += 1;
    }
    if (closeParen < 0) {
      return null;
    }
    const rawInside = input.substring(urlStart, closeParen).trim();
    // 去除末尾可选标题（如 url "title" 或 url 'title'）
    const titleQuoteMatch = rawInside.match(/^(.+?)\s+["'][^"']*["']$/);
    url = titleQuoteMatch ? titleQuoteMatch[1].trim() : rawInside;
  }

  if (url.length === 0) {
    return null;
  }
  const rawAlt = input.substring(startIdx + 2, altEnd)
    .replace(/\\\]/g, ']')
    .replace(/\\\\/g, '\\');
  return {
    alt: rawAlt,
    url: url,
    endIndex: closeParen + 1
  };
}

function appendParagraphWithImages(blocks: Array<MdBlock>, rawParagraph: string): void {
  const len = rawParagraph.length;
  let i = 0;
  let textStart = 0;
  let foundAnyImage = false;

  const flushTextSegment = (endIdx: number) => {
    const seg = rawParagraph.substring(textStart, endIdx).trim();
    if (seg.length > 0) {
      const pBlk = new MdBlock('paragraph');
      pBlk.rawText = seg;
      pBlk.spans = parseInlineSpans(seg);
      pBlk.inlineImages = collectImageRefsFromSpans(pBlk.spans);
      blocks.push(pBlk);
    }
  };

  while (i < len) {
    if (rawParagraph.charAt(i) === '!' && i + 1 < len && rawParagraph.charAt(i + 1) === '[') {
      const parsed = parseMarkdownImageAt(rawParagraph, i);
      if (parsed) {
        foundAnyImage = true;
        flushTextSegment(i);
        const imgBlk = new MdBlock('image');
        imgBlk.imageAlt = parsed.alt;
        imgBlk.imageUrl = parsed.url;
        imgBlk.rawText = parsed.url;
        blocks.push(imgBlk);
        i = parsed.endIndex;
        textStart = i;
        continue;
      }
    }
    i += 1;
  }

  if (!foundAnyImage) {
    const blk = new MdBlock('paragraph');
    blk.rawText = rawParagraph;
    blk.spans = parseInlineSpans(rawParagraph);
    blk.inlineImages = collectImageRefsFromSpans(blk.spans);
    blocks.push(blk);
  } else {
    flushTextSegment(len);
  }
}

function parseInlineSpans(input: string): Array<MdSpan> {
  const spans: Array<MdSpan> = [];
  const len = input.length;
  let i = 0;
  let plainStart = 0;

  const flushPlain = (endIdx: number) => {
    if (endIdx > plainStart) {
      spans.push(new MdSpan('normal', input.substring(plainStart, endIdx)));
    }
  };

  while (i < len) {
    const ch = input.charAt(i);

    // 1. 行内代码 `code`
    if (ch === '`') {
      const end = input.indexOf('`', i + 1);
      if (end > i + 1) {
        flushPlain(i);
        spans.push(new MdSpan('code', input.substring(i + 1, end)));
        i = end + 1;
        plainStart = i;
        continue;
      }
    }

    // 2. 加粗 **text** 或 __text__
    if ((ch === '*' && i + 1 < len && input.charAt(i + 1) === '*') ||
      (ch === '_' && i + 1 < len && input.charAt(i + 1) === '_')) {
      const marker = ch === '*' ? '**' : '__';
      const end = input.indexOf(marker, i + 2);
      if (end > i + 2) {
        flushPlain(i);
        spans.push(new MdSpan('bold', input.substring(i + 2, end)));
        i = end + 2;
        plainStart = i;
        continue;
      }
    }

    // 3. 删除线 ~~text~~
    if (ch === '~' && i + 1 < len && input.charAt(i + 1) === '~') {
      const end = input.indexOf('~~', i + 2);
      if (end > i + 2) {
        flushPlain(i);
        spans.push(new MdSpan('strike', input.substring(i + 2, end)));
        i = end + 2;
        plainStart = i;
        continue;
      }
    }

    // 4. 图片语法保护（保留真实 URL 以便点击预览与内嵌缩略图展示）
    if (ch === '!' && i + 1 < len && input.charAt(i + 1) === '[') {
      const imgTok = parseMarkdownImageAt(input, i);
      if (imgTok) {
        flushPlain(i);
        const label = imgTok.alt.length > 0 ? imgTok.alt : extractImageLabel(imgTok.url);
        spans.push(new MdSpan('link', label, imgTok.url, true));
        i = imgTok.endIndex;
        plainStart = i;
        continue;
      }
    }

    // 5. 链接 [label](url)（保留真实 URL，识别图片链接并支持点击直达大图预览）
    if (ch === '[') {
      const closeBracket = input.indexOf(']', i + 1);
      if (closeBracket > i + 1 && closeBracket + 1 < len && input.charAt(closeBracket + 1) === '(') {
        let p = closeBracket + 2;
        let depth = 0;
        let closeParen = -1;
        while (p < len) {
          const c = input.charAt(p);
          if (c === '\n') {
            break;
          }
          if (c === '(') {
            depth += 1;
          } else if (c === ')') {
            if (depth === 0) {
              closeParen = p;
              break;
            }
            depth -= 1;
          }
          p += 1;
        }
        if (closeParen > closeBracket + 2) {
          flushPlain(i);
          const label = input.substring(i + 1, closeBracket);
          let rawUrl = input.substring(closeBracket + 2, closeParen).trim();
          if (rawUrl.startsWith('<') && rawUrl.endsWith('>') && rawUrl.length > 2) {
            rawUrl = rawUrl.substring(1, rawUrl.length - 1).trim();
          } else {
            const titleMatch = rawUrl.match(/^(.+?)\s+["'][^"']*["']$/);
            if (titleMatch && titleMatch[1]) {
              rawUrl = titleMatch[1].trim();
            }
          }
          spans.push(new MdSpan('link', label, rawUrl, isImageUrlOrPath(rawUrl)));
          i = closeParen + 1;
          plainStart = i;
          continue;
        }
      }
    }

    // 5. 斜体 *text*（排除前后空格防止误伤乘号）
    if (ch === '*' && i + 1 < len && input.charAt(i + 1) !== ' ' && input.charAt(i + 1) !== '*') {
      const end = input.indexOf('*', i + 1);
      if (end > i + 1 && input.charAt(end - 1) !== ' ') {
        flushPlain(i);
        spans.push(new MdSpan('italic', input.substring(i + 1, end)));
        i = end + 1;
        plainStart = i;
        continue;
      }
    }

    i += 1;
  }

  flushPlain(len);
  if (spans.length === 0) {
    spans.push(new MdSpan('normal', input));
  }
  return spans;
}

function splitTableRow(line: string): Array<string> {
  let trimmed = line.trim();
  if (trimmed.startsWith('|')) {
    trimmed = trimmed.substring(1);
  }
  if (trimmed.endsWith('|')) {
    trimmed = trimmed.substring(0, trimmed.length - 1);
  }
  const raw = trimmed.split('|');
  const cells: Array<string> = [];
  for (let i = 0; i < raw.length; i++) {
    cells.push(raw[i].trim());
  }
  return cells;
}

function isTableSeparatorLine(line: string): boolean {
  const trimmed = line.trim();
  if (trimmed.indexOf('-') < 0 || trimmed.indexOf('|') < 0) {
    return false;
  }
  return /^\|?[\s:|-]+\|?$/.test(trimmed);
}

function isHorizontalRule(line: string): boolean {
  const t = line.trim();
  return t === '---' || t === '***' || t === '___' || /^(-{3,}|\*{3,}|_{3,})$/.test(t);
}

function parseListLine(line: string): MdListEntry | null {
  const unordered = line.match(/^\s*[-*•]\s+(.+)$/);
  if (unordered) {
    const spans = parseInlineSpans(unordered[1]);
    return new MdListEntry('•', spans, collectImageRefsFromSpans(spans));
  }
  const ordered = line.match(/^\s*(\d+\.)\s+(.+)$/);
  if (ordered) {
    const spans = parseInlineSpans(ordered[2]);
    return new MdListEntry(ordered[1], spans, collectImageRefsFromSpans(spans));
  }
  return null;
}

function parseMarkdownBlocks(markdown: string): Array<MdBlock> {
  const blocks: Array<MdBlock> = [];
  if (!markdown || markdown.length === 0) {
    return blocks;
  }
  const lines = markdown.replace(/\r\n/g, '\n').split('\n');
  let i = 0;
  const total = lines.length;

  while (i < total) {
    const line = lines[i];
    const trimmed = line.trim();

    if (trimmed.length === 0) {
      i += 1;
      continue;
    }

    // 1. 围栏代码块 ```lang
    if (trimmed.startsWith('```')) {
      const lang = trimmed.substring(3).trim();
      const codeLines: Array<string> = [];
      i += 1;
      while (i < total && !lines[i].trim().startsWith('```')) {
        codeLines.push(lines[i]);
        i += 1;
      }
      if (i < total && lines[i].trim().startsWith('```')) {
        i += 1;
      }
      const blk = new MdBlock('code');
      blk.lang = lang.length > 0 ? lang : 'code';
      blk.rawText = codeLines.join('\n');
      blocks.push(blk);
      continue;
    }

    // 2. 分割线
    if (isHorizontalRule(trimmed)) {
      blocks.push(new MdBlock('hr'));
      i += 1;
      continue;
    }

    // 3. 标题 # ~ ####
    const headingMatch = trimmed.match(/^(#{1,4})\s+(.+)$/);
    if (headingMatch) {
      const blk = new MdBlock('heading');
      blk.level = headingMatch[1].length;
      blk.rawText = headingMatch[2];
      blk.spans = parseInlineSpans(headingMatch[2]);
      blocks.push(blk);
      i += 1;
      continue;
    }

    // 4. 表格（当前行含 | 且下一行是分隔行）
    if (trimmed.indexOf('|') >= 0 && i + 1 < total && isTableSeparatorLine(lines[i + 1])) {
      const blk = new MdBlock('table');
      blk.tableHeaders = splitTableRow(trimmed);
      i += 2;
      while (i < total) {
        const rowLine = lines[i].trim();
        if (rowLine.length === 0 || rowLine.indexOf('|') < 0) {
          break;
        }
        blk.tableRows.push(splitTableRow(rowLine));
        i += 1;
      }
      blocks.push(blk);
      continue;
    }

    // 5. 引用块 >
    if (trimmed.startsWith('>')) {
      const quoteLines: Array<string> = [];
      while (i < total && lines[i].trim().startsWith('>')) {
        const q = lines[i].trim().replace(/^>\s?/, '');
        quoteLines.push(q);
        i += 1;
      }
      const blk = new MdBlock('quote');
      blk.rawText = quoteLines.join('\n');
      blk.spans = parseInlineSpans(blk.rawText);
      blk.inlineImages = collectImageRefsFromSpans(blk.spans);
      blocks.push(blk);
      continue;
    }

    // 6. 列表
    const firstList = parseListLine(line);
    if (firstList) {
      const blk = new MdBlock('list');
      blk.listItems.push(firstList);
      i += 1;
      while (i < total) {
        const nextList = parseListLine(lines[i]);
        if (!nextList) {
          break;
        }
        blk.listItems.push(nextList);
        i += 1;
      }
      blocks.push(blk);
      continue;
    }

    // 7. 独立图片行 ![alt](url)
    if (trimmed.startsWith('![')) {
      const parsedImg = parseMarkdownImageAt(trimmed, 0);
      if (parsedImg && parsedImg.endIndex === trimmed.length) {
        const imgBlk = new MdBlock('image');
        imgBlk.imageAlt = parsedImg.alt;
        imgBlk.imageUrl = parsedImg.url;
        imgBlk.rawText = parsedImg.url;
        blocks.push(imgBlk);
        i += 1;
        continue;
      }
    }

    // 8. 普通段落（合并相邻普通行，并拆分其中的 Markdown 图片）
    const paraLines: Array<string> = [line];
    i += 1;
    while (i < total) {
      const nextLine = lines[i];
      const nextTrim = nextLine.trim();
      if (
        nextTrim.length === 0 ||
        nextTrim.startsWith('```') ||
        nextTrim.startsWith('>') ||
        nextTrim.startsWith('![') ||
        isHorizontalRule(nextTrim) ||
        /^#{1,4}\s+/.test(nextTrim) ||
        parseListLine(nextLine) !== null ||
        (nextTrim.indexOf('|') >= 0 && i + 1 < total && isTableSeparatorLine(lines[i + 1]))
      ) {
        break;
      }
      paraLines.push(nextLine);
      i += 1;
    }
    appendParagraphWithImages(blocks, paraLines.join('\n'));
  }

  return blocks;
}

@Component
export struct NativeMarkdownView {
  @Prop content: string = '';
  @Prop workspaceRoot: string = '';
  onImageClick: (uri: string, alt: string) => void = (_uri: string, _alt: string) => {};
  onImageSourceClick: (source: string, alt: string) => void = (_source: string, _alt: string) => {};

  private handleLinkSpanClick(sp: MdSpan): void {
    if (sp.url.length === 0) {
      return;
    }
    if (sp.isImageLink || isImageUrlOrPath(sp.url)) {
      this.onImageSourceClick(sp.url, sp.text.length > 0 ? sp.text : extractImageLabel(sp.url));
      return;
    }
    // 非图片链接（如源码路径）点击复制路径，便于查阅
    try {
      const cleanPath = sp.url.replace(/^file:\/\/\/+/i, '');
      const data = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, cleanPath);
      pasteboard.getSystemPasteboard().setData(data).then(() => {
        try {
          this.getUIContext().getPromptAction().showToast({
            message: `已复制路径：${sp.text}`,
            duration: 1600
          });
        } catch (_e) {
          // ignore
        }
      });
    } catch (_e) {
      // ignore
    }
  }

  private copyCode(code: string): void {
    try {
      const data = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, code);
      pasteboard.getSystemPasteboard().setData(data).then(() => {
        try {
          this.getUIContext().getPromptAction().showToast({ message: '代码已复制', duration: 1500 });
        } catch (_e) {
          // ignore
        }
      });
    } catch (_e) {
      // ignore
    }
  }

  private getHeadingFontSize(level: number): number {
    if (level === 1) {
      return 19;
    }
    if (level === 2) {
      return 17;
    }
    if (level === 3) {
      return 16;
    }
    return 15;
  }

  @Builder
  private renderRichText(spans: Array<MdSpan>, baseFontSize: number, baseColor: string, isBoldDefault: boolean = false) {
    Text() {
      ForEach(spans, (sp: MdSpan) => {
        if (sp.style === 'bold') {
          Span(sp.text)
            .fontSize(baseFontSize)
            .fontWeight(FontWeight.Bold)
            .fontColor('#FFFFFF')
        } else if (sp.style === 'code') {
          Span(` ${sp.text} `)
            .fontSize(Math.max(12, baseFontSize - 1))
            .fontFamily('monospace')
            .fontColor(PaseoColors.TEAL_TEXT)
            .textBackgroundStyle({ color: PaseoColors.BG_CARD_ELEVATED, radius: 5 })
        } else if (sp.style === 'italic') {
          Span(sp.text)
            .fontSize(baseFontSize)
            .fontStyle(FontStyle.Italic)
            .fontColor(PaseoColors.TEXT_SECONDARY)
        } else if (sp.style === 'strike') {
          Span(sp.text)
            .fontSize(baseFontSize)
            .fontColor(PaseoColors.TEXT_MUTED)
            .decoration({ type: TextDecorationType.LineThrough, color: PaseoColors.TEXT_MUTED })
        } else if (sp.style === 'link') {
          Span(sp.text)
            .fontSize(baseFontSize)
            .fontColor(sp.isImageLink ? PaseoColors.TEAL : PaseoColors.ACCENT)
            .decoration({ type: TextDecorationType.Underline, color: sp.isImageLink ? PaseoColors.TEAL : PaseoColors.ACCENT })
            .onClick(() => {
              this.handleLinkSpanClick(sp);
            })
        } else {
          Span(sp.text)
            .fontSize(baseFontSize)
            .fontWeight(isBoldDefault ? FontWeight.Bold : FontWeight.Normal)
            .fontColor(baseColor)
        }
      }, (sp: MdSpan, idx: number) => `${idx}_${sp.style}_${sp.text.length}`)
    }
    .lineHeight(baseFontSize + 8)
    .width('100%')
    .copyOption(CopyOptions.LocalDevice)
  }

  @Builder
  private renderInlineImageGallery(images: Array<ExtractedImageRef>, keyPrefix: string) {
    if (images.length === 1) {
      NativeImageView({
        source: images[0].url,
        alt: images[0].alt,
        workspaceRoot: this.workspaceRoot,
        compact: false,
        onPreview: (uri: string, alt: string) => {
          this.onImageClick(uri, alt);
        }
      })
        .margin({ top: 6 })
    } else if (images.length > 1) {
      Scroll() {
        Row({ space: 8 }) {
          ForEach(images, (img: ExtractedImageRef, iIdx: number) => {
            Column({ space: 4 }) {
              NativeImageView({
                source: img.url,
                alt: img.alt,
                workspaceRoot: this.workspaceRoot,
                compact: true,
                onPreview: (uri: string, alt: string) => {
                  this.onImageClick(uri, alt);
                }
              })
              Text(img.alt)
                .fontSize(10)
                .fontColor(PaseoColors.TEXT_MUTED)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .width(108)
            }
            .alignItems(HorizontalAlign.Start)
          }, (img: ExtractedImageRef, iIdx: number) => `${keyPrefix}_img_${iIdx}_${img.url}`)
        }
      }
      .scrollable(ScrollDirection.Horizontal)
      .scrollBar(BarState.Off)
      .align(Alignment.Start)
      .width('100%')
      .margin({ top: 6 })
    }
  }

  build() {
    Column({ space: 8 }) {
      ForEach(parseMarkdownBlocks(this.content), (blk: MdBlock, idx: number) => {
        if (blk.type === 'heading') {
          Row() {
            this.renderRichText(blk.spans, this.getHeadingFontSize(blk.level), PaseoColors.TEXT_PRIMARY, true)
          }
          .width('100%')
          .padding({ top: idx > 0 ? 4 : 0 })
        } else if (blk.type === 'code') {
          Column({ space: 0 }) {
            Row() {
              Text(blk.lang)
                .fontSize(11)
                .fontFamily('monospace')
                .fontColor(PaseoColors.TEXT_SUBTLE)
              Blank()
              Row({ space: 4 }) {
                SymbolGlyph($r('sys.symbol.rectangle_on_rectangle'))
                  .fontSize(11)
                  .fontColor([PaseoColors.ACCENT])
                Text('复制')
                  .fontSize(11)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(PaseoColors.ACCENT)
              }
              .padding({ left: 9, right: 9, top: 3, bottom: 3 })
              .borderRadius(PaseoRadius.PILL)
              .backgroundColor(PaseoColors.BG_CARD_ELEVATED)
              .onClick(() => {
                this.copyCode(blk.rawText);
              })
            }
            .width('100%')
            .padding({ left: 12, right: 10, top: 7, bottom: 7 })
            .backgroundColor(PaseoColors.BG_CARD_SUBTLE)
            .border({ width: { bottom: 0.5 }, color: PaseoColors.SEPARATOR })

            Scroll() {
              Text(blk.rawText)
                .fontSize(12.5)
                .fontFamily('monospace')
                .lineHeight(19)
                .fontColor(PaseoColors.TEXT_SECONDARY)
                .padding(12)
                .copyOption(CopyOptions.LocalDevice)
            }
            .scrollable(ScrollDirection.Horizontal)
            .scrollBar(BarState.Off)
            .width('100%')
          }
          .width('100%')
          .borderRadius(PaseoRadius.MD)
          .clip(true)
          .backgroundColor(PaseoColors.BG_CODE)
          .border({ width: 0.5, color: PaseoColors.BORDER_SUBTLE })
        } else if (blk.type === 'quote') {
          Row({ space: 10 }) {
            Row()
              .width(3)
              .backgroundColor(PaseoColors.ACCENT)
              .borderRadius(2)
              .constraintSize({ minHeight: 20 })
            Column({ space: 4 }) {
              this.renderRichText(blk.spans, 14, PaseoColors.TEXT_SECONDARY)
              if (blk.inlineImages.length > 0) {
                this.renderInlineImageGallery(blk.inlineImages, `q_${idx}`)
              }
            }
            .layoutWeight(1)
          }
          .width('100%')
          .alignItems(VerticalAlign.Top)
          .padding({ left: 10, right: 12, top: 8, bottom: 8 })
          .borderRadius(PaseoRadius.SM)
          .backgroundColor(PaseoColors.BG_CARD_SUBTLE)
        } else if (blk.type === 'list') {
          Column({ space: 6 }) {
            ForEach(blk.listItems, (entry: MdListEntry, liIdx: number) => {
              Row({ space: 6 }) {
                Text(entry.marker)
                  .fontSize(14)
                  .fontWeight(FontWeight.Bold)
                  .fontColor(PaseoColors.ACCENT)
                  .margin({ top: 1 })
                Column({ space: 2 }) {
                  this.renderRichText(entry.spans, 14.5, PaseoColors.TEXT_PRIMARY)
                  if (entry.images.length > 0) {
                    this.renderInlineImageGallery(entry.images, `li_${idx}_${liIdx}`)
                  }
                }
                .alignItems(HorizontalAlign.Start)
                .layoutWeight(1)
              }
              .width('100%')
              .alignItems(VerticalAlign.Top)
              .padding({ left: 4 })
            }, (entry: MdListEntry, liIdx: number) => `${idx}_li_${liIdx}_${entry.spans.length}_${entry.images.length}`)
          }
          .width('100%')
        } else if (blk.type === 'table') {
          Scroll() {
            Column({ space: 0 }) {
              Row({ space: 0 }) {
                ForEach(blk.tableHeaders, (head: string, hIdx: number) => {
                  Text(head)
                    .fontSize(12)
                    .fontWeight(FontWeight.Bold)
                    .fontColor(PaseoColors.TEXT_PRIMARY)
                    .constraintSize({ minWidth: 88, maxWidth: 200 })
                    .padding({ left: 10, right: 10, top: 8, bottom: 8 })
                }, (head: string, hIdx: number) => `${idx}_th_${hIdx}`)
              }
              .backgroundColor(PaseoColors.BG_CARD_ELEVATED)

              ForEach(blk.tableRows, (row: Array<string>, rIdx: number) => {
                Row({ space: 0 }) {
                  ForEach(row, (cell: string, cIdx: number) => {
                    Text(cell)
                      .fontSize(12)
                      .fontColor(PaseoColors.TEXT_SECONDARY)
                      .constraintSize({ minWidth: 88, maxWidth: 200 })
                      .padding({ left: 10, right: 10, top: 7, bottom: 7 })
                  }, (cell: string, cIdx: number) => `${idx}_td_${rIdx}_${cIdx}`)
                }
                .backgroundColor(rIdx % 2 === 0 ? PaseoColors.BG_CODE : PaseoColors.BG_CARD_SUBTLE)
                .border({ width: { top: 0.5 }, color: PaseoColors.SEPARATOR })
              }, (row: Array<string>, rIdx: number) => `${idx}_tr_${rIdx}`)
            }
            .borderRadius(PaseoRadius.SM)
            .clip(true)
            .border({ width: 0.5, color: PaseoColors.BORDER_DEFAULT })
          }
          .scrollable(ScrollDirection.Horizontal)
          .scrollBar(BarState.Off)
          .width('100%')
        } else if (blk.type === 'image') {
          NativeImageView({
            source: blk.imageUrl,
            alt: blk.imageAlt,
            workspaceRoot: this.workspaceRoot,
            compact: false,
            onPreview: (uri: string, alt: string) => {
              this.onImageClick(uri, alt);
            }
          })
        } else if (blk.type === 'hr') {
          Divider()
            .color(PaseoColors.SEPARATOR)
            .opacity(0.65)
            .strokeWidth(0.5)
            .margin({ top: 4, bottom: 4 })
        } else {
          Column({ space: 2 }) {
            this.renderRichText(blk.spans, 15.5, PaseoColors.TEXT_PRIMARY)
            if (blk.inlineImages.length > 0) {
              this.renderInlineImageGallery(blk.inlineImages, `p_${idx}`)
            }
          }
          .width('100%')
          .alignItems(HorizontalAlign.Start)
        }
      }, (blk: MdBlock, idx: number) => `${idx}_${blk.type}_${blk.rawText.length}_${blk.imageUrl}_${blk.inlineImages.length}_${blk.listItems.length}_${blk.tableRows.length}`)
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }
}
