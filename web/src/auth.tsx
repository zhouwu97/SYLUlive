import { createContext, useContext, useEffect, useRef, useState, type ReactNode } from "react";
import { useQueryClient } from "@tanstack/react-query";
import { beginAuthTransition, entity, setAuthSession, setSessionKnown, useApi, write, type User } from "./api";
import { Form, useUI } from "./ui";
import { bridge } from './bridge';
import { providers } from '@sylulive/academic-contracts';
import { LoginPanel } from './login-panel';
import { MobileEmailFlow } from './mobile-auth';
import { useMobile } from './mobile';
import { forgetSavedPasswords } from './login-history';
function announceAuthChange(){const channel=new BroadcastChannel('sylulive-auth');channel.postMessage('changed');channel.close()}
const AuthContext = createContext<{
  user: User | null;
  loading: boolean;
  login: () => void;
  logout: () => Promise<void>;
  requireUser: () => boolean;
}>({} as never);
export const useAuth = () => useContext(AuthContext);
export function AuthProvider({ children }: { children: ReactNode }) {
  const q = useApi("/api/user/profile"),
    ui = useUI(),
    qc = useQueryClient();
  const raw = entity(q.data, "user", "data");
  const user = raw.id ? (raw as User) : null;
  const [reloading, setReloading] = useState(false);
  const [sessionUserId, setSessionUserId] = useState<number | null | undefined>(undefined);
  const reloadSequence = useRef(0), reloadInProgress = useRef(false);
  useEffect(() => {
    const next = user?.id ?? null;
    if (reloadInProgress.current || q.isPending || sessionUserId === next) return;
    // 先建立请求世代，再公开账号，避免生产构建首次挂载的子请求被本次初始化取消。
    const reads = { queryKey: ["api"], predicate: (query: { queryKey: readonly unknown[] }) => query.queryKey[1] !== "/api/user/profile" };
    const cancelled = qc.cancelQueries(reads);
    setAuthSession(next);
    setSessionUserId(next);
    // 先作废身份确定前发出的读取，再放行等待中的查询，避免同一接口被请求两次。
    void cancelled.then(() => {
      void qc.invalidateQueries(reads);
      setSessionKnown(true);
    });
  }, [user?.id, reloading, q.isPending, sessionUserId, qc]);
  useEffect(() => {
    const channel = new BroadcastChannel('sylulive-auth');
    channel.onmessage = async () => {
      const sequence = ++reloadSequence.current;
      reloadInProgress.current = true;
      setReloading(true);
      setSessionUserId(undefined);
      setSessionKnown(false);
      beginAuthTransition();
      setAuthSession(null);
      qc.clear();
      ui.close();
      // 清空缓存会暂时移除 user；此时不能让会话 effect 再次中止新 profile 请求。
      try { await q.refetch(); }
      finally {
        if (reloadSequence.current === sequence) {
          reloadInProgress.current = false;
          setReloading(false);
        }
      }
    };
    return () => channel.close();
  }, [qc, ui, q.refetch]);
  function login() {
    ui.open("登录沈理校园", <Login />);
  }
  async function logout() {
    beginAuthTransition();
    await write("/api/logout");
    window.dispatchEvent(new Event("sylulive-logout"));
    qc.clear();
    announceAuthChange();
    await Promise.allSettled(providers.map(provider=>bridge('disconnect',{provider,localOnly:true,appUserId:user?.id},AbortSignal.timeout(2000))));
    ui.notify("已退出账号");
  }
  return (
    <AuthContext.Provider
      value={{
        user: reloading || sessionUserId !== (user?.id ?? null) ? null : user,
        loading: reloading || q.isPending || sessionUserId !== (user?.id ?? null),
        login,
        logout,
        requireUser: () => {
          if (reloading) return false;
          if (user) return true;
          login();
          return false;
        },
      }}
    >
      {children}
    </AuthContext.Provider>
  );
}
function Login({ initialAccount = "" }: { initialAccount?: string } = {}) {
  const ui = useUI(),
    qc = useQueryClient();
  return <LoginPanel initialAccount={initialAccount} onAuthenticated={async isCurrent => {
    qc.clear();
    announceAuthChange();
    await qc.invalidateQueries({ queryKey: ["api"] });
    if (isCurrent()) ui.close();
  }} onRegister={account => ui.open("邮箱注册", <EmailFlow initialEmail={account.includes("@") ? account : ""} />)} onReset={account => ui.open("找回密码", <EmailFlow reset initialEmail={account.includes("@") ? account : ""} />)} />;
}
function EmailFlow({ reset = false, initialEmail = "" }: { reset?: boolean; initialEmail?: string }) {
  const ui = useUI();
  const active = useRef(true);
  useEffect(() => { active.current = true; return () => { active.current = false; }; }, []);
  const mobile = useMobile();
  const openLogin = (account: string) => ui.open("登录沈理校园", <Login initialAccount={account} />);
  async function finish(email: string) {
    let clearingFailed = false;
    if (reset) {
      try { await forgetSavedPasswords({ account: email }); }
      catch { clearingFailed = true; }
    }
    if (!active.current) return;
    ui.notify(clearingFailed ? "密码已重置，本机旧密码未能清理，请移除对应记录" : reset ? "密码已重置，请重新登录" : "注册已完成，请登录");
    openLogin(email);
  }
  if (mobile) return <MobileEmailFlow reset={reset} initialEmail={initialEmail} onDone={finish} onLogin={openLogin} />;
  return (
    <section className="auth-email-panel">
      <p className="auth-email-intro">{reset ? "先获取邮箱验证码，再设置新密码。" : "使用邮箱注册，连接校园里的每一天。"}</p>
      <Form
        fields={[
          { name: "email", label: "邮箱", type: "email", required: true, defaultValue: initialEmail, autoComplete: "email" },
        ]}
        submit="发送验证码"
        onSubmit={async (data) => {
          await write(
            reset ? "/api/password/email/code" : "/api/register/email/code",
            {...data,purpose:reset?'reset_password':'register'},
          );
          ui.notify("请求已提交；如果该邮箱可以使用，验证码将发送至邮箱");
        }}
      />
      <hr />
      <Form
        fields={[
          { name: "email", label: "邮箱", type: "email", required: true, defaultValue: initialEmail, autoComplete: "email" },
          { name: "code", label: "验证码", required: true },
          {
            name: reset ? "new_password" : "password",
            label: "新密码",
            type: "password",
            required: true,
            autoComplete: "new-password",
          },
          ...(!reset
            ? [{ name: "nickname", label: "昵称", required: true }]
            : []),
        ]}
        submit={reset ? "重置密码" : "注册"}
        onSubmit={async (data, form) => {
          await write(
            reset ? "/api/password/email/reset" : "/api/register/email",
            reset?data:{...data,user_agreement_accepted:form.get('agreements')==='on',privacy_policy_accepted:form.get('agreements')==='on'},
          );
          await finish(String(data.email));
        }}
      >{!reset&&<label className="check-label"><input name="agreements" type="checkbox" required/>我已阅读并同意<a href="/terms" target="_blank" rel="noreferrer">用户协议</a>与<a href="/privacy" target="_blank" rel="noreferrer">隐私政策</a></label>}</Form>
      <button className="link-btn auth-back" type="button" onClick={() => openLogin(initialEmail)}>返回登录</button>
    </section>
  );
}
