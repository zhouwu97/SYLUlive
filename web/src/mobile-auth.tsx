import { useEffect, useId, useRef, useState, type FormEvent } from "react";
import { errorText, write } from "./api";
import { Icon } from "./ui";

/** 手机上的注册和找回密码：先填邮箱收验证码，再填验证码和密码，与 App 一致。 */
export function MobileEmailFlow({ reset, initialEmail, onDone, onLogin }: {
  reset: boolean;
  initialEmail: string;
  onDone: (email: string) => Promise<void>;
  onLogin: (email: string) => void;
}) {
  const id = useId();
  const [codeStep, setCodeStep] = useState(false), [email, setEmail] = useState(initialEmail), [agreed, setAgreed] = useState(false);
  const [code, setCode] = useState(""), [password, setPassword] = useState(""), [nickname, setNickname] = useState("");
  const [showPassword, setShowPassword] = useState(false), [busy, setBusy] = useState(false), [error, setError] = useState(""), [wait, setWait] = useState(0);
  const codeInput = useRef<HTMLInputElement>(null), passwordInput = useRef<HTMLInputElement>(null), mounted = useRef(true);
  useEffect(() => { mounted.current = true; return () => { mounted.current = false; }; }, []);
  useEffect(() => {
    if (wait <= 0) return;
    const timer = window.setTimeout(() => setWait(value => value - 1), 1000);
    return () => window.clearTimeout(timer);
  }, [wait]);
  useEffect(() => { if (codeStep) codeInput.current?.focus(); }, [codeStep]);

  const rules = [["8 位以上", password.length >= 8], ["有数字", /[0-9]/.test(password)], ["有字母", /[a-zA-Z]/.test(password)]] as const;

  async function run(action: () => Promise<void>) {
    if (busy) return;
    setBusy(true); setError("");
    try { await action(); }
    catch (e) { if (mounted.current) setError(errorText(e)); }
    finally { if (mounted.current) setBusy(false); }
  }
  const sendCode = () => run(async () => {
    await write(reset ? "/api/password/email/code" : "/api/register/email/code", { email: email.trim(), purpose: reset ? "reset_password" : "register" });
    if (!mounted.current) return;
    setWait(60); setCodeStep(true);
  });
  function submitEmail(event: FormEvent) {
    event.preventDefault();
    if (!reset && !agreed) { setError("请先阅读并同意用户协议和隐私政策"); return; }
    void sendCode();
  }
  function submitCode(event: FormEvent) {
    event.preventDefault();
    if (code.length !== 6) { setError("请填写 6 位验证码"); codeInput.current?.focus(); return; }
    if (rules.some(([, met]) => !met)) { setError("密码还没满足下面的要求"); passwordInput.current?.focus(); return; }
    void run(async () => {
      const account = email.trim();
      if (reset) await write("/api/password/email/reset", { email: account, code, new_password: password });
      else await write("/api/register/email", { email: account, code, password, ...(nickname.trim() ? { nickname: nickname.trim() } : {}), user_agreement_accepted: true, privacy_policy_accepted: true });
      await onDone(account);
    });
  }

  const errorLine = error && <p className="auth-error" role="alert"><Icon name="info" size={16} /><span>{error}</span></p>;
  return <section className="auth-email-panel auth-steps">
    <div className="auth-progress" role="img" aria-label={codeStep ? "第 2 步，共 2 步" : "第 1 步，共 2 步"}><i className="on" /><i className={codeStep ? "on" : ""} /></div>
    {!codeStep ? <form key="email" className="auth-form auth-step" onSubmit={submitEmail}>
      <header className="auth-intro"><div><h2>{reset ? "找回密码" : "先填邮箱"}</h2><p>{reset ? "填写已绑定的邮箱，用验证码重设密码" : "用来登录和找回密码，不会公开"}</p></div></header>
      <div className="auth-group" data-invalid={!!error || undefined}><div className="auth-field"><div className="auth-input"><input id={`${id}-email`} type="email" autoComplete="email" required maxLength={254} placeholder=" " value={email} onChange={event => { setEmail(event.target.value); setError(""); }} /></div><label htmlFor={`${id}-email`}>邮箱</label></div></div>
      {errorLine}
      {!reset && <label className="auth-agree"><input type="checkbox" checked={agreed} onChange={event => { setAgreed(event.target.checked); setError(""); }} /><span>我已阅读并同意<a href="/terms" target="_blank" rel="noreferrer">《用户协议》</a>和<a href="/privacy" target="_blank" rel="noreferrer">《隐私政策》</a></span></label>}
      <button className="btn primary auth-submit" type="submit" disabled={busy}>{busy ? "正在发送…" : "发送验证码"}</button>
      <footer className="auth-footer"><span>{reset ? "想起来了？" : "已有账号？"}</span><button className="link-btn" type="button" onClick={() => onLogin(email.trim())}>登录</button></footer>
    </form> : <form key="code" className="auth-form auth-step" onSubmit={submitCode}>
      <header className="auth-intro"><div><h2>{reset ? "重设密码" : "设置密码"}</h2><p>验证码已发到 {email.trim()}</p></div></header>
      <div className="auth-code"><input ref={codeInput} aria-label="6 位验证码" inputMode="numeric" autoComplete="one-time-code" maxLength={6} value={code} onChange={event => {
        const value = event.target.value.replace(/\D/g, "").slice(0, 6);
        setCode(value); setError("");
        if (value.length === 6) passwordInput.current?.focus();
      }} />{Array.from({ length: 6 }, (_, index) => <span key={index} aria-hidden="true" className={index === code.length ? "current" : ""}>{code[index] || ""}</span>)}</div>
      <div className="auth-resend"><button className="link-btn" type="button" disabled={busy} onClick={() => { setCodeStep(false); setError(""); }}>换个邮箱</button><button className="link-btn" type="button" disabled={busy || wait > 0} onClick={() => void sendCode()}>{wait > 0 ? `${wait} 秒后重发` : "重新发送"}</button></div>
      <div className="auth-group" data-invalid={!!error || undefined}>
        <div className="auth-field"><div className="auth-input"><input ref={passwordInput} id={`${id}-password`} type={showPassword ? "text" : "password"} autoComplete="new-password" maxLength={1024} placeholder=" " value={password} onChange={event => { setPassword(event.target.value); setError(""); }} /><button className="auth-input-action" type="button" aria-label={showPassword ? "隐藏密码" : "显示密码"} aria-pressed={showPassword} onClick={() => setShowPassword(value => !value)}><Icon name={showPassword ? "eye-off" : "eye"} size={20} /></button></div><label htmlFor={`${id}-password`}>{reset ? "新密码" : "密码"}</label></div>
        {!reset && <div className="auth-field"><div className="auth-input"><input id={`${id}-nickname`} autoComplete="nickname" placeholder=" " value={nickname} onChange={event => setNickname(event.target.value)} /></div><label htmlFor={`${id}-nickname`}>昵称（选填）</label></div>}
      </div>
      <ul className="auth-rules">{rules.map(([text, met]) => <li key={text} className={met ? "met" : ""}><Icon name="check" size={12} />{text}<span className="sr-only">{met ? "，已满足" : "，未满足"}</span></li>)}</ul>
      {errorLine}
      <button className="btn primary auth-submit" type="submit" disabled={busy}>{busy ? "正在提交…" : reset ? "确认重设" : "完成注册"}</button>
      {!reset && <footer className="auth-footer"><span>教务账号注册后再绑定</span></footer>}
    </form>}
  </section>;
}
