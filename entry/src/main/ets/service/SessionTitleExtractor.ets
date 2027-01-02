/**
 * 会话简短中文标题提取器（纯鸿蒙客户端本地实现）
 *
 * 目标：
 * 1. 识别服务端回退的通用分支名/占位名（如 main / master / branch 名），避免直接显示为会话标题。
 * 2. 从用户首条指令中清洗噪声并提炼核心意图，输出简短自然的中文会话目的（约 4~12 个汉字宽度）。
 */

const GENERIC_WORKSPACE_NAMES: Array<string> = [
  'main',
  'master',
  'dev',
  'develop',
  'head',
  'detached',
  'default',
  'trunk',
  'origin/main',
  'origin/master',
  'workspace',
  'untitled',
  'unassigned'
];

const PURE_GREETINGS: Array<string> = [
  '你好',
  '您好',
  '嗨',
  '哈喽',
  '在吗',
  '在不在',
  'hello',
  'hi',
  'hey',
  'yo',
  'test',
  '测试'
];

const LEADING_FILLER_PREFIXES: Array<string> = [
  '请帮我看一下',
  '请帮我看看',
  '请帮我查一下',
  '请帮我查下',
  '请帮我检查一下',
  '请帮我检查下',
  '请帮我把',
  '请帮我将',
  '请帮我',
  '帮我把',
  '帮我将',
  '帮我看看',
  '帮我看一下',
  '帮我看下',
  '帮我查一下',
  '帮我查下',
  '帮我检查一下',
  '帮我检查下',
  '帮我',
  '麻烦帮我看一下',
  '麻烦帮我',
  '麻烦你帮我',
  '麻烦把',
  '麻烦你',
  '麻烦',
  '辛苦帮我',
  '辛苦你',
  '辛苦',
  '可不可以帮我',
  '可以帮我把',
  '可以帮我',
  '能不能帮我',
  '能否帮我',
  '请问一下',
  '请问',
  '请你把',
  '请你',
  '请把',
  '请将',
  '请',
  '我想要把',
  '我想要',
  '我想把',
  '我想',
  '我需要把',
  '我需要',
  '我要把',
  '我要',
  '希望能够',
  '希望能',
  '希望',
  '能不能',
  '能否',
  '可不可以',
  '可以',
  '而是把',
  '而是要',
  '而是',
  '最好能',
  '最好是',
  '最好',
  '然后把',
  '然后',
  '顺便把',
  '顺便',
  '另外把',
  '另外',
  '但是这个',
  '但是',
  '不过',
  '可是',
  '就是说',
  '就是',
  '其实',
  '看一下',
  '看下',
  '查一下',
  '查下',
  '现在',
  '目前',
  '当前',
  '今天',
  '刚刚',
  '刚才',
  '你好',
  '您好',
  '这里面',
  '这里',
  '这个',
  '那个',
  '把',
  '将',
  '给',
  '对'
];

const TRAILING_FILLER_SUFFIXES: Array<string> = [
  '的问题',
  '问题',
  '的功能',
  '功能',
  '的情况',
  '一下吧',
  '一下吗',
  '一下呢',
  '一下子',
  '一下',
  '一点吧',
  '一点儿',
  '一点',
  '看看吧',
  '看看',
  '好不好',
  '可以吗',
  '行不行',
  '行吗',
  '谢谢啦',
  '谢谢你',
  '谢谢',
  '感谢',
  '吧',
  '吗',
  '呢',
  '呀',
  '啊',
  '啦',
  '哦',
  '嘛',
  '了'
];

const INTENT_ACTION_VERBS: Array<string> = [
  '修复',
  '解决',
  '排查',
  '定位',
  '调试',
  '优化',
  '重构',
  '改造',
  '升级',
  '更新',
  '新增',
  '添加',
  '加上',
  '加入',
  '增加',
  '实现',
  '开发',
  '创建',
  '新建',
  '生成',
  '提取',
  '总结',
  '概括',
  '显示',
  '展示',
  '隐藏',
  '修改',
  '调整',
  '更改',
  '替换',
  '改为',
  '改成',
  '移除',
  '删除',
  '去掉',
  '清理',
  '清空',
  '支持',
  '适配',
  '接入',
  '集成',
  '同步',
  '迁移',
  '部署',
  '构建',
  '打包',
  '编译',
  '推送',
  '安装',
  '测试',
  '验证',
  '检查',
  '审查',
  '分析',
  '对比',
  '整理',
  '编写',
  '补充',
  '设计',
  '规划',
  '导出',
  '导入',
  '翻译',
  '压缩',
  '加速',
  '缓存',
  '拦截',
  '解析',
  '渲染',
  '美化',
  '重命名',
  '命名',
  '归档',
  '置顶',
  '分叉',
  '重连',
  '连接',
  '登录',
  '刷写',
  '抓取',
  '逆向',
  '抓包',
  '配置',
  '启动',
  '关闭',
  '开启',
  '切换'
];

