package handlers

import (
	"bytes"
	"context"
	"encoding/base64"
	"errors"
	"image"
	_ "image/jpeg"
	_ "image/png"
	"io"
	"net/http"
	"strings"
	"time"
	"unicode/utf8"

	"github.com/gin-gonic/gin"
	"shenliyuan/internal/ai"
	"shenliyuan/internal/middleware"
)

const scheduleImportImageLimit = 4 << 20
const ScheduleImportBodyLimit = scheduleImportImageLimit + (64 << 10)

func NewScheduleImportHandler(importer *ai.ScheduleImporter) gin.HandlerFunc {
	return newNoticeImportHandler(importer, false)
}

func NewExamImportHandler(importer *ai.ScheduleImporter) gin.HandlerFunc {
	return newNoticeImportHandler(importer, true)
}

func newNoticeImportHandler(importer *ai.ScheduleImporter, exam bool) gin.HandlerFunc {
	prefix := "schedule_import_"
	if exam {
		prefix = "exam_import_"
	}
	return func(c *gin.Context) {
		c.Header("Cache-Control", "no-store")
		if c.GetUint("user_id") == 0 {
			c.JSON(http.StatusUnauthorized, gin.H{"code": "authentication_required"})
			return
		}
		if importer == nil {
			c.JSON(http.StatusServiceUnavailable, gin.H{"code": prefix + "unavailable"})
			return
		}
		if err := c.Request.ParseMultipartForm(ScheduleImportBodyLimit); err != nil {
			if middleware.IsRequestBodyTooLarge(err) {
				c.JSON(http.StatusRequestEntityTooLarge, gin.H{"code": "request_body_too_large"})
			} else {
				c.JSON(http.StatusBadRequest, gin.H{"code": prefix + "invalid_input"})
			}
			return
		}
		form := c.Request.MultipartForm
		defer form.RemoveAll()
		input := ai.ScheduleImportInput{
			Text:       strings.TrimSpace(c.Request.PostFormValue("text")),
			ClassLabel: strings.TrimSpace(c.Request.PostFormValue("class_label")),
		}
		referenceDate := c.Request.PostFormValue("reference_date")
		if referenceDate == "" {
			referenceDate = time.Now().In(time.FixedZone("CST", 8*60*60)).Format(time.DateOnly)
		}
		var dateErr error
		input.ReferenceDate, dateErr = time.Parse(time.DateOnly, referenceDate)
		files := form.File["image"]
		if dateErr != nil || utf8.RuneCountInString(input.Text) > 4000 ||
			(input.ClassLabel != "" && !ai.ValidScheduleImportClassLabel(input.ClassLabel)) ||
			len(files) > 1 || (input.Text == "" && len(files) == 0) {
			c.JSON(http.StatusBadRequest, gin.H{"code": prefix + "invalid_input"})
			return
		}
		if len(files) == 1 {
			if files[0].Size > scheduleImportImageLimit {
				c.JSON(http.StatusRequestEntityTooLarge, gin.H{"code": "request_body_too_large"})
				return
			}
			file, err := files[0].Open()
			if err != nil {
				c.JSON(http.StatusBadRequest, gin.H{"code": prefix + "invalid_image"})
				return
			}
			data, err := io.ReadAll(file)
			file.Close()
			cfg, format, decodeErr := image.DecodeConfig(bytes.NewReader(data))
			if err != nil || decodeErr != nil || (format != "png" && format != "jpeg") ||
				cfg.Width < 1 || cfg.Height < 1 || cfg.Width > 4096 || cfg.Height > 4096 {
				c.JSON(http.StatusBadRequest, gin.H{"code": prefix + "invalid_image"})
				return
			}
			input.ImageDataURL = "data:image/" + format + ";base64," + base64.StdEncoding.EncodeToString(data)
		}

		ctx, cancel := context.WithTimeout(c.Request.Context(), 45*time.Second)
		defer cancel()
		var result any
		var err error
		if exam {
			result, err = importer.ParseExams(ctx, input)
		} else {
			result, err = importer.Parse(ctx, input)
		}
		switch {
		case err == nil:
			c.JSON(http.StatusOK, result)
		case errors.Is(err, ai.ErrScheduleImportEmpty):
			code := "schedule_import_no_courses"
			if exam {
				code = "exam_import_no_exams"
			}
			c.JSON(http.StatusUnprocessableEntity, gin.H{"code": code})
		case errors.Is(ctx.Err(), context.DeadlineExceeded):
			c.JSON(http.StatusGatewayTimeout, gin.H{"code": prefix + "timeout"})
		default:
			c.JSON(http.StatusBadGateway, gin.H{"code": prefix + "provider_failed"})
		}
	}
}
