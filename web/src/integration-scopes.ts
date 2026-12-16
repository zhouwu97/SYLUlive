import catalog from "../../server/internal/services/integration_permissions.json";

type Scope = {
  title: string;
  label: string;
  explicit: boolean;
  group: string;
  feature?: string;
  requires?: string[];
};
const scopes: Record<string, Scope> = catalog.scopes;
const features: Record<string, { requiresConfirmed: boolean }> = catalog.features;
const entries = Object.entries(scopes);
export const integrationFeatureErrors = Object.fromEntries(
  Object.values(catalog.features).map(feature => [feature.denied, feature.message])
);
export const integrationScopeTitles = Object.fromEntries(entries.map(([id, row]) => [id, row.title]));
export const integrationScopeLabels = Object.fromEntries(entries.map(([id, row]) => [id, row.label]));
export const scopeGroup = (group: string) => entries.filter(([, row]) => row.group === group).map(([id]) => id);
export const defaultScope = (id: string) => scopes[id]?.explicit === false;

export function unavailableScopes(flags?: Partial<Record<keyof typeof catalog.features, boolean>>) {
  return new Set(entries.filter(([, row]) => {
    if (!row.feature) return false;
    const enabled = flags?.[row.feature as keyof typeof catalog.features];
    return features[row.feature].requiresConfirmed ? enabled !== true : enabled === false;
  }).map(([id]) => id));
}

export function scopeDependencies(ids: string[]): string[] {
  const result = new Set<string>();
  function add(id: string) {
    if (result.has(id)) return;
    for (const dependency of scopes[id]?.requires ?? []) add(dependency);
    result.add(id);
  }
  ids.forEach(add);
  return [...result];
}

export const botWriteScopes = ["community:bot_reply", "community:bot_post"];
export const botParticipationScopes = scopeDependencies(botWriteScopes);
export function missingDependencies(ids: string[]) {
  return scopeDependencies(ids).filter(id => !ids.includes(id));
}
export function scopeProblems(ids: string[]) {
  if (!ids.length) return ["请至少保留一项权限；不再需要时请改用「断开此连接」。"];
  const missing = missingDependencies(ids);
  return missing.length ? [`还需选择：${missing.map(id => integrationScopeTitles[id]).join("、")}。`] : [];
}