const META_CONSTRAINT_MARKERS: Array<string> = [
  '先不要修改',
  '先别修改',
  '先不要改',
  '先别改',
  '不要修改代码',
  '不要改代码',
  '别改代码',
  '不要改动',
  '先不动代码',
  '告诉我你的理解',
  '说说你的理解',
  '先说说思路',
  '先给方案',
  '先出方案',
  '不需要写代码',
  '先不要执行',
  '先不要动手',
  '谢谢',
  '麻烦了'
];

const NEGATIVE_SYMPTOM_PREFIXES: Array<string> = [
  '不要显示',
  '不想显示',
  '别显示',
  '不能显示',
  '不应该显示',
  '不希望'
];

const SECONDARY_SPLIT_VERBS: Array<string> = [
  '显示',
  '展示',
  '同时',
  '并且',
  '顺便',
  '避免',
  '防止',
  '确保',
  '保证',
  '用来',
  '用于',
  '方便'
];

const EN_ACTION_MAP: Array<Array<string>> = [
  ['fix', '修复'],
  ['bugfix', '修复'],
  ['hotfix', '修复'],
  ['debug', '排查'],
  ['diagnose', '诊断'],
  ['investigate', '排查'],
  ['troubleshoot', '排查'],
  ['resolve', '解决'],
  ['repair', '修复'],
  ['add', '新增'],
  ['implement', '实现'],
  ['create', '创建'],
  ['build', '构建'],
  ['support', '支持'],
  ['introduce', '引入'],
  ['enable', '开启'],
  ['disable', '关闭'],
  ['refactor', '重构'],
  ['rewrite', '重写'],
  ['simplify', '简化'],
  ['clean', '清理'],
  ['cleanup', '清理'],
  ['optimize', '优化'],
  ['improve', '优化'],
  ['enhance', '增强'],
  ['speed', '加速'],
  ['update', '更新'],
  ['upgrade', '升级'],
  ['migrate', '迁移'],
  ['sync', '同步'],
  ['remove', '移除'],
  ['delete', '删除'],
  ['drop', '移除'],
  ['check', '检查'],
  ['inspect', '检查'],
  ['analyze', '分析'],
  ['analyse', '分析'],
  ['explain', '解析'],
  ['review', '审查'],
  ['audit', '审计'],
  ['compare', '对比'],
  ['test', '测试'],
  ['verify', '验证'],
  ['deploy', '部署'],
  ['release', '发布'],
  ['publish', '发布'],
  ['design', '设计'],
  ['plan', '规划'],
  ['search', '检索'],
  ['find', '查找'],
  ['extract', '提取'],
  ['generate', '生成'],
  ['rename', '重命名'],
  ['format', '格式化'],
  ['translate', '翻译'],
  ['export', '导出'],
  ['import', '导入'],
  ['setup', '配置'],
  ['configure', '配置']
];

const EN_NOUN_MAP: Array<Array<string>> = [
  ['session', '会话'],
  ['sessions', '会话'],
  ['workspace', '工作区'],
  ['workspaces', '工作区'],
  ['title', '标题'],
  ['name', '命名'],
  ['naming', '命名'],
  ['login', '登录'],
  ['auth', '鉴权'],
  ['authentication', '鉴权'],
  ['permission', '权限'],
  ['permissions', '权限'],
  ['timeout', '超时'],
  ['crash', '崩溃'],
  ['error', '报错'],
  ['errors', '报错'],
  ['bug', '问题'],
  ['issue', '问题'],
  ['network', '网络'],
  ['reconnect', '重连'],
  ['connection', '连接'],
  ['websocket', '连接'],
  ['relay', '中继'],
  ['cache', '缓存'],
  ['ui', '界面'],
  ['layout', '布局'],
  ['scroll', '滚动'],
  ['scrolling', '滚动'],
  ['theme', '主题'],
  ['dark', '暗黑'],
  ['mode', '模式'],
  ['chat', '聊天'],
  ['message', '消息'],
  ['messages', '消息'],
  ['notification', '通知'],
  ['notifications', '通知'],
  ['settings', '设置'],
  ['setting', '设置'],
  ['config', '配置'],
  ['search', '搜索'],
  ['upload', '上传'],
  ['download', '下载'],
  ['image', '图片'],
  ['images', '图片'],
  ['file', '文件'],
  ['files', '文件'],
  ['branch', '分支'],
  ['worktree', '工作树'],
  ['performance', '性能'],
  ['memory', '内存'],
  ['style', '样式'],
  ['icon', '图标'],
  ['button', '按钮'],
  ['list', '列表'],
  ['page', '页面'],
  ['modal', '弹窗'],
  ['dialog', '弹窗'],
  ['sheet', '面板'],
  ['log', '日志'],
  ['logs', '日志'],
  ['api', '接口'],
  ['token', '令牌'],
  ['unit', '单元'],
  ['test', '测试'],
  ['tests', '测试'],
  ['build', '构建'],
  ['script', '脚本'],
  ['plugin', '插件'],
  ['agent', 'Agent'],
  ['toggle', '开关'],
  ['switch', '切换'],
  ['archive', '归档'],
  ['pin', '置顶'],
  ['fork', '分叉'],
  ['handshake', '握手'],
  ['markdown', 'Markdown'],
  ['harmonyos', '鸿蒙'],
  ['ohos', '鸿蒙']
];

