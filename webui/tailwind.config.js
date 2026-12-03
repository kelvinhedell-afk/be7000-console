/** @type {import('tailwindcss').Config} */
export default {
  content: ['./index.html', './src/**/*.{vue,js}'],
  theme: {
    extend: {
      colors: {
        bg: '#0f1318',
        surface: '#1b2026',
        raised: '#232a31',
        line: '#2f3841',
        ink: '#e3e7ea',
        muted: '#98a1a9',
        faint: '#6d7883',
        signal: '#ffc107',
        primary: '#0d6efd',
        ok: '#198754',
        danger: '#dc3545',
        info: '#0dcaf0',
        sidebar: '#151a1f'
      },
      borderRadius: { admin: '6px' },
      fontFamily: {
        sans: ['ui-sans-serif', 'system-ui', 'Segoe UI', 'PingFang SC', 'Microsoft YaHei', 'sans-serif'],
        mono: ['ui-monospace', 'SFMono-Regular', 'Menlo', 'Consolas', 'monospace']
      }
    }
  },
  plugins: []
}
