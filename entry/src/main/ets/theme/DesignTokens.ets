/**
 * Paseo HarmonyOS Design System Tokens (Apple iOS 18 HIG Dark Mode)
 * - Pure OLED Black (#000000) + Neutral Apple System Gray Elevations (#1C1C1E / #2C2C2E)
 * - Official Apple iOS Dark Mode Semantic Accents (#0A84FF / #30D158 / #FF9F0A / #FF453A / #BF5AF2)
 * - WCAG AA >= 4.5:1 text contrast across all surfaces
 * - Hairline 0.5vp separators, generous continuous radii, >= 44vp touch targets
 */

export class PaseoColors {
  // Layered Apple iOS Dark Mode Surfaces (Pure OLED Black -> Elevated System Grays)
  public static readonly BG_CANVAS: string = '#000000';
  public static readonly BG_SURFACE: string = '#121214';
  public static readonly BG_CARD: string = '#1C1C1E';
  public static readonly BG_CARD_ELEVATED: string = '#2C2C2E';
  public static readonly BG_CARD_SUBTLE: string = '#161618';
  public static readonly BG_INPUT: string = '#2C2C2E';
  public static readonly BG_COMPOSER: string = '#1C1C1E';
  public static readonly BG_COMPOSER_ACTION: string = '#2C2C2E';
  public static readonly BG_COMPOSER_DISABLED: string = '#2C2C2E';
  public static readonly BG_CODE: string = '#0D0D0F';
  public static readonly BG_SCRIM: string = '#CC000000';
  public static readonly BG_GLASS: string = '#D91C1C1E';
  public static readonly BG_SEGMENT_TRACK: string = '#1C1C1E';
  public static readonly BG_SEGMENT_ACTIVE: string = '#3A3A3C';
  public static readonly BADGE_ON_ACCENT: string = '#38FFFFFF';

  // Apple iOS Hairline Separators & Subtle Borders (neutral gray, zero blue cast)
  public static readonly BORDER_SUBTLE: string = '#2C2C2E';
  public static readonly BORDER_DEFAULT: string = '#38383A';
  public static readonly BORDER_STRONG: string = '#48484A';
  public static readonly BORDER_COMPOSER_FOCUS: string = '#0A84FF';
  public static readonly SEPARATOR: string = '#38383A';

  // Apple iOS Label Hierarchy (verified WCAG AA >= 4.5:1 on #000000 & #1C1C1E)
  public static readonly TEXT_PRIMARY: string = '#FFFFFF';
  public static readonly TEXT_SECONDARY: string = '#C7C7CC';
  public static readonly TEXT_MUTED: string = '#98989F';
  public static readonly TEXT_SUBTLE: string = '#8E8E93';
  public static readonly CHEVRON: string = '#636366';

  // Apple System Blue (Dark Mode HIG)
  public static readonly ACCENT: string = '#0A84FF';
  public static readonly ACCENT_BG: string = '#0A84FF';
  public static readonly ACCENT_SOFT: string = '#0E243B';
  public static readonly ACCENT_BORDER: string = '#1A497A';
  public static readonly ACCENT_TEXT: string = '#409CFF';

  // Apple System Green (Dark Mode HIG)
  public static readonly SUCCESS: string = '#30D158';
  public static readonly SUCCESS_BG: string = '#0E2917';
  public static readonly SUCCESS_BORDER: string = '#1E6334';
  public static readonly SUCCESS_TEXT: string = '#4CD964';

  // Apple System Orange / Amber (Dark Mode HIG)
  public static readonly WARNING: string = '#FF9F0A';
  public static readonly WARNING_BG: string = '#2B1F0B';
  public static readonly WARNING_BORDER: string = '#7D4E07';
  public static readonly WARNING_CHIP_BG: string = '#FF9F0A';
  public static readonly WARNING_CHIP_TEXT: string = '#000000';
  public static readonly WARNING_TEXT: string = '#FFD166';

  // Apple System Red (Dark Mode HIG)
  public static readonly DANGER: string = '#FF453A';
  public static readonly DANGER_SOLID: string = '#FF453A';
  public static readonly DANGER_BG: string = '#2C1414';
  public static readonly DANGER_BORDER: string = '#7A231E';
  public static readonly DANGER_TEXT: string = '#FF6961';

  // Apple System Cyan / Teal (Dark Mode HIG)
  public static readonly TEAL: string = '#64D2FF';
  public static readonly TEAL_BG: string = '#0E2733';
  public static readonly TEAL_BORDER: string = '#1D5973';
  public static readonly TEAL_TEXT: string = '#70D7FF';

  // Apple System Purple / Indigo (Apple Intelligence & Reasoning)
  public static readonly INDIGO: string = '#BF5AF2';
  public static readonly INDIGO_BG: string = '#24142E';
  public static readonly INDIGO_BORDER: string = '#662D8A';
  public static readonly INDIGO_TEXT: string = '#DA8FFF';

  // Neutral / Closed
  public static readonly NEUTRAL_DOT: string = '#8E8E93';

  // 6-State Session Indicator Palette (Apple iOS Dark Mode calibrated)
  public static readonly STATUS_RUNNING: string = '#0A84FF';
  public static readonly STATUS_SUCCESS: string = '#30D158';
  public static readonly STATUS_WARNING: string = '#FF9F0A';
  public static readonly STATUS_DANGER: string = '#FF453A';
  public static readonly STATUS_DONE: string = '#8E8E93';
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
  public static readonly SM: number = 10;
  public static readonly MD: number = 14;
  public static readonly LG: number = 18;
  public static readonly SHEET: number = 24;
  public static readonly COMPOSER: number = 24;
  public static readonly PILL: number = 999;
}

export class PaseoType {
  public static readonly TITLE_LG: number = 24;
  public static readonly TITLE_MD: number = 20;
  public static readonly TITLE_SM: number = 17;
  public static readonly BODY: number = 16;
  public static readonly BODY_SM: number = 15;
  public static readonly CAPTION: number = 13;
  public static readonly MICRO: number = 11;
}
