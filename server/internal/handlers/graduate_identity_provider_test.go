package handlers

import (
	"bytes"
	"context"
	"crypto/aes"
	"encoding/base64"
	"encoding/json"
	"github.com/stretchr/testify/require"
	"net/http"
	"net/http/cookiejar"
	"net/http/httptest"
	"net/url"
	"testing"
)

func TestGraduateSessionPrefixKeepsLeadingSlash(t *testing.T) {
	baseURL, err := url.Parse("https://yjsgl.sylu.edu.cn")
	require.NoError(t, err)
	provider := &GraduateAcademicIdentityProvider{baseURL: baseURL}
	require.Equal(t, "https://yjsgl.sylu.edu.cn/(S(test-session))/student/default/getxscardinfo", provider.endpointWithPrefix("(S(test-session))", "/student/default/getxscardinfo"))
}

func TestNewGraduateProviderRequiresHTTPSOrigin(t *testing.T) {
	for _, rawURL := range []string{
		"http://yjsgl.sylu.edu.cn",
		"https://yjsgl.sylu.edu.cn/path",
		"https://user:pass@yjsgl.sylu.edu.cn",
	} {
		_, err := NewGraduateAcademicIdentityProvider(rawURL)
		require.Error(t, err, rawURL)
	}
}

func TestGraduateProfileRequiresSingleSchoolRecordAndXH(t *testing.T) {
	profile, err := parseGraduateProfile([]byte(`[{"xh":"G20260001","xm":"测试学生","xsmc":"信息学院"}]`))
	require.NoError(t, err)
	require.Equal(t, "G20260001", profile.StudentID)
	require.Equal(t, "测试学生", profile.Name)
	_, err = parseGraduateProfile([]byte(`[]`))
	require.Error(t, err)
	_, err = parseGraduateProfile([]byte(`[{"xm":"缺少学号"}]`))
	require.Error(t, err)
	_, err = parseGraduateProfile([]byte(`[{"xh":"A"},{"xh":"B"}]`))
	require.Error(t, err)
}

func TestGraduateProfileResponseDecodesAESArray(t *testing.T) {
	block, err := aes.NewCipher([]byte(graduateAESKey))
	require.NoError(t, err)
	plain := []byte(`[{"xh":"G20260001","xm":"加密学生"}]`)
	padding := aes.BlockSize - len(plain)%aes.BlockSize
	plain = append(plain, bytes.Repeat([]byte{byte(padding)}, padding)...)
	ciphertext := make([]byte, len(plain))
	for offset := 0; offset < len(plain); offset += aes.BlockSize {
		block.Encrypt(ciphertext[offset:offset+aes.BlockSize], plain[offset:offset+aes.BlockSize])
	}
	quoted, err := json.Marshal(base64.StdEncoding.EncodeToString(ciphertext))
	require.NoError(t, err)
	profile, err := parseGraduateProfileResponse(quoted)
	require.NoError(t, err)
	require.Equal(t, "G20260001", profile.StudentID)
	require.Equal(t, "加密学生", profile.Name)
}

func TestGraduateProviderProfileFallsBackToPost(t *testing.T) {
	server := httptest.NewTLSServer(http.HandlerFunc(func(writer http.ResponseWriter, request *http.Request) {
		if request.Method == http.MethodGet {
			writer.Header().Set("Content-Type", "text/html")
			_, _ = writer.Write([]byte(`<html><title>登录</title></html>`))
			return
		}
		writer.Header().Set("Content-Type", "application/json")
		_, _ = writer.Write([]byte(`[{"xh":"G20260001","xm":"回退学生"}]`))
	}))
	defer server.Close()
	baseURL, err := url.Parse(server.URL)
	require.NoError(t, err)
	provider := &GraduateAcademicIdentityProvider{baseURL: baseURL, transport: server.Client().Transport}
	jar, err := cookiejar.New(nil)
	require.NoError(t, err)
	profile, err := provider.fetchGraduateProfile(context.Background(), provider.newClient(jar), server.URL+"/profile", server.URL+"/login")
	require.NoError(t, err)
	require.Equal(t, "G20260001", profile.StudentID)
}
