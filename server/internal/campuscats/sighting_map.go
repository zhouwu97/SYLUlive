package campuscats

import (
	"bytes"
	_ "embed"
	"html/template"
	"io"
	"net/http"
	"net/url"
	"os"
	"regexp"
	"strings"
	"time"

	"github.com/gin-gonic/gin"
)

//go:embed sighting_map.html
var mapPage string
var mapTemplate = template.Must(template.New("map").Parse(mapPage))

func RegisterMap(r *gin.Engine, sightingsEnabled bool) {
	public := r.Group("/cats")
	key := strings.TrimSpace(os.Getenv("CAMPUS_CATS_AMAP_JS_KEY"))
	secret := strings.TrimSpace(os.Getenv("CAMPUS_CATS_AMAP_SECURITY_CODE"))
	if key == "" || secret == "" {
		key = ""
	} else {
		client := &http.Client{Timeout: 8 * time.Second, CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse }}
		for _, path := range []string{"/v3/log/init", "/v3/assistant/coordinate/convert"} {
			r.GET("/_AMapService"+path, mapProxy(path, key, secret, client))
		}
	}
	public.GET("/map", func(c *gin.Context) {
		pick := c.Query("mode") == "pick"
		if !pick && !sightingsEnabled {
			c.Status(http.StatusNotFound)
			return
		}
		c.Header("Content-Type", "text/html; charset=utf-8")
		c.Header("Cache-Control", "no-store")
		c.Header("Permissions-Policy", "geolocation=(), camera=(), microphone=()")
		c.Header("Referrer-Policy", "strict-origin-when-cross-origin")
		_ = mapTemplate.Execute(c.Writer, struct {
			Key   string
			Pick  bool
			Areas any
		}{key, pick, CampusAreas})
	})
	public.GET("/api/areas", func(c *gin.Context) { c.JSON(http.StatusOK, CampusAreas) })
	// 原生底图 Key 由高德控制台按包名与签名证书绑定，非机密；由服务端下发以便换 Key 不必重新发版。
	nativeKeys := gin.H{
		"android_key": strings.TrimSpace(os.Getenv("CAMPUS_CATS_AMAP_ANDROID_KEY")),
		"ios_key":     strings.TrimSpace(os.Getenv("CAMPUS_CATS_AMAP_IOS_KEY")),
	}
	public.GET("/api/map-config", func(c *gin.Context) {
		c.Header("Cache-Control", "no-store")
		c.JSON(http.StatusOK, nativeKeys)
	})
}

var mapCallback = regexp.MustCompile(`^[a-zA-Z_$][a-zA-Z0-9_$]*(\.[a-zA-Z_$][a-zA-Z0-9_$]*)*$`)

// 仅代理底图初始化与公开网格点转换，不携带账号凭据。
func mapProxy(path, key, secret string, client *http.Client) gin.HandlerFunc {
	return func(c *gin.Context) {
		ref, err := url.Parse(c.Request.Referer())
		q := c.Request.URL.Query()
		if err != nil || ref.Host != c.Request.Host || ref.Path != "/cats/map" || q.Get("key") != key ||
			(q.Has("callback") && (len(q["callback"]) != 1 || !mapCallback.MatchString(q.Get("callback")))) {
			c.Status(http.StatusForbidden)
			return
		}
		q.Set("key", key)
		q.Set("jscode", secret)
		req, err := http.NewRequestWithContext(c.Request.Context(), "GET", "https://restapi.amap.com"+path+"?"+q.Encode(), nil)
		if err != nil {
			c.Status(http.StatusBadRequest)
			return
		}
		req.Header.Set("Referer", ref.Scheme+"://"+ref.Host+"/cats/map")
		resp, err := client.Do(req)
		if err != nil {
			c.Status(http.StatusBadGateway)
			return
		}
		defer resp.Body.Close()
		body, err := io.ReadAll(io.LimitReader(resp.Body, 65537))
		if resp.StatusCode != 200 || err != nil || len(body) > 65536 || bytes.Contains(body, []byte(secret)) {
			c.Status(http.StatusBadGateway)
			return
		}
		c.Header("Cache-Control", "no-store")
		c.Header("X-Content-Type-Options", "nosniff")
		c.Data(http.StatusOK, "application/javascript; charset=utf-8", body)
	}
}
