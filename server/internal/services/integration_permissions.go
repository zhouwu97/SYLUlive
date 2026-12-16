package services

import (
	_ "embed"
	"encoding/json"
	"slices"
	"sort"
	"strings"
)

//go:embed integration_permissions.json
var integrationPermissionJSON []byte

type integrationPermissionCatalog struct {
	Features map[string]struct{ Denied string }
	Scopes   map[string]struct {
		Feature  string
		Requires []string
	}
}

var integrationPermissions = func() integrationPermissionCatalog {
	var catalog integrationPermissionCatalog
	if err := json.Unmarshal(integrationPermissionJSON, &catalog); err != nil {
		panic(err)
	}
	return catalog
}()

func integrationScopes(raw string) (string, error) {
	selected := strings.Fields(raw)
	if len(selected) == 0 {
		return "", integrationError("invalid_scope", 400)
	}
	scopes := make(map[string]bool, len(selected))
	for _, id := range selected {
		if _, exists := integrationPermissions.Scopes[id]; !exists {
			return "", integrationError("invalid_scope", 400)
		}
		scopes[id] = true
	}
	items := make([]string, 0, len(scopes))
	for id := range scopes {
		for _, required := range integrationPermissions.Scopes[id].Requires {
			if !scopes[required] {
				return "", integrationError("invalid_scope", 400)
			}
		}
		items = append(items, id)
	}
	sort.Strings(items)
	return strings.Join(items, " "), nil
}

type IntegrationFeatures map[string]bool

// 仅新增授权需要核验当前平台开关；当前范围取自同一事务锁定的绑定。
func (features IntegrationFeatures) checkNewScopes(requested []string, current string) error {
	existing := strings.Fields(current)
	for _, scope := range requested {
		feature := integrationPermissions.Scopes[scope].Feature
		if feature != "" && !features[feature] && !slices.Contains(existing, scope) {
			return integrationError(integrationPermissions.Features[feature].Denied, 403)
		}
	}
	return nil
}