const EN_STOP_WORDS: Array<string> = [
  'the', 'a', 'an', 'in', 'on', 'at', 'to', 'for', 'of', 'with', 'from', 'by', 'as',
  'is', 'are', 'was', 'were', 'be', 'been', 'being', 'do', 'does', 'did',
  'can', 'could', 'would', 'should', 'will', 'may', 'might', 'must',
  'please', 'help', 'me', 'us', 'my', 'our', 'your', 'this', 'that', 'these', 'those',
  'it', 'its', 'when', 'where', 'how', 'why', 'what', 'which', 'who',
  'and', 'or', 'but', 'not', 'no', 'into', 'out', 'up', 'down', 'about', 'after', 'before',
  'only', 'just', 'also', 'still', 'always', 'never', 'some', 'any', 'all', 'work', 'working'
];

const CODE_FILE_EXTENSIONS: Array<string> = [
  '.ets', '.ts', '.tsx', '.js', '.jsx', '.mjs', '.cjs',
  '.py', '.java', '.kt', '.swift', '.go', '.rs', '.cpp', '.c', '.h',
  '.json', '.json5', '.yaml', '.yml', '.toml', '.md', '.txt', '.html', '.css'
];

class ScoredClause {
  text: string = '';
  score: number = 0;
  order: number = 0;

  constructor(text: string, score: number, order: number) {
    this.text = text;
    this.score = score;
    this.order = order;
  }
}

/**
 * 判断工作区名称是否为未命名的通用回退值（如 Git 分支名 main / master 或与 branch 完全相同）
 */
export function isGenericWorkspaceName(name: string, branch: string = ''): boolean {
  const trimmedName = name.trim();
  if (trimmedName.length === 0) {
    return true;
  }
  const lowerName = trimmedName.toLowerCase();
  const lowerBranch = branch.trim().toLowerCase();
  if (lowerBranch.length > 0 && lowerName === lowerBranch) {
    return true;
  }
  for (let i = 0; i < GENERIC_WORKSPACE_NAMES.length; i++) {
    if (lowerName === GENERIC_WORKSPACE_NAMES[i]) {
      return true;
    }
  }
  return false;
}

/**
 * 从用户首条任务指令或附件信息中提炼简短中文会话目的（约 4~12 个汉字宽度）。
 * 无法提取有效语义时返回空字符串，由调用方决定是否使用占位名「新会话」。
 */
export function extractShortChineseSessionTitle(
  rawText: string,
  maxUnits: number = 12,
  hasFork: boolean = false,
  hasImage: boolean = false,
  firstFileName: string = ''
): string {
  const sanitized = preprocessRawPrompt(rawText);
  if (sanitized.length === 0) {
    return extractAttachmentFallbackTitle(hasFork, hasImage, firstFileName);
  }

  // 处理斜杠命令前缀（例如 /plan /review /commit）
  const slashResult = handleSlashCommand(sanitized, maxUnits);
  if (slashResult.handled) {
    return slashResult.title;
  }

  // 纯寒暄判断
  const compactLower = sanitized.replace(/[\s，。！？,.!?~～]+/g, '').toLowerCase();
  for (let i = 0; i < PURE_GREETINGS.length; i++) {
    if (compactLower === PURE_GREETINGS[i]) {
      if (compactLower === 'test' || compactLower === '测试') {
        return '测试会话';
      }
      return '日常对话';
    }
  }

  // 若整段文本完全不含中文，走英文指令转简短中文标题路线
  if (!containsChinese(sanitized)) {
    const enTitle = extractChineseTitleFromEnglish(sanitized, maxUnits);
    if (enTitle.length > 0) {
      return enTitle;
    }
    return clampByVisualWidth(sanitized, maxUnits);
  }

  // 中文 / 中英混合：拆分子句 -> 意图打分 -> 清洗压缩 -> 边界截断
  const candidates = buildScoredChineseCandidates(sanitized);
  let bestClause = '';
  let bestScore = -9999;
  for (let i = 0; i < candidates.length; i++) {
    const c = candidates[i];
    if (c.score > bestScore) {
      bestScore = c.score;
      bestClause = c.text;
    }
  }

  if (bestClause.length === 0) {
    bestClause = cleanChineseClause(sanitized);
  }
  if (bestClause.length === 0) {
    return extractAttachmentFallbackTitle(hasFork, hasImage, firstFileName);
  }

  const compacted = compactChinesePhrase(bestClause, maxUnits);
  if (compacted.length === 0 || isGenericWorkspaceName(compacted, '')) {
    return extractAttachmentFallbackTitle(hasFork, hasImage, firstFileName);
  }
  return compacted;
}

