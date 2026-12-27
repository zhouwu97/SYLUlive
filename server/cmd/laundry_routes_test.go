package main

import (
	"encoding/json"
	"fmt"
	"net/http/httptest"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/gin-gonic/gin"
	"github.com/glebarez/sqlite"
	"github.com/stretchr/testify/require"
	"gorm.io/gorm"
	"shenliyuan/internal/config"
	"shenliyuan/internal/middleware"
	"shenliyuan/internal/models"
)

func TestLaundryRoutes(t *testing.T) {
	gin.SetMode(gin.TestMode)
	db, err := gorm.Open(sqlite.Open(":memory:"), &gorm.Config{})
	require.NoError(t, err)
	sql, err := db.DB()
	require.NoError(t, err)
	sql.SetMaxOpenConns(1)
	t.Cleanup(func() { sql.Close() })
	require.NoError(t, db.AutoMigrate(&models.User{}, &models.UserLegalConsent{}))
	require.NoError(t, models.MigrateLaundry(db))
	api := routes{engine: gin.New(), db: db, cfg: &config.Config{JWTSecret: "test-laundry"}}
	api.registerLaundry()
	tokens := map[int]string{}
	for i, role := range []models.Role{models.RoleUser, models.RoleUser, models.RoleUser, models.RoleAdmin, models.RoleUser} {
		u := models.User{StudentID: fmt.Sprint(20264000 + i), Role: role, PasswordHash: "test"}
		require.NoError(t, db.Create(&u).Error)
		if i != 4 {
			require.NoError(t, models.RecordLegalDocuments(db, u.ID, models.RequiredLegalDocuments(false), "registration", time.Now()))
		}
		tokens[i+1], err = middleware.GenerateToken(u.ID, string(role), u.TokenVersion, api.cfg.JWTSecret)
		require.NoError(t, err)
	}
	request := func(id int, method, path, body string) *httptest.ResponseRecorder {
		rec := httptest.NewRecorder()
		r := httptest.NewRequest(method, "/api/"+path, strings.NewReader(body))
		if id != 0 {
			r.Header.Set("Authorization", "Bearer "+tokens[id])
		}
		r.Header.Set("Content-Type", "application/json")
		api.engine.ServeHTTP(rec, r)
		return rec
	}
	check := func(id int, method, path, body string, status int) map[string]any {
		t.Helper()
		rec := request(id, method, path, body)
		require.Equal(t, status, rec.Code, "%s %s %s", method, path, rec.Body)
		require.NotContains(t, rec.Body.String(), "registrar")
		require.NotContains(t, rec.Body.String(), "user_id")
		var value map[string]any
		require.NoError(t, json.Unmarshal(rec.Body.Bytes(), &value))
		return value
	}
	home := func(id int) map[string]any { return check(id, "GET", "laundry", "", 200) }
	list := home(1)["buildings"].([]any)
	require.Len(t, list, models.InitialDormBuildings)
	for i, v := range list {
		require.Equal(t, fmt.Sprintf("%d 号楼", i+1), v.(map[string]any)["name"])
	}
	first, last := list[0].(map[string]any)["id"], list[len(list)-1].(map[string]any)["id"]
	bind := func(id any) string { return fmt.Sprintf(`{"building_id":%v}`, id) }
	for _, c := range []struct{ id, status int }{{0, 401}, {5, 403}} {
		check(c.id, "GET", "laundry", "", c.status)
		check(c.id, "PUT", "laundry/building", bind(last), c.status)
		check(c.id, "POST", "laundry/washers", "{}", c.status)
	}
	check(1, "PUT", "laundry/building", bind(last), 200)
	require.Equal(t, last, home(1)["building_id"])
	require.Nil(t, check(2, "GET", "laundry?user_id=1", "", 200)["building_id"])
	check(2, "PUT", "laundry/building", fmt.Sprintf(`{"user_id":1,"building_id":%v}`, first), 200)
	require.Equal(t, last, home(1)["building_id"])
	check(1, "PUT", "laundry/building", bind(first), 200)
	check(2, "DELETE", "laundry/building", "", 200)
	require.Nil(t, home(2)["building_id"])
	require.Equal(t, first, home(1)["building_id"])
	const code = "123456789012345678"
	const other = "223456789012345678"
	place := func(c string, b any, n int) string {
		return fmt.Sprintf(`{"code":"%s","building_id":%v,"floor":7,"position":%d,"registrar_id":3}`, c, b, n)
	}
	lookup := func() map[string]any { return check(2, "POST", "laundry/lookup", `{"code":"123456789012345678"}`, 200) }
	require.Nil(t, lookup()["washer"])
	check(1, "POST", "laundry/washers", place("12345678901234567x", first, 1), 400)
	check(1, "POST", "laundry/washers", place(code, first, 0), 400)
	const approve = `{"decision":"approve"}`
	const reject = `{"decision":"reject"}`
	pending := func() []any {
		return check(4, "GET", "admin/laundry/registrations", "", 200)["registrations"].([]any)
	}
	review := func() string {
		items := pending()
		require.Len(t, items, 1)
		return fmt.Sprint("admin/laundry/registrations/", items[0].(map[string]any)["id"], "/review")
	}
	submission := check(1, "POST", "laundry/washers", place(code, first, 1), 200)
	require.Equal(t, true, submission["pending"])
	row := submission["washer"]
	require.Len(t, row.(map[string]any), 4)
	require.Nil(t, lookup()["washer"])
	require.Empty(t, home(1)["washers"])
	require.Empty(t, check(4, "GET", fmt.Sprint("admin/laundry/washers?building_id=", first), "", 200)["washers"])
	require.Equal(t, pending(), check(1, "GET", "laundry/registrations", "", 200)["registrations"])
	require.Empty(t, check(2, "GET", "laundry/registrations?user_id=1&admin=true", "", 200)["registrations"])
	check(2, "GET", "admin/laundry/registrations", "", 403)
	path := review()
	check(2, "POST", path, approve, 403)
	check(4, "POST", path, "{}", 400)
	check(2, "PUT", "laundry/washers", place(code, first, 3), 404)
	duplicate := check(2, "POST", "laundry/washers", place(code, last, 2), 409)
	require.Equal(t, "washer_pending", duplicate["code"])
	require.NotContains(t, duplicate, "washer")
	check(4, "POST", path, approve, 200)
	check(4, "POST", path, reject, 404)
	require.Empty(t, pending())
	require.Equal(t, row, lookup()["washer"])
	require.Equal(t, row, home(1)["washers"].([]any)[0])
	require.Equal(t, row, check(2, "POST", "laundry/washers", place(code, last, 2), 409)["washer"])
	require.Equal(t, row, check(2, "POST", "laundry/washers", place(other, first, 1), 409)["washer"])
	end := time.Now().Add(30 * time.Minute).UTC().Format(time.RFC3339)
	share := fmt.Sprintf(`{"code":"%s","ends_at":"%s"}`, code, end)
	check(3, "PUT", "laundry/share", `{"code":"123456789012345678","ends_at":"2000-01-01T00:00:00Z"}`, 400)
	check(3, "PUT", "laundry/share", share, 404)
	check(3, "PUT", "laundry/building", bind(first), 200)
	check(3, "PUT", "laundry/share", share, 200)
	check(1, "PUT", "laundry/share", share, 409)
	check(2, "DELETE", "laundry/share", `{"id":1}`, 200)
	live := check(1, "GET", "laundry/live", "", 200)
	require.Contains(t, live["estimates"], code)
	require.Empty(t, live["own"])
	require.Empty(t, check(2, "GET", "laundry/live", "", 200)["estimates"])
	require.Len(t, check(3, "GET", "laundry/live", "", 200)["own"], 1)
	check(3, "DELETE", "laundry/share", `{"id":1}`, 200)
	require.Empty(t, check(1, "GET", "laundry/live", "", 200)["estimates"])
	report := fmt.Sprintf(`{"items":[{"code":"%s","free":false,"observed_at":"%s"}]}`, code, time.Now().UTC().Format(time.RFC3339Nano))
	check(2, "PUT", "laundry/observations", report, 404)
	check(3, "PUT", "laundry/observations", report, 200)
	require.Len(t, check(1, "GET", "laundry/live", "", 200)["observations"], 1)
	check(3, "PUT", "laundry/subscription", bind(first), 200)
	check(3, "PUT", "laundry/subscription", fmt.Sprintf(`{"building_id":%v,"floor":7}`, first), 200)
	check(3, "PUT", "laundry/subscription", fmt.Sprintf(`{"building_id":%v,"code":"%s"}`, last, code), 404)
	check(3, "DELETE", "laundry/subscription", "", 200)
	correct := func(id, pos int, pending bool) {
		result := check(id, "PUT", "laundry/washers", place(code, first, pos), 200)
		require.Equal(t, pending, result["pending"])
	}
	correct(2, 3, true)
	correct(2, 3, true)
	correct(3, 4, true)
	require.Equal(t, row, lookup()["washer"])
	correct(3, 3, false)
	require.Equal(t, float64(3), lookup()["washer"].(map[string]any)["position"])
	correct(1, 2, false)
	correct(3, 3, true)
	correct(1, 4, false)
	correct(2, 3, true)
	check(1, "POST", "laundry/washers", place(other, first, 1), 200)
	check(4, "POST", review(), approve, 200)
	check(1, "PUT", "laundry/washers", place(code, first, 1), 409)
	check(1, "PUT", "admin/laundry/washers", place(code, first, 2), 403)
	// 提交后位置被已上线机器纠错占用。通过失败不能覆盖原机器或丢失待审申请。
	check(3, "POST", "laundry/washers", place("323456789012345678", first, 2), 200)
	conflictPath := review()
	check(4, "PUT", "admin/laundry/washers", place(code, first, 2), 200)
	require.Equal(t, "washer_conflict", check(4, "POST", conflictPath, approve, 409)["code"])
	require.Equal(t, conflictPath, review())
	check(4, "POST", conflictPath, reject, 200)
	require.Equal(t, float64(2), lookup()["washer"].(map[string]any)["position"])
	check(1, "DELETE", "admin/laundry/washers", `{"code":"123456789012345678"}`, 403)
	check(4, "DELETE", "admin/laundry/washers", `{"code":"123456789012345678"}`, 200)
	require.Nil(t, lookup()["washer"])
	check(1, "POST", "admin/laundry/buildings", `{"name":"北苑"}`, 403)
	extra := check(4, "POST", "admin/laundry/buildings", `{"name":"北苑"}`, 200)
	check(4, "POST", "admin/laundry/buildings", `{"name":"北苑"}`, 409)
	check(2, "POST", "laundry/washers", place(code, first, 3), 200)
	check(4, "PATCH", fmt.Sprint("admin/laundry/buildings/", first), `{"name":"南苑","active":false}`, 200)
	require.NoError(t, models.MigrateLaundry(db))
	check(4, "POST", review(), approve, 409)
	check(4, "POST", review(), reject, 200)
	require.Nil(t, lookup()["washer"])
	after := home(1)
	require.Len(t, after["buildings"], len(list)+1)
	require.Equal(t, first, after["building_id"])
	require.Len(t, after["washers"], 1)
	require.Equal(t, map[string]any{"id": first, "name": "南苑", "active": false}, after["buildings"].([]any)[0])
	check(2, "PUT", "laundry/building", bind(first), 409)
	check(2, "POST", "laundry/washers", place(code, first, 3), 409)
	check(2, "PUT", "laundry/building", bind(extra["id"]), 200)
	require.Equal(t, extra["id"], home(2)["building_id"])
	// 竞争同一位置。内存 SQLite 将事务排队，仍检查冲突的返回内容。
	var wg sync.WaitGroup
	replies := make(chan *httptest.ResponseRecorder, 2)
	for i, c := range []string{code, "423456789012345678"} {
		wg.Go(func() { replies <- request(i+1, "POST", "laundry/washers", place(c, last, 1)) })
	}
	wg.Wait()
	a, b := <-replies, <-replies
	require.ElementsMatch(t, []int{200, 409}, []int{a.Code, b.Code})
	if a.Code == 409 {
		b = a
	}
	require.Contains(t, b.Body.String(), "washer_pending")
	require.NotContains(t, b.Body.String(), "12345678")
	path = review()
	for range 2 {
		wg.Go(func() { replies <- request(4, "POST", path, approve) })
	}
	wg.Wait()
	require.ElementsMatch(t, []int{200, 404}, []int{(<-replies).Code, (<-replies).Code})
	require.Empty(t, pending())
	var rec *httptest.ResponseRecorder
	for range 25 {
		rec = request(3, "DELETE", "laundry/building", "")
		if rec.Code == 429 {
			break
		}
	}
	require.Equal(t, 429, rec.Code)
	require.NotEmpty(t, rec.Header().Get("Retry-After"))
	require.Equal(t, 200, request(3, "GET", "laundry", "").Code)
}

