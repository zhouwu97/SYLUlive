import { useEffect, useId, useRef, useState, type CSSProperties } from "react";
import { Link } from "react-router-dom";
import { Icon } from "./ui";

// 桌面网页外观：主题色与页面顶部的淡色渐变。来自校园投票「淡色分区渐变（可以自选颜色）」（96% 支持）。
// 只写 :root 上的 data-* 与 --user-accent，真正生效的样式限定在 601px 以上，手机网页仍对照 App。
export type Wash = "section" | "accent" | "plain";
type Appearance = { accent: string; wash: Wash };

const STORAGE_KEY = "sylulive-appearance";
export const DEFAULT_ACCENT = "#0d7a6f";
let sessionAppearance: Appearance | null = null;
export const ACCENTS: [string, string][] = [
  ["#0d7a6f", "松石青"],
  ["#3358e0", "沈理蓝"],
  ["#2b7d48", "校园绿"],
  ["#c2491a", "枫叶橙"],
  ["#c93a6c", "樱花粉"],
  ["#6d4fd8", "丁香紫"],
  ["#232726", "墨色"],
];
const WASHES: [Wash, string][] = [["plain", "纯色"], ["section", "分区淡色"], ["accent", "主题淡色"]];
const HEX = /^#[0-9a-f]{6}$/i;

function saveAppearance(value: Appearance) {
  try { localStorage.setItem(STORAGE_KEY, JSON.stringify({ v: 2, ...value })); } catch { /* 隐私模式下只在本次会话生效 */ }
}

export function readAppearance(): Appearance {
  if (sessionAppearance) return sessionAppearance;
  try {
    const saved = JSON.parse(localStorage.getItem(STORAGE_KEY) || "{}") as Partial<Appearance> & { v?: number };
    if (saved.v === undefined && saved.accent === "#3d63f0" && saved.wash === "section") {
      const migrated: Appearance = { accent: DEFAULT_ACCENT, wash: "section" };
      saveAppearance(migrated);
      return migrated;
    }
    return {
      accent: typeof saved.accent === "string" && HEX.test(saved.accent) ? saved.accent.toLowerCase() : DEFAULT_ACCENT,
      wash: WASHES.some(([value]) => value === saved.wash) ? saved.wash as Wash : "section",
    };
  } catch {
    return { accent: DEFAULT_ACCENT, wash: "section" };
  }
}

export function applyAppearance({ accent, wash }: Appearance) {
  sessionAppearance = { accent, wash };
  const root = document.documentElement;
  if (accent === DEFAULT_ACCENT) {
    delete root.dataset.accent;
    root.style.removeProperty("--user-accent");
  } else {
    root.dataset.accent = "custom";
    root.style.setProperty("--user-accent", accent);
  }
  root.dataset.wash = wash;
}

export function AppearanceButton() {
  const [value, setValue] = useState(readAppearance);
  const [open, setOpen] = useState(false);
  const panelId = useId();
  const wrap = useRef<HTMLDivElement>(null);
  const button = useRef<HTMLButtonElement>(null);

  function choose(next: Appearance) {
    setValue(next);
    applyAppearance(next);
    saveAppearance(next);
  }

  useEffect(() => {
    if (!open) return;
    const outside = (event: Event) => { if (!wrap.current?.contains(event.target as Node)) setOpen(false); };
    const key = (event: KeyboardEvent) => {
      if (event.key !== "Escape" && !((event.ctrlKey || event.metaKey) && event.key.toLowerCase() === "k")) return;
      setOpen(false);
      button.current?.focus();
    };
    document.addEventListener("pointerdown", outside);
    document.addEventListener("focusin", outside);
    document.addEventListener("keydown", key);
    wrap.current?.querySelector<HTMLElement>("[aria-pressed='true']")?.focus();
    return () => {
      document.removeEventListener("pointerdown", outside);
      document.removeEventListener("focusin", outside);
      document.removeEventListener("keydown", key);
    };
  }, [open]);

  const custom = !ACCENTS.some(([color]) => color === value.accent);
  return (
    <div className="appearance" ref={wrap}>
      <button
        ref={button}
        className="icon-btn"
        aria-label="外观设置"
        aria-haspopup="dialog"
        aria-expanded={open}
        aria-controls={open ? panelId : undefined}
        onClick={() => setOpen(!open)}
      >
        <Icon name="palette" />
      </button>
      {open && (
        <div className="appearance-panel" id={panelId} role="dialog" aria-label="外观设置">
          <div className="appearance-head">
            <b>外观设置</b>
            <button className="icon-btn" aria-label="关闭外观设置" onClick={() => { setOpen(false); button.current?.focus(); }}><Icon name="close" size={16} /></button>
          </div>
          <p className="appearance-label">主题色</p>
          <div className="appearance-swatches" role="group" aria-label="主题色">
            {ACCENTS.map(([color, name]) => (
              <button
                key={color}
                className="appearance-swatch"
                style={{ "--swatch": color } as CSSProperties}
                aria-label={name}
                title={name}
                aria-pressed={value.accent === color}
                onClick={() => choose({ ...value, accent: color })}
              />
            ))}
            <label className={`appearance-swatch appearance-custom ${custom ? "is-custom" : ""}`} title="自定义颜色" style={custom ? { "--swatch": value.accent } as CSSProperties : undefined}>
              <input type="color" aria-label="自定义主题色" value={value.accent} onChange={(event) => choose({ ...value, accent: event.target.value.toLowerCase() })} />
            </label>
          </div>
          <p className="appearance-label">背景</p>
          <div className="appearance-washes" role="group" aria-label="背景">
            {WASHES.map(([wash, name]) => (
              <button key={wash} aria-pressed={value.wash === wash} onClick={() => choose({ ...value, wash })}>{name}</button>
            ))}
          </div>
          <p className="appearance-hint">仅保存在当前浏览器，默认开启柔和分区淡色，也可切换纯色纸面。</p>
          <Link className="appearance-theme-link" to="/themes" onClick={() => setOpen(false)}>
            <Icon name="palette" size={18} />
            <span>主题商城</span>
            <Icon name="chevron" size={15} />
          </Link>
        </div>
      )}
    </div>
  );
}