class SlashHandleResult {
  handled: boolean = false;
  title: string = '';

  constructor(handled: boolean, title: string) {
    this.handled = handled;
    this.title = title;
  }
}

function handleSlashCommand(text: string, maxUnits: number): SlashHandleResult {
  if (!text.startsWith('/')) {
    return new SlashHandleResult(false, '');
  }
  const spaceIdx = text.indexOf(' ');
  const cmd = (spaceIdx > 0 ? text.substring(1, spaceIdx) : text.substring(1)).trim().toLowerCase();
  const rest = spaceIdx > 0 ? text.substring(spaceIdx + 1).trim() : '';

  if (rest.length > 0) {
    const inner = extractShortChineseSessionTitle(rest, maxUnits);
    if (inner.length > 0) {
      return new SlashHandleResult(true, inner);
    }
  }

  if (cmd === 'commit') {
    return new SlashHandleResult(true, '提交代码变更');
  }
  if (cmd === 'review') {
    return new SlashHandleResult(true, '代码审查');
  }
  if (cmd === 'compact') {
    return new SlashHandleResult(true, '压缩上下文');
  }
  if (cmd === 'plan') {
    return new SlashHandleResult(true, '制定实现计划');
  }
  if (cmd === 'diagnose' || cmd === 'debug') {
    return new SlashHandleResult(true, '问题排查诊断');
  }
  if (cmd === 'tdd') {
    return new SlashHandleResult(true, '测试驱动开发');
  }
  if (cmd === 'handoff') {
    return new SlashHandleResult(true, '会话交接整理');
  }
  if (cmd.length > 0) {
    return new SlashHandleResult(true, clampByVisualWidth(`执行 ${cmd}`, maxUnits));
  }
  return new SlashHandleResult(false, '');
}

function extractAttachmentFallbackTitle(hasFork: boolean, hasImage: boolean, firstFileName: string): string {
  if (hasFork) {
    return '分叉会话';
  }
  if (hasImage) {
    return '图片分析';
  }
  const trimmedFile = firstFileName.trim();
  if (trimmedFile.length > 0) {
    const base = stripFileExtension(extractPathBasename(trimmedFile));
    if (base.length > 0) {
      return clampByVisualWidth(`处理 ${base}`, 12);
    }
    return '文件处理';
  }
  return '';
}

