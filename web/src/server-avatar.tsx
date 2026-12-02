import { useState, type ReactNode } from "react";
import { asset, uploadVariantURL } from "./api";
import { displayName } from "./user-level";

// 失败只绑定当前 URL，服务端更新头像或切换账号后立即尝试新资源。
// 静态头像只显示几十像素，先取 thumb 档；变体不存在时回退原图。
export function ServerAvatar({ src, animationSrc, name, fallback }: {
  src?: unknown; animationSrc?: unknown; name: string; fallback?: ReactNode;
}) {
  const origin = asset(src);
  const animationURL = asset(animationSrc);
  const label = displayName(name, "同");
  const [failed, setFailed] = useState<string[]>([]);
  const [failedAnimation, setFailedAnimation] = useState<string>();
  // 动态头像的静态封面本身就是服务端生成的小图，直接使用。
  const url = [animationURL ? undefined : uploadVariantURL(src, "thumb"), origin].find(candidate => candidate && !failed.includes(candidate));
  if (!url) {
    return <span className="server-avatar-fallback" role="img" aria-label={`${label}的头像`}>{fallback || Array.from(label)[0] || "同"}</span>;
  }
  const animation = animationURL !== failedAnimation ? animationURL : undefined;
  const photo = <img key={url} className="server-avatar" src={url} alt={`${label}的头像`} decoding="async" onError={event => {
    if (animation && event.currentTarget.currentSrc === new URL(animation, document.baseURI).href) {
      setFailedAnimation(animation);
    } else {
      setFailed(list => [...list, url]);
    }
  }} />;
  return animation ? <picture key={animation} className="avatar-picture">
    <source media="(prefers-reduced-motion: no-preference)" srcSet={animation} />
    {photo}
  </picture> : photo;
}
