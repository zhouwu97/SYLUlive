import { useEffect, useRef, useState } from "react";
import { useQueryClient } from "@tanstack/react-query";
import { captureAuthSession, useApi, write } from "./api";
import { Icon } from "./ui";

type Overview = {
  services: {id: string; title: string; enabled: boolean; detail: string}[];
  policies: {value: string; label: string}[];
  permissions: {scope: string; title: string; policy: string; editable: boolean; detail: string}[];
  competition_profile_enabled: boolean;
};

const overviewPath = "/api/ai/permissions/overview";

function validOverview(data: Overview | undefined): data is Overview {
  if (!data || typeof data.competition_profile_enabled !== "boolean" ||
      !Array.isArray(data.services) || !data.services.length ||
      !Array.isArray(data.policies) || !data.policies.length ||
      !Array.isArray(data.permissions) || !data.permissions.length) return false;
  const choices = new Set<string>(), scopes = new Set<string>(), serviceIds = new Set<string>();
  return data.policies.every(row => row && uniqueKey(choices, row.value) && typeof row.label === "string") &&
    data.services.every(row => row && uniqueKey(serviceIds, row.id) && typeof row.title === "string" &&
      typeof row.detail === "string" && typeof row.enabled === "boolean") &&
    data.permissions.every(row => row && uniqueKey(scopes, row.scope) && typeof row.title === "string" &&
      typeof row.detail === "string" && typeof row.editable === "boolean" && choices.has(row.policy));
}

function uniqueKey(seen: Set<string>, value: unknown) {
  if (typeof value !== "string" || !value || value.trim() !== value || seen.has(value)) return false;
  seen.add(value);
  return true;
}

export function AIPermissionsOverview({ active }: { active: boolean }) {
  const cache = useQueryClient();
  const [visited, setVisited] = useState(active);
  useEffect(() => {
    if (!active) return;
    setVisited(true);
    if (cache.getQueryState(["api", overviewPath])?.dataUpdatedAt) {
      void cache.invalidateQueries({ queryKey: ["api", overviewPath] });
    }
  }, [active, cache]);
  return visited ? <PermissionSettings /> : null;
}

const serviceIcons: Record<string, string> = {
  astrbot: "messages", schedule_import: "schedule", competition_explanation: "competition", campus_agent: "ai",
};

function PermissionSettings() {
  const query = useApi<Overview>(overviewPath);
  const [saving, setSaving] = useState(false);
  const [error, setError] = useState("");
  const pending = useRef(false);
  const data = query.data;
  async function change(path: string, body: object) {
    if (pending.current) return;
    const current = captureAuthSession();
    pending.current = true;
    setSaving(true);
    setError("");
    try {
      await write(path, body, "PUT");
      if (current()) await query.refetch();
    } catch {
      if (current()) setError("未能确认保存结果，请重新读取当前权限。");
    } finally {
      pending.current = false;
      if (current()) setSaving(false);
    }
  }
  if (query.isPending || (query.isFetching && !data)) {
    return <section className="panel panel-pad integration-panel assistant-permission-empty" aria-busy="true">
      <span className="assistant-icon"><Icon name="lock" /></span>
      <h2>个人资料权限</h2>
      <p role="status">正在读取 AI 权限…</p>
    </section>;
  }
  if (error || query.isError || !validOverview(data)) {
    return <section className="panel panel-pad integration-panel assistant-permission-empty">
      <span className="assistant-icon"><Icon name="info" /></span>
      <h2>个人资料权限</h2>
      <p role="status">{error || "当前服务未能提供权限总览。"}</p>
      <button className="btn" type="button" onClick={() => { setError(""); void query.refetch(); }}>重新读取权限</button>
    </section>;
  }

  const busy = saving || query.isFetching;
  return <div className="assistant-columns" data-layout="split" aria-busy={busy}>
    <section className="panel panel-pad integration-panel assistant-permissions" aria-labelledby="assistant-permission-title">
      <header className="integration-section-head">
        <span className="assistant-icon"><Icon name="lock" /></span>
        <div><h2 id="assistant-permission-title">本账号的资料权限</h2><p>修改后即时保存到当前账号。</p></div>
      </header>
      <fieldset disabled={busy} aria-labelledby="assistant-permission-title">
        {data.permissions.map(row => <label key={row.scope} className="assistant-permission-row">
          <span><strong>{row.title}</strong><small>{row.detail}</small></span>
          <select aria-label={row.title} value={row.policy} disabled={!row.editable}
            onChange={event => void change("/api/ai/personal-data-access", {scope: row.scope, policy: event.target.value})}>
            {data.policies.map(option => <option key={option.value} value={option.value}>{option.label}</option>)}
          </select>
        </label>)}
        <label className="assistant-permission-row assistant-profile-switch">
          <span><strong>允许 AI 使用竞赛画像解释匹配</strong><small>{data.competition_profile_enabled ? "已开启" : "已关闭"}</small></span>
          <input type="checkbox" aria-label="允许 AI 使用竞赛画像解释匹配" checked={data.competition_profile_enabled}
            onChange={event => void change("/api/user/competition-capability-profile/ai-access", {enabled: event.target.checked})} />
        </label>
      </fieldset>
      {busy && <p className="integration-hint" role="status">{saving ? "正在保存权限…" : "正在核对最新权限…"}</p>}
    </section>
    <aside className="panel panel-pad integration-panel assistant-services" aria-labelledby="assistant-service-title">
      <header className="integration-section-head">
        <span className="assistant-icon"><Icon name="dashboard" /></span>
        <h2 id="assistant-service-title">站点服务状态</h2>
      </header>
      <ul>{data.services.map(row => <li key={row.id}>
        <span className="assistant-icon"><Icon name={serviceIcons[row.id] || "ai"} size={17} /></span>
        <div>
          <strong>{row.title}</strong>
          <span className="assistant-service-status" data-enabled={row.enabled}>{row.enabled ? "站点已配置" : "站点未开放"}</span>
          <p>{row.detail}</p>
        </div>
      </li>)}</ul>
    </aside>
  </div>;
}