function preprocessRawPrompt(rawText: string): string {
  let s = rawText.trim();
  if (s.length === 0) {
    return '';
  }

  const hadCodeBlock = s.indexOf('```') >= 0;
  // 移除 fenced code block，避免代码正文淹没任务目的
  s = s.replace(/```[\s\S]*?```/g, ' ');
  // 移除 XML/HTML 标签
  s = s.replace(/<[^>]{1,120}>/g, ' ');
  // Markdown 链接保留显示文字
  s = s.replace(/\[([^\]]+)\]\([^)]+\)/g, '$1');
  // 移除 URL
  s = s.replace(/https?:\/\/\S+/gi, ' ');
  // 移除 IP:Port 噪声（保留前后文字）
  s = s.replace(/\b\d{1,3}(?:\.\d{1,3}){3}(?::\d{1,5})?\b/g, ' ');
  // 简化 Windows / Unix 绝对路径为文件名
  s = s.replace(/[A-Za-z]:\\[^\s"'`<>|，。！？；,!?]+/g, (match: string): string => {
    return stripFileExtension(extractPathBasename(match));
  });
  s = s.replace(/(?:^|[\s(（])\/(?:[\w.\-]+\/)+[\w.\-]+/g, (match: string): string => {
    const lead = match.startsWith('/') ? '' : match.charAt(0);
    const pathPart = match.startsWith('/') ? match : match.substring(1);
    return `${lead}${stripFileExtension(extractPathBasename(pathPart))}`;
  });
  // 移除 Markdown 标题 / 引用 / 列表前缀与强调符号
  s = s.replace(/^[ \t]*(?:#{1,6}\s+|>\s+|[-*+]\s+|\d+[.)、]\s+)/gm, '');
  s = s.replace(/[`*_~]+/g, '');
  // 压缩空白
  s = s.replace(/[ \t]+/g, ' ').replace(/\r\n/g, '\n').trim();

  if (s.length === 0 && hadCodeBlock) {
    return '分析代码片段';
  }
  return s;
}

function buildScoredChineseCandidates(text: string): Array<ScoredClause> {
  const result: Array<ScoredClause> = [];
  const rawSentences = text.split(/[\n。！？；!?;]+/);
  let order = 0;

  for (let i = 0; i < rawSentences.length; i++) {
    const sentence = rawSentences[i].trim();
    if (sentence.length === 0) {
      continue;
    }

    // 短句直接作为候选
    if (sentence.length <= 18) {
      addCandidate(result, sentence, sentence, order++);
      continue;
    }

    // 长句按逗号拆分为子句，同时评估子句与首句摘要
    const subParts = sentence.split(/[，,]+/);
    for (let j = 0; j < subParts.length; j++) {
      const part = subParts[j].trim();
      if (part.length === 0) {
        continue;
      }
      addCandidate(result, part, sentence, order++);
    }
  }

  return result;
}

function addCandidate(
  out: Array<ScoredClause>,
  rawClause: string,
  _fullSentence: string,
  order: number
): void {
  const trimmed = rawClause.trim();
  if (trimmed.length === 0) {
    return;
  }

  let score = 0;

  // 元约束/礼貌结尾子句强烈降权（例如「先不要修改代码」「告诉我你的理解」）
  for (let i = 0; i < META_CONSTRAINT_MARKERS.length; i++) {
    if (trimmed.indexOf(META_CONSTRAINT_MARKERS[i]) >= 0) {
      score -= 18;
      break;
    }
  }

  // 转折后提出真实目标的子句加权（例如「而是自动提取会话的目的...」「改为...」「改成...」）
  if (trimmed.startsWith('而是') || trimmed.startsWith('改成') || trimmed.startsWith('改为') ||
    trimmed.startsWith('希望') || trimmed.startsWith('想要') || trimmed.startsWith('需要')) {
    score += 10;
  }

  // 纯场景限定前缀降权（例如「在鸿蒙原生app中」「在首页里」）
  if (/^在.{1,16}[中里内上下]$/.test(trimmed)) {
    score -= 10;
  }

  // 负向症状描述轻度降权，让正向目标子句胜出
  for (let i = 0; i < NEGATIVE_SYMPTOM_PREFIXES.length; i++) {
    if (trimmed.indexOf(NEGATIVE_SYMPTOM_PREFIXES[i]) >= 0) {
      score -= 4;
      break;
    }
  }

  // 含「为什么 / 怎么 / 报错 / 失败 / 卡顿」等排查类表达
  const isTroubleshooting = trimmed.indexOf('为什么') >= 0 ||
    trimmed.indexOf('怎么解决') >= 0 ||
    trimmed.indexOf('报错') >= 0 ||
    trimmed.indexOf('失败') >= 0 ||
    trimmed.indexOf('异常') >= 0 ||
    trimmed.indexOf('卡顿') >= 0 ||
    trimmed.indexOf('闪烁') >= 0 ||
    trimmed.indexOf('崩溃') >= 0 ||
    trimmed.indexOf('连不上') >= 0;

  let cleaned = cleanChineseClause(trimmed);
  if (cleaned.length === 0) {
    return;
  }

  // 若是排查类且清洗后没有动作动词，补上「排查」前缀使目的更清晰
  if (isTroubleshooting && !containsIntentVerb(cleaned)) {
    cleaned = `排查${cleaned}`;
  }

  if (containsIntentVerb(cleaned)) {
    score += 10;
  }
  if (containsChinese(cleaned)) {
    score += 4;
  }

  // 长度在 4~18 视觉宽度内较理想（允许包含英文标识符的主句）
  const units = measureVisualUnits(cleaned);
  if (units >= 4 && units <= 14) {
    score += 5;
  } else if (units > 14 && units <= 20) {
    score += 4;
  } else if (units >= 2 && units < 4) {
    score += 1;
  } else if (units < 2) {
    score -= 8;
  } else if (units > 20) {
    score -= 2;
  }

  // 首句若已明确包含动作动词，优先作为主目标，避免被补充说明子句抢占
  if (order === 0 && containsIntentVerb(cleaned)) {
    score += 4;
  }

  // 同等质量下轻微偏好靠前的子句
  score += Math.max(0, 3 - order * 0.5);

  out.push(new ScoredClause(cleaned, score, order));
}

function cleanChineseClause(clause: string): string {
  let s = clause.trim();
  if (s.length === 0) {
    return '';
  }

  // 去除开头第一人称/场景引导短语
  s = s.replace(/^在[^，。,\s]{1,10}[中里内]\s*/g, '');
  s = s.replace(/^在(?=.{4,})/g, '');

  // 循环剥离礼貌/口语前缀（最多 4 轮）
  for (let round = 0; round < 4; round++) {
    let changed = false;
    for (let i = 0; i < LEADING_FILLER_PREFIXES.length; i++) {
      const prefix = LEADING_FILLER_PREFIXES[i];
      if (s.startsWith(prefix) && s.length > prefix.length) {
        s = s.substring(prefix.length).trim();
        changed = true;
        break;
      }
    }
    if (!changed) {
      break;
    }
  }

  // 去除常见主语「我 / 我们 / 你」开头（仅当后面仍有足够内容）
  if ((s.startsWith('我们') && s.length > 4) || (s.startsWith('我') && s.length > 3)) {
    const rest = s.startsWith('我们') ? s.substring(2).trim() : s.substring(1).trim();
    if (rest.length >= 2) {
      s = rest;
    }
  }

  // 「为什么...」转成「排查...」
  if (s.startsWith('为什么') && s.length > 4) {
    s = `排查${s.substring(3).trim()}`;
  } else if (s.startsWith('为何') && s.length > 3) {
    s = `排查${s.substring(2).trim()}`;
  }

  // 去除句中冗余数量词/口语词
  s = s.replace(/一下/g, '');
  s = s.replace(/一个/g, '');
  s = s.replace(/这个/g, '');
  s = s.replace(/那个/g, '');
  s = s.replace(/里面/g, '');
  s = s.replace(/的目的/g, '目的');
  s = s.replace(/的名称/g, '名称');
  s = s.replace(/的标题/g, '标题');
  s = s.replace(/的逻辑/g, '逻辑');
  s = s.replace(/的样式/g, '样式');
  s = s.replace(/的方法/g, '方法');
  s = s.replace(/的时候/g, '时');

  // 循环剥离句尾语气词/虚词（最多 3 轮）
  for (let round = 0; round < 3; round++) {
    let changed = false;
    for (let i = 0; i < TRAILING_FILLER_SUFFIXES.length; i++) {
      const suffix = TRAILING_FILLER_SUFFIXES[i];
      if (s.endsWith(suffix) && s.length > suffix.length + 1) {
        s = s.substring(0, s.length - suffix.length).trim();
        changed = true;
        break;
      }
    }
    if (!changed) {
      break;
    }
  }

  // 去除首尾残留标点
  s = trimEdgePunctuation(s);
  return s;
}

function compactChinesePhrase(phrase: string, maxUnits: number): string {
  let s = phrase.trim();
  if (s.length === 0) {
    return '';
  }

  // 若超长，优先在次级连动动词处自然截断（例如「自动提取会话目的显示简短中文」->「自动提取会话目的」）
  if (measureVisualUnits(s) > maxUnits) {
    let bestCut = -1;
    const blockingAdverbs = ['一直', '总是', '老是', '不能', '不要', '不会', '无法', '没法', '没有', '尚未', '未能'];
    for (let i = 0; i < SECONDARY_SPLIT_VERBS.length; i++) {
      const verb = SECONDARY_SPLIT_VERBS[i];
      const idx = s.indexOf(verb);
      if (idx >= 4) {
        const prefix = s.substring(0, idx);
        let blocked = false;
        for (let b = 0; b < blockingAdverbs.length; b++) {
          if (prefix.endsWith(blockingAdverbs[b])) {
            blocked = true;
            break;
          }
        }
        if (blocked) {
          continue;
        }
        const prefixUnits = measureVisualUnits(prefix);
        if (prefixUnits >= 4 && prefixUnits <= maxUnits) {
          if (bestCut < 0 || idx < bestCut) {
            bestCut = idx;
          }
        }
      }
    }
    if (bestCut > 0) {
      s = trimEdgePunctuation(s.substring(0, bestCut));
    }
  }

  // 仍超长时去掉结构助词「的」以腾出有效信息空间（保留「目的」「标的」等词尾）
  if (measureVisualUnits(s) > maxUnits) {
    s = stripStructuralDe(s);
  }

  // 仍超长时优先在并列连词（和/与/及/以及/并）前自然收口，避免把双字词截断一半
  if (measureVisualUnits(s) > maxUnits) {
    const conjList = ['以及', '并且', '和', '与', '及', '并'];
    let bestConjCut = -1;
    for (let i = 0; i < conjList.length; i++) {
      const idx = s.lastIndexOf(conjList[i]);
      if (idx >= 5) {
        const prefixUnits = measureVisualUnits(s.substring(0, idx));
        if (prefixUnits >= 5 && prefixUnits <= maxUnits && idx > bestConjCut) {
          bestConjCut = idx;
        }
      }
    }
    if (bestConjCut > 0) {
      s = trimEdgePunctuation(s.substring(0, bestConjCut));
    }
  }

  // 若仍超长，按视觉宽度优雅截断，避免把英文单词从中间腰斩
  if (measureVisualUnits(s) > maxUnits) {
    s = clampByVisualWidth(s, maxUnits);
  }

  s = trimTrailingDanglingParticles(trimEdgePunctuation(s));
  return s;
}

function extractChineseTitleFromEnglish(text: string, maxUnits: number): string {
  const firstLine = text.split('\n')[0].trim();
  const rawTokens = firstLine.split(/[\s,;:!?()[\]{}"'\/\\]+/);
  let actionZh = '';
  const translatedParts: Array<string> = [];
  const rawKeptTokens: Array<string> = [];

  for (let i = 0; i < rawTokens.length; i++) {
    const token = stripFileExtension(rawTokens[i].trim());
    if (token.length === 0) {
      continue;
    }
    const lower = token.toLowerCase();
    if (isStopWord(lower)) {
      continue;
    }

    if (actionZh.length === 0) {
      const mappedAction = lookupPair(EN_ACTION_MAP, lower);
      if (mappedAction.length > 0) {
        actionZh = mappedAction;
        continue;
      }
    }

    const mappedNoun = lookupPair(EN_NOUN_MAP, lower);
    if (mappedNoun.length > 0) {
      if (translatedParts.indexOf(mappedNoun) < 0) {
        translatedParts.push(mappedNoun);
      }
      continue;
    }

    // 保留高辨识度的标识符/类名/专有名词
    if (token.length >= 2 && rawKeptTokens.indexOf(token) < 0) {
      rawKeptTokens.push(token);
    }
  }

  // 问句兜底动作
  const lowerLine = firstLine.toLowerCase();
  if (actionZh.length === 0 && (
    lowerLine.startsWith('how ') ||
    lowerLine.startsWith('why ') ||
    lowerLine.startsWith('what ') ||
    firstLine.endsWith('?')
  )) {
    actionZh = '分析';
  }

  let built = actionZh;
  for (let i = 0; i < translatedParts.length && i < 3; i++) {
    const part = translatedParts[i];
    if (built.indexOf(part) >= 0) {
      continue;
    }
    const candidate = built.length > 0 && isAsciiChar(built.charAt(built.length - 1)) && isAsciiChar(part.charAt(0))
      ? `${built} ${part}`
      : `${built}${part}`;
    if (measureVisualUnits(candidate) <= maxUnits) {
      built = candidate;
    }
  }

  if (measureVisualUnits(built) < 5 && rawKeptTokens.length > 0) {
    for (let i = 0; i < rawKeptTokens.length && i < 2; i++) {
      const tok = rawKeptTokens[i];
      const candidate = built.length > 0 ? `${built} ${tok}` : tok;
      if (measureVisualUnits(candidate) <= maxUnits) {
        built = candidate;
      }
    }
  }

  if (built.length > 0 && containsChinese(built)) {
    return trimEdgePunctuation(built);
  }
  return '';
}

function lookupPair(table: Array<Array<string>>, key: string): string {
  for (let i = 0; i < table.length; i++) {
    if (table[i][0] === key) {
      return table[i][1];
    }
  }
  return '';
}

function isStopWord(word: string): boolean {
  for (let i = 0; i < EN_STOP_WORDS.length; i++) {
    if (EN_STOP_WORDS[i] === word) {
      return true;
    }
  }
  return false;
}

function containsIntentVerb(text: string): boolean {
  for (let i = 0; i < INTENT_ACTION_VERBS.length; i++) {
    if (text.indexOf(INTENT_ACTION_VERBS[i]) >= 0) {
      return true;
    }
  }
  return false;
}

function containsChinese(text: string): boolean {
  for (let i = 0; i < text.length; i++) {
    const code = text.charCodeAt(i);
    if (code >= 0x4E00 && code <= 0x9FFF) {
      return true;
    }
  }
  return false;
}

function isAsciiChar(ch: string): boolean {
  if (ch.length === 0) {
    return false;
  }
  return ch.charCodeAt(0) < 128;
}

function isAsciiWordChar(ch: string): boolean {
  if (ch.length === 0) {
    return false;
  }
  const code = ch.charCodeAt(0);
  return (code >= 48 && code <= 57) ||
    (code >= 65 && code <= 90) ||
    (code >= 97 && code <= 122) ||
    code === 95 || code === 45;
}

function measureVisualUnits(text: string): number {
  let units = 0;
  for (let i = 0; i < text.length; i++) {
    const code = text.charCodeAt(i);
    if (code === 32) {
      units += 0.35;
    } else if (code < 128) {
      units += 0.55;
    } else {
      units += 1.0;
    }
  }
  return units;
}

function clampByVisualWidth(text: string, maxUnits: number): string {
  const trimmed = text.trim();
  if (measureVisualUnits(trimmed) <= maxUnits) {
    return trimmed;
  }
  let units = 0;
  let cutIndex = trimmed.length;
  for (let i = 0; i < trimmed.length; i++) {
    const code = trimmed.charCodeAt(i);
    const step = code === 32 ? 0.35 : (code < 128 ? 0.55 : 1.0);
    if (units + step > maxUnits) {
      cutIndex = i;
      break;
    }
    units += step;
  }
  // 避免把英文单词从中间腰斩：若截断点落在英文词内部，退回到词边界
  if (cutIndex > 0 && cutIndex < trimmed.length &&
    isAsciiWordChar(trimmed.charAt(cutIndex - 1)) &&
    isAsciiWordChar(trimmed.charAt(cutIndex))) {
    let back = cutIndex;
    while (back > 0 && isAsciiWordChar(trimmed.charAt(back - 1))) {
      back--;
    }
    if (back >= 3) {
      cutIndex = back;
    }
  }
  return trimTrailingDanglingParticles(trimEdgePunctuation(trimmed.substring(0, cutIndex)));
}

function stripStructuralDe(text: string): string {
  let out = '';
  for (let i = 0; i < text.length; i++) {
    const ch = text.charAt(i);
    if (ch === '的' && i > 0) {
      const prev = text.charAt(i - 1);
      if (prev === '目' || prev === '标') {
        out += ch;
        continue;
      }
      continue;
    }
    if (ch !== '的') {
      out += ch;
    }
  }
  return out;
}

function trimEdgePunctuation(text: string): string {
  return text.replace(/^[\s，。！？；：、,.!?;:\-—~～"'“”‘’()（）【】[\]]+|[\s，。！？；：、,.!?;:\-—~～"'“”‘’()（）【】[\]]+$/g, '').trim();
}

function trimTrailingDanglingParticles(text: string): string {
  let s = text.trim();
  const danglingTwoChar = ['一直', '总是', '老是', '以及', '并且'];
  const danglingOneChar = ['的', '了', '和', '与', '及', '或', '在', '把', '将', '对', '给', '向', '被', '让', '使', '为', '于', '里', '中'];
  let changed = true;
  while (changed && s.length > 2) {
    changed = false;
    for (let i = 0; i < danglingTwoChar.length; i++) {
      if (s.endsWith(danglingTwoChar[i]) && s.length > 4) {
        s = s.substring(0, s.length - 2).trim();
        changed = true;
        break;
      }
    }
    if (changed) {
      continue;
    }
    const last = s.charAt(s.length - 1);
    if (last === '的' && (s.endsWith('目的') || s.endsWith('标的'))) {
      break;
    }
    if (danglingOneChar.indexOf(last) >= 0) {
      s = s.substring(0, s.length - 1).trim();
      changed = true;
    }
  }
  return s;
}

function extractPathBasename(pathStr: string): string {
  const normalized = pathStr.replace(/\\/g, '/');
  const idx = normalized.lastIndexOf('/');
  return idx >= 0 ? normalized.substring(idx + 1) : normalized;
}

function stripFileExtension(fileName: string): string {
  const lower = fileName.toLowerCase();
  for (let i = 0; i < CODE_FILE_EXTENSIONS.length; i++) {
    const ext = CODE_FILE_EXTENSIONS[i];
    if (lower.endsWith(ext) && fileName.length > ext.length) {
      return fileName.substring(0, fileName.length - ext.length);
    }
  }
  return fileName;
}
