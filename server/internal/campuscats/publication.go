package campuscats

import (
	"net/http"
	"strconv"
	"strings"
	"time"
	"unicode/utf8"

	"github.com/gin-gonic/gin"
)

func (s *Service) recognitionCrop(c *gin.Context) {
	index, err := strconv.Atoi(c.Param("region"))
	if err != nil || index < 0 || index >= maxRegions {
		writeError(c, http.StatusBadRequest, "campus_cat_invalid_region", "猫咪编号无效。")
		return
	}
	key := taskKey{owner: c.GetUint("user_id"), id: c.Param("id")}
	if job, ok := s.findTask(key, false); ok {
		for _, crop := range job.crops {
			if crop.Index == index {
				writeJPEG(c, crop.Crop)
				return
			}
		}
	}
	writeError(c, http.StatusNotFound, "campus_cat_preview_missing", "裁剪预览已过期或不可公开。")
}

func (s *Service) publishRecognition(c *gin.Context) {
	key := taskKey{owner: c.GetUint("user_id"), id: c.Param("id")}
	var input struct {
		ShareLocation bool      `json:"share_location"`
		Observation   string    `json:"observation"`
		Regions       []int     `json:"regions"`
		ObservedAt    time.Time `json:"observed_at"`
		Confirm       bool      `json:"publish_photo"`
	}
	now := time.Now()
	if err := c.ShouldBindJSON(&input); err != nil || !input.Confirm ||
		len(input.Regions) == 0 || len(input.Regions) > maxRegions ||
		input.ObservedAt.IsZero() || input.ObservedAt.After(now.Add(time.Minute)) {
		writeError(c, http.StatusBadRequest, "campus_cat_invalid_publication", "请选择猫咪裁剪图并确认目击时间和公开投稿。")
		return
	}
	observation := strings.TrimSpace(input.Observation)
	if utf8.RuneCountInString(observation) > 120 {
		writeError(c, http.StatusBadRequest, "campus_cat_invalid_observation", "观察最多填写 120 个字。")
		return
	}
	selected := make(map[int]bool, len(input.Regions))
	for _, index := range input.Regions {
		if index < 0 || index >= maxRegions || selected[index] {
			writeError(c, http.StatusBadRequest, "campus_cat_invalid_region", "请选择不同的可公开猫咪区域。")
			return
		}
		selected[index] = true
	}

	s.mu.Lock()
	job := s.jobs[key]
	switch {
	case job == nil || now.Sub(job.created) >= recognitionLifetime:
		s.mu.Unlock()
		writeError(c, http.StatusNotFound, "campus_cat_recognition_missing", "这次识别已过期或不存在。")
		return
	case job.Published:
		reply := *job
		s.mu.Unlock()
		c.JSON(http.StatusOK, reply)
		return
	case job.State != "done" || job.publishing:
		s.mu.Unlock()
		writeError(c, http.StatusConflict, "campus_cat_publication_in_progress", "当前任务正在处理，请稍后重试。")
		return
	}
	crops := make([]stagedSighting, 0, len(selected))
	for _, crop := range job.crops {
		if selected[crop.Index] {
			crop.Observation = observation
			if input.ShareLocation {
				crop.LatitudeE3, crop.LongitudeE3 = &job.Site.Lat, &job.Site.Lon
			}
			crops = append(crops, crop)
		}
	}
	if len(crops) != len(selected) {
		s.mu.Unlock()
		writeError(c, http.StatusBadRequest, "campus_cat_invalid_region", "所选区域不可公开。")
		return
	}
	result := *job.Result
	result.Cats = append([]regionResult(nil), result.Cats...)
	if job.Site.Source == "camera" && job.Site.CapturedAt != nil {
		input.ObservedAt = *job.Site.CapturedAt
	}
	job.publishing = true
	s.mu.Unlock()

	observedAt := input.ObservedAt.UTC()
	err := s.archive(c.Request.Context(), key, crops, &result, &observedAt)
	s.mu.Lock()
	job.publishing = false
	if err == nil {
		for i := range result.Cats {
			result.Cats[i].Publishable = false
		}
		job.Result, job.Published = &result, true
		s.releaseCrops(job)
	}
	reply := *job
	s.mu.Unlock()
	if err != nil {
		writeDBError(c, err)
		return
	}
	c.JSON(http.StatusOK, reply)
}
