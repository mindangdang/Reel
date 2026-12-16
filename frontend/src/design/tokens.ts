export const light = {
  background: '#faf9f7', surface: '#ffffff', surfaceSubtle: '#f1efec', surfaceElevated: '#ffffff',
  textPrimary: '#1a1a18', textSecondary: '#55534e', textMuted: '#68655d',
  actionPrimary: '#1a1a18', actionForeground: '#ffffff', border: '#e7e4de', borderStrong: '#888579',
  focus: '#1a1a18', selection: '#1a1a18', selectionForeground: '#ffffff',
  accent: '#d99a4e', accentSurface: '#faf0e1',
  successForeground: '#1c6844', successSurface: '#e4f5eb',
  warningForeground: '#7c490b', warningSurface: '#fff1d5',
  dangerForeground: '#a92f40', dangerSurface: '#ffebee',
  mapBackground: '#d9e9f8', mapLand: '#eaf4ed', mapBorder: '#687e78',
  glass: 'rgba(255,255,255,0.72)', glassBorder: 'rgba(255,255,255,0.85)',
  shadow: '#000000', overlay: 'rgba(0,0,0,0.53)', shadowSoft: 'rgba(26,26,24,0.10)', dark: false,
};

export const dark: typeof light = {
  background: '#141412', surface: '#1e1e1b', surfaceSubtle: '#2a2a26', surfaceElevated: '#262622',
  textPrimary: '#f5f3ef', textSecondary: '#c7c3ba', textMuted: '#9b978d',
  actionPrimary: '#f5f3ef', actionForeground: '#1a1a18', border: '#33322e', borderStrong: '#78756d',
  focus: '#f5f3ef', selection: '#f5f3ef', selectionForeground: '#1a1a18',
  accent: '#e3ac66', accentSurface: '#3a2e1d',
  successForeground: '#94e4b5', successSurface: '#153a2b',
  warningForeground: '#ffcf83', warningSurface: '#3c2b16',
  dangerForeground: '#ffadb7', dangerSurface: '#48262f',
  mapBackground: '#1a2f48', mapLand: '#243a39', mapBorder: '#819d97',
  glass: 'rgba(30,30,27,0.72)', glassBorder: 'rgba(255,255,255,0.16)',
  shadow: '#000000', overlay: 'rgba(0,0,0,0.53)', shadowSoft: 'rgba(0,0,0,0.35)', dark: true,
};

export const layout = { maxWidth: 800, gutter: 20, tabsHeight: 64, dockWidth: 520, glassRadius: 28 };
