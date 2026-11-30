import { useState, type ReactNode } from "react";
import { asset } from "./api";
import { displayName } from "./user-level";

// 失败只绑定当前 URL，服务端更新头像或切换账号后立即尝试新资源。
export function ServerAvatar({ src, animationSrc, name, fallback }: {
  src?: unknown; animationSrc?: unknown; name: string; fallback?: ReactNode;
}) {
  const url = asset(src);
  const animationURL = asset(animationSrc);
  const label = displayName(name, "同");
  const [failed, setFailed] = useState<string>();
  const [failedAnimation, setFailedAnimation] = useState<string>();
  if (!url || failed === url) {
    return <span className="server-avatar-fallback" role="img" aria-label={`${label}的头像`}>{fallback || Array.from(label)[0] || "同"}</span>;
  }
  const animation = animationURL !== failedAnimation ? animationURL : undefined;
  const photo = <img key={url} className="server-avatar" src={url} alt={`${label}的头像`} decoding="async" onError={event => {
    if (animation && event.currentTarget.currentSrc === new URL(animation, document.baseURI).href) {
      setFailedAnimation(animation);
    } else {
      setFailed(url);
    }
  }} />;
  return animation ? <picture key={animation} className="avatar-picture">
    <source media="(prefers-reduced-motion: no-preference)" srcSet={animation} />
    {photo}
  </picture> : photo;
}
