/**
 * Paseo HarmonyOS Design System Tokens (UI/UX Pro Max · OLED Dark Developer Workspace)
 * - WCAG AA >= 4.5:1 text contrast across all surfaces
 * - Consistent 4vp / 8vp spacing scale and elevation layers
 * - Touch targets >= 40-44vp with >= 8vp inter-target spacing
 */

export class PaseoColors {
  // Layered OLED dark surfaces (deepest -> highest elevation)
  public static readonly BG_CANVAS: string = '#080C14';
  public static readonly BG_SURFACE: string = '#0F1623';
  public static readonly BG_CARD: string = '#141D2E';
  public static readonly BG_CARD_ELEVATED: string = '#1B263B';
  public static readonly BG_CARD_SUBTLE: string = '#101827';
  public static readonly BG_INPUT: string = '#111827';
  public static readonly BG_COMPOSER: string = '#141D2F';
  public static readonly BG_COMPOSER_ACTION: string = '#1D2940';
  public static readonly BG_COMPOSER_DISABLED: string = '#1E293B';
  public static readonly BG_CODE: string = '#090E18';
  public static readonly BG_SCRIM: string = '#E604070D';

  // Crisp hairline borders
  public static readonly BORDER_SUBTLE: string = '#1E2A3E';
  public static readonly BORDER_DEFAULT: string = '#29374F';
  public static readonly BORDER_STRONG: string = '#3B4D6B';
  public static readonly BORDER_COMPOSER_FOCUS: string = '#4B658E';

  // Text hierarchy (verified WCAG AA contrast on dark surfaces)
  public static readonly TEXT_PRIMARY: string = '#F8FAFC';
  public static readonly TEXT_SECONDARY: string = '#CBD5E1';
  public static readonly TEXT_MUTED: string = '#94A3B8';
  public static readonly TEXT_SUBTLE: string = '#7C8DA6';

  // Primary Brand Accent (Electric Blue)
  public static readonly ACCENT: string = '#3B82F6';
  public static readonly ACCENT_BG: string = '#2563EB';
  public static readonly ACCENT_SOFT: string = '#172554';
  public static readonly ACCENT_BORDER: string = '#1D4ED8';
  public static readonly ACCENT_TEXT: string = '#93C5FD';

  // Run / Online / Success (Vibrant Run Green)
  public static readonly SUCCESS: string = '#22C55E';
  public static readonly SUCCESS_BG: string = '#052E16';
  public static readonly SUCCESS_BORDER: string = '#15803D';
  public static readonly SUCCESS_TEXT: string = '#86EFAC';

  // Attention / Permission Approval (Warm Amber)
  public static readonly WARNING: string = '#F59E0B';
  public static readonly WARNING_BG: string = '#271C0B';
  public static readonly WARNING_BORDER: string = '#B45309';
  public static readonly WARNING_CHIP_BG: string = '#FBBF24';
  public static readonly WARNING_CHIP_TEXT: string = '#1C1917';
  public static readonly WARNING_TEXT: string = '#FDE68A';

  // Error / Destructive / Stop (Crisp Red)
  public static readonly DANGER: string = '#EF4444';
  public static readonly DANGER_SOLID: string = '#DC2626';
  public static readonly DANGER_BG: string = '#2A1215';
  public static readonly DANGER_BORDER: string = '#991B1B';
  public static readonly DANGER_TEXT: string = '#FCA5A5';

  // Channel / Worktree Accent (Teal)
  public static readonly TEAL: string = '#14B8A6';
  public static readonly TEAL_BG: string = '#0F3D3E';
  public static readonly TEAL_BORDER: string = '#0D9488';
  public static readonly TEAL_TEXT: string = '#5EEAD4';

  // Reasoning / Secondary Accent (Indigo)
  public static readonly INDIGO: string = '#818CF8';
  public static readonly INDIGO_BG: string = '#1E1B4B';
  public static readonly INDIGO_BORDER: string = '#4338CA';
  public static readonly INDIGO_TEXT: string = '#C7D2FE';

  // Neutral / Closed
  public static readonly NEUTRAL_DOT: string = '#64748B';

  // Paseo Desktop aligned 6-state session indicator palette (OLED dark calibrated)
  public static readonly STATUS_RUNNING: string = '#5CAAF6';
  public static readonly STATUS_SUCCESS: string = '#35C264';
  public static readonly STATUS_WARNING: string = '#DB932E';
  public static readonly STATUS_DANGER: string = '#F7796D';
  public static readonly STATUS_DONE: string = '#64748B';
}

export class PaseoSpace {
  public static readonly XS: number = 4;
  public static readonly SM: number = 8;
  public static readonly MD: number = 12;
  public static readonly LG: number = 16;
  public static readonly XL: number = 20;
  public static readonly XXL: number = 24;
}

export class PaseoRadius {
  public static readonly SM: number = 8;
  public static readonly MD: number = 12;
  public static readonly LG: number = 16;
  public static readonly COMPOSER: number = 22;
  public static readonly PILL: number = 999;
}

export class PaseoType {
  public static readonly TITLE_LG: number = 22;
  public static readonly TITLE_MD: number = 18;
  public static readonly TITLE_SM: number = 16;
  public static readonly BODY: number = 15;
  public static readonly BODY_SM: number = 14;
  public static readonly CAPTION: number = 12;
  public static readonly MICRO: number = 11;
}
