import type { Config } from "tailwindcss";

const config: Config = {
  content: [
    "./app/**/*.{js,ts,jsx,tsx,mdx}",
    "./components/**/*.{js,ts,jsx,tsx,mdx}",
    "./lib/**/*.{js,ts,jsx,tsx,mdx}",
  ],
  theme: {
    extend: {
      fontFamily: {
        sans: [
          "var(--font-dm-sans)",
          "DM Sans",
          "ui-sans-serif",
          "system-ui",
          "sans-serif",
        ],
        mono: [
          "var(--font-dm-mono)",
          "DM Mono",
          "ui-monospace",
          "monospace",
        ],
      },
      borderRadius: {
        xl: "0.75rem",
        "2xl": "1rem",
      },
      colors: {
        brand: {
          primary: "var(--brand-primary)",
          secondary: "var(--brand-secondary)",
          bg: "var(--brand-bg)",
          text: "var(--brand-text)",
          hover: "var(--brand-hover)",
          active: "var(--brand-active)",
          subtle: "var(--brand-subtle)",
          border: "var(--brand-border)",
          ring: "var(--brand-ring)",
        },
        canvas: "var(--surface-page)",
        surface: {
          DEFAULT: "var(--surface-primary)",
          muted: "var(--surface-secondary)",
          disabled: "var(--surface-disabled)",
        },
        ink: {
          DEFAULT: "var(--text-primary)",
          secondary: "var(--text-secondary)",
          muted: "var(--text-muted)",
          disabled: "var(--text-disabled)",
        },
        line: {
          DEFAULT: "var(--border-primary)",
          subtle: "var(--border-subtle)",
          strong: "var(--border-strong)",
        },
        success: {
          DEFAULT: "var(--success)",
          subtle: "var(--success-subtle)",
          border: "var(--success-border)",
        },
        warning: {
          DEFAULT: "var(--warning)",
          subtle: "var(--warning-subtle)",
          border: "var(--warning-border)",
        },
        danger: {
          DEFAULT: "var(--danger)",
          subtle: "var(--danger-subtle)",
          border: "var(--danger-border)",
          ring: "var(--danger-ring)",
        },
        info: {
          DEFAULT: "var(--info)",
          subtle: "var(--info-subtle)",
          border: "var(--info-border)",
        },
        product: {
          navy: "var(--product-navy)",
          blue: "var(--product-blue)",
          soft: "var(--product-blue-soft)",
        },
        emeraldBrand: {
          DEFAULT: "var(--emerald)",
          hover: "var(--emerald-hover)",
          pale: "var(--emerald-pale)",
        },
        overlay: "var(--overlay)",
      },
      boxShadow: {
        card: "0 1px 2px 0 rgb(0 0 0 / 0.05)",
        lift: "0 10px 15px -3px rgb(0 0 0 / 0.1), 0 4px 6px -4px rgb(0 0 0 / 0.1)",
        dock: "0 -8px 24px -16px rgb(0 33 71 / 0.18)",
        emerald:
          "0 10px 15px -3px rgb(16 185 129 / 0.10), 0 4px 6px -4px rgb(16 185 129 / 0.10)",
      },
    },
  },
  plugins: [],
};

export default config;
