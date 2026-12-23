package main

import (
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"

	"github.com/gin-gonic/gin"
	"shenliyuan/internal/models"
)

func TestLegalDocumentsEmbeddedAndPublic(t *testing.T) {
	gin.SetMode(gin.TestMode)
	r := gin.New()
	registerLegalDocumentRoutes(r)
	for path, title := range map[string]string{"/terms": "沈理校园用户协议", "/privacy": "沈理校园隐私政策", "/extension/privacy": "沈理校园教务助手隐私说明"} {
		t.Run(path, func(t *testing.T) {
			version := models.LegalDocumentVersion
			if path == "/extension/privacy" {
				version = "2026-11-11-e1"
			}
			for _, method := range []string{http.MethodGet, http.MethodHead} {
				w := httptest.NewRecorder()
				r.ServeHTTP(w, httptest.NewRequest(method, path, nil))
				if w.Code != http.StatusOK || !strings.HasPrefix(w.Header().Get("Content-Type"), "text/html") {
					t.Fatalf("%s %s: status=%d type=%q", method, path, w.Code, w.Header().Get("Content-Type"))
				}
				if w.Header().Get("Cache-Control") != "no-cache" || w.Header().Get("X-Content-Type-Options") != "nosniff" {
					t.Fatal("public legal document headers missing")
				}
				if method == http.MethodGet && (!strings.Contains(w.Body.String(), "<h1>"+title+"</h1>") || !strings.Contains(w.Body.String(), version) || strings.Contains(w.Body.String(), "TODO")) {
					t.Fatal("legal document is missing its body/version or still contains a placeholder")
				}
				if method == http.MethodGet {
					for _, contact := range []string{"纯合子：3170305904@qq.com", "掉分员：2350016823@qq.com", "Now：1517088507@qq.com"} {
						if !strings.Contains(w.Body.String(), contact) {
							t.Fatalf("%s is missing the App's public developer contact: %s", path, contact)
						}
					}
				}
			}
		})
	}
	for _, path := range []string{"/legal", "/legal/terms.html", "/privacy/other", "/legal_routes.go"} {
		w := httptest.NewRecorder()
		r.ServeHTTP(w, httptest.NewRequest(http.MethodGet, path, nil))
		if w.Code != http.StatusNotFound {
			t.Fatalf("unexpected static resource exposure: %s returned %d", path, w.Code)
		}
	}
}

func TestAppAssetsPublicDownloads(t *testing.T) {
	r := gin.New()
	(routes{engine: r}).registerAppUpdates(nil)
	const prefix = "/api/app/assets/v1/"
	for name, magic := range map[string]string{
		"map.png":                      "\x89PNG",
		"tablet_default_landscape.png": "\x89PNG",
		"wallpaper_custom_01.png":      "\x89PNG",
		"bg-mobile.webp":               "RIFF",
		"NotoSansCJKsc-Regular.otf":    "OTTO",
	} {
		w := httptest.NewRecorder()
		req := httptest.NewRequest(http.MethodGet, prefix+name, nil)
		req.Header.Set("Range", "bytes=0-3")
		r.ServeHTTP(w, req)
		if w.Code != http.StatusPartialContent || w.Body.String() != magic ||
			!strings.Contains(w.Header().Get("Cache-Control"), "immutable") {
			t.Fatalf("%s: status=%d headers=%v", name, w.Code, w.Header())
		}
	}
	for _, name := range []string{"", "sjys.png", "pcys.png", "legal/terms.html"} {
		w := httptest.NewRecorder()
		r.ServeHTTP(w, httptest.NewRequest(http.MethodGet, prefix+name, nil))
		if w.Code != http.StatusNotFound {
			t.Fatalf("%s: status=%d", name, w.Code)
		}
	}
}