func TestDormRoutes(t *testing.T) {
	gin.SetMode(gin.TestMode)
	db, err := gorm.Open(sqlite.Open(":memory:"), &gorm.Config{})
	require.NoError(t, err)
	sql, err := db.DB()
	require.NoError(t, err)
	sql.SetMaxOpenConns(1)
	t.Cleanup(func() { sql.Close() })
	require.NoError(t, db.AutoMigrate(&models.User{}, &models.UserLegalConsent{}))
	require.NoError(t, models.MigrateLaundry(db))
	api := routes{engine: gin.New(), db: db, cfg: &config.Config{JWTSecret: "test-dorm"}}
	api.registerLaundry()
	tokens := map[int]string{}
	for i, role := range []models.Role{models.RoleUser, models.RoleUser, models.RoleAdmin} {
		u := models.User{StudentID: fmt.Sprint(20265000 + i), Role: role, PasswordHash: "test"}
		require.NoError(t, db.Create(&u).Error)
		require.NoError(t, models.RecordLegalDocuments(db, u.ID, models.RequiredLegalDocuments(false), "registration", time.Now()))
		tokens[i+1], err = middleware.GenerateToken(u.ID, string(role), u.TokenVersion, api.cfg.JWTSecret)
		require.NoError(t, err)
	}
	request := func(id int, method, path, body string) *httptest.ResponseRecorder {
		rec := httptest.NewRecorder()
		r := httptest.NewRequest(method, "/api/"+path, strings.NewReader(body))
		if id != 0 {
			r.Header.Set("Authorization", "Bearer "+tokens[id])
		}
		r.Header.Set("Content-Type", "application/json")
		api.engine.ServeHTTP(rec, r)
		return rec
	}
	check := func(id int, method, path, body string, status int) map[string]any {
		t.Helper()
		rec := request(id, method, path, body)
		require.Equal(t, status, rec.Code, "%s %s %s", method, path, rec.Body)
		require.NotContains(t, rec.Body.String(), "registrar")
		var value map[string]any
		require.NoError(t, json.Unmarshal(rec.Body.Bytes(), &value))
		return value
	}
	list := check(1, "GET", "laundry", "", 200)["buildings"].([]any)
	first, last := list[0].(map[string]any)["id"], list[len(list)-1].(map[string]any)["id"]
	bind := func(id any) string { return fmt.Sprintf(`{"building_id":%v}`, id) }
	check(1, "PUT", "laundry/building", bind(first), 200)
	other := check(1, "GET", fmt.Sprint("dorm?building_id=", last), "", 200)
	require.Equal(t, first, other["home_id"])
	require.Equal(t, last, other["building_id"])
	require.Equal(t, first, check(1, "GET", "laundry", "", 200)["building_id"])
	place := fmt.Sprintf(`{"brand":"weimaqi","code":"4GF03692","device":"washer","building_id":%v,"floor":1,"position":1}`, first)
	created := check(1, "POST", "dorm/devices", place, 200)
	require.Equal(t, true, created["pending"])
	mine := check(1, "GET", "dorm", "", 200)["devices"].([]any)
	require.Len(t, mine, 1)
	require.Equal(t, true, mine[0].(map[string]any)["pending"])
	require.Empty(t, check(2, "GET", fmt.Sprint("dorm?building_id=", first), "", 200)["devices"])
	require.Empty(t, check(1, "GET", "laundry", "", 200)["washers"])
	require.Nil(t, check(2, "POST", "laundry/lookup", `{"code":"123456789012345678"}`, 200)["washer"])
	check(1, "POST", "laundry/washers", fmt.Sprintf(`{"code":"123456789012345678","building_id":%v,"floor":1,"position":1}`, first), 409)
	check(2, "POST", "dorm/devices", fmt.Sprintf(`{"brand":"weimaqi","code":"4GF03692","device":"washer","building_id":%v,"floor":2,"position":1}`, first), 409)
	check(2, "POST", "dorm/devices", `{"brand":"life798","code":"abc","device":"water","building_id":1,"floor":1,"position":1}`, 400)
	check(2, "POST", "admin/dorm/devices/1/review", `{"decision":"approve"}`, 403)
	pending := check(3, "GET", "admin/dorm/pending", "", 200)["devices"].([]any)
	require.Len(t, pending, 1)
	id := pending[0].(map[string]any)["id"]
	check(3, "POST", fmt.Sprintf("admin/dorm/devices/%v/review", id), `{"decision":"approve"}`, 200)
	require.Len(t, check(2, "GET", fmt.Sprint("dorm?building_id=", first), "", 200)["devices"], 1)
	check(2, "PUT", "laundry/building", bind(first), 200)
	require.Empty(t, check(2, "GET", "laundry", "", 200)["washers"])
	same := fmt.Sprintf(`{"brand":"weimaqi","code":"123456789012345678","device":"washer","building_id":%v,"floor":3,"position":1}`, first)
	check(2, "POST", "dorm/devices", same, 200)
	move := fmt.Sprintf(`{"building_id":%v,"floor":2,"position":2}`, first)
	denied := request(2, "PUT", fmt.Sprintf("dorm/devices/%v", id), move)
	require.Equal(t, 403, denied.Code, denied.Body.String())
	require.Contains(t, denied.Body.String(), "只有登记人或管理员可以改位置")
	require.NotContains(t, denied.Body.String(), "washer_conflict")
	var wg sync.WaitGroup
	replies := make(chan *httptest.ResponseRecorder, 2)
	race := fmt.Sprintf(`{"brand":"weimaqi","code":"RACE0001","device":"washer","building_id":%v,"floor":4,"position":1}`, first)
	for range 2 {
		wg.Go(func() { replies <- request(1, "POST", "dorm/devices", race) })
	}
	wg.Wait()
	firstRace, secondRace := <-replies, <-replies
	require.ElementsMatch(t, []int{200, 409}, []int{firstRace.Code, secondRace.Code})
	conflict := firstRace
	if secondRace.Code == 409 {
		conflict = secondRace
	}
	require.NotContains(t, conflict.Body.String(), "楼栋名称已存在")
	water := fmt.Sprintf(`{"brand":"life798","code":"000000000000801","device":"water","building_id":%v,"floor":1,"position":1}`, first)
	check(1, "POST", "dorm/devices", strings.Replace(water, "water", "washer", 1), 400)
	check(1, "POST", "dorm/devices", strings.Replace(water, "0801", "080", 1), 400)
	registered := check(1, "POST", "dorm/devices", water, 200)
	require.Equal(t, true, registered["pending"])
	lookupWater := func() any {
		return check(2, "POST", "dorm/lookup", `{"brand":"life798","code":"000000000000801"}`, 200)["device"]
	}
	require.Nil(t, lookupWater())
	waterID := registered["device"].(map[string]any)["id"]
	check(3, "POST", fmt.Sprintf("admin/dorm/devices/%v/review", waterID), `{"decision":"approve"}`, 200)
	require.Equal(t, "water", lookupWater().(map[string]any)["device"])
}
