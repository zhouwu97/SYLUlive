import { useEffect, useRef, useState } from "react";
import type { CatalogThemeItem } from "./mobile-theme";

const labels: Record<string, string> = {
  ambient: "动态背景",
  sticker: "页头贴纸",
  loading: "加载动画",
  states: "状态动画",
  nav: "图标反馈",
  fab: "发布角饰",
};

type Mode = "light" | "dark";

export function ThemeMotionPreview({ motion, base, review = false }: {
  motion: CatalogThemeItem["motion"];
  base: string;
  review?: boolean;
}) {
  const [mode, setMode] = useState<Mode | null>(null);
  const [frame, setFrame] = useState(0);
  const [playing, setPlaying] = useState(false);
  const [visible, setVisible] = useState(false);
  const [status, setStatus] = useState<"loading" | "ready" | "error">("loading");
  const [attempt, setAttempt] = useState(0);
  const viewport = useRef<HTMLDivElement>(null);
  const [reduced, setReduced] = useState(() => matchMedia("(prefers-reduced-motion: reduce)").matches);

  useEffect(() => {
    const media = matchMedia("(prefers-reduced-motion: reduce)");
    const sync = () => {
      setReduced(media.matches);
      if (media.matches) setPlaying(false);
    };
    media.addEventListener("change", sync);
    return () => media.removeEventListener("change", sync);
  }, []);

  useEffect(() => {
    if (!mode || !viewport.current) return;
    let onScreen = false;
    const sync = () => setVisible(onScreen && !document.hidden);
    const observer = new IntersectionObserver(([entry]) => {
      onScreen = entry.isIntersecting;
      sync();
    });
    observer.observe(viewport.current);
    document.addEventListener("visibilitychange", sync);
    return () => {
      observer.disconnect();
      document.removeEventListener("visibilitychange", sync);
    };
  }, [mode]);

  useEffect(() => {
    if (!mode || !visible || !playing || reduced || status !== "ready") return;
    const timer = window.setInterval(() => setFrame((v) => (v + 1) % 12), 1000 / 6);
    return () => window.clearInterval(timer);
  }, [mode, visible, playing, reduced, status]);

  function select(next: Mode) {
    setMode(next);
    setFrame(0);
    setStatus("loading");
    setAttempt((v) => v + 1);
    setPlaying(!reduced);
  }

  if (!Array.isArray(motion?.effects) || !motion.effects.length) return null;
  const effects = motion.effects.map((key) => labels[key]).filter(Boolean);
  const modes = (["light", "dark"] as const).filter((m) => motion.modes?.includes(m));
  return (
    <section className="theme-motion" aria-label="主题动效">
      <strong>{effects.join(" · ")}</strong>
      <p>{review ? "对照私有包逐帧检查内容、闪烁及控件遮挡。" : "动态装饰在新版 App 生效。手机网页可应用静态配色、壁纸和字体。"}</p>
      {modes.length > 0 && <div className="theme-motion-actions">
        {modes.map((value) => (
          <button type="button" className="btn" key={value} aria-pressed={mode === value}
            onClick={() => select(value)}>{value === "light" ? "浅色演示" : "深色演示"}</button>
        ))}
        {mode && <button type="button" className="btn" onClick={() => setMode(null)}>收起演示</button>}
      </div>}
      {mode && <div ref={viewport}>
        {status === "loading" && <p role="status">正在加载演示…</p>}
        {status === "error" ? <div className="theme-motion-actions" role="alert">
          演示暂时无法加载
          <button type="button" className="btn" onClick={() => select(mode)}>重试</button>
        </div> : <div className="theme-motion-clip">
          <img key={attempt} src={`${base}/preview/${mode}?variant=motion`} alt="主题动态效果演示"
            style={{ visibility: status === "ready" ? "visible" : "hidden",
              transform: `translate(${-(frame % 3) * 100 / 3}%, ${-Math.floor(frame / 3) * 25}%)` }}
            onLoad={({ currentTarget }) => setStatus(
              currentTarget.naturalWidth === 960 && currentTarget.naturalHeight === 720 ? "ready" : "error")}
            onError={() => setStatus("error")} />
        </div>}
        {status === "ready" && <div className="theme-motion-actions">
          {!reduced && <button className="btn" type="button" onClick={() => setPlaying(!playing)}>
            {playing ? "暂停" : "播放"}
          </button>}
          <input type="range" aria-label="演示帧" value={frame} min="0" max="11" step="1"
            onChange={(event) => {setPlaying(false); setFrame(event.target.valueAsNumber);}} />
          <span>{frame + 1}/12</span>
        </div>}
      </div>}
    </section>
  );
}
