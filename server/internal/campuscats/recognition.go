package campuscats

import (
	"context"
	"encoding/json"
	"errors"
	"io"
	"log"
	"net/http"
	"net/url"
	"regexp"
	"time"

	"github.com/gin-gonic/gin"
	"gorm.io/gorm"

	"shenliyuan/internal/ai"
	"shenliyuan/internal/middleware"
)

var recognitionID = regexp.MustCompile(`^cats-[a-f0-9]{32}$`)

type taskKey struct {
	owner uint
	id    string
}

type work struct {
	key     taskKey
	photo   []byte
	publish bool
}

type task struct {
	ID      string             `json:"id"`
	State   string             `json:"state"`
	Code    string             `json:"code,omitempty"`
	Result  *recognitionResult `json:"result,omitempty"`
	created time.Time
}

type recognitionResult struct {
	SceneStatus       string         `json:"scene_status"`
	ReferenceComplete bool           `json:"reference_complete"`
	Cats              []regionResult `json:"cats"`
}

type regionResult struct {
	Box        []float64   `json:"box"`
	Candidates []candidate `json:"candidates"`
	Decision   string      `json:"decision,omitempty"`
	SightingID uint        `json:"sighting_id,omitempty"`
	CatID      *uint       `json:"cat_id,omitempty"`
}

func (s *Service) submit(c *gin.Context) {
	key := taskKey{owner: c.GetUint("user_id"), id: c.Param("id")}
	if !recognitionID.MatchString(key.id) {
		writeError(c, http.StatusBadRequest, "campus_cat_invalid_job_id", "识别编号无效。")
		return
	}
	if previous, ok := s.findTask(key, false); ok {
		c.JSON(http.StatusAccepted, previous)
		return
	}
	if s.vision == nil {
		writeError(c, http.StatusServiceUnavailable, "campus_cat_vision_unavailable", "识猫暂未开放。")
		return
	}

	// 在读取上传内容前预留一个等待位置，限制排队和上传内存。
	select {
	case s.slots <- struct{}{}:
	default:
		writeError(c, http.StatusServiceUnavailable, "campus_cat_queue_full", "识别繁忙，请稍后重试。")
		return
	}
	accepted := false
	defer func() {
		if !accepted {
			<-s.slots
		}
	}()

	var input struct {
		Photo   []byte `json:"photo"`
		Cloud   bool   `json:"cloud_photo"`
		Publish bool   `json:"publish_photo"`
	}
	data, err := io.ReadAll(c.Request.Body)
	switch {
	case middleware.IsRequestBodyTooLarge(err):
		writeError(c, http.StatusRequestEntityTooLarge, "request_body_too_large", "照片超过上传限制。")
		return
	case err != nil || json.Unmarshal(data, &input) != nil || len(input.Photo) == 0:
		writeError(c, http.StatusBadRequest, "campus_cat_invalid_photo", "请提交有效的照片。")
		return
	case len(input.Photo) > maxPhotoBytes:
		writeError(c, http.StatusRequestEntityTooLarge, "request_body_too_large", "照片超过上传限制。")
		return
	case !input.Cloud:
		writeError(c, http.StatusBadRequest, "campus_cat_consent_required", "请先确认照片将由统一 AI 服务识别。")
		return
	}

	reply, status, accepted := s.admit(key, input.Photo, input.Publish)
	if status == http.StatusTooManyRequests {
		writeError(c, status, "campus_cat_recognition_limit", "近期识别次数已达上限，请稍后重试。")
		return
	}
	c.JSON(status, reply)
}

func (s *Service) admit(key taskKey, photo []byte, publish bool) (task, int, bool) {
	s.mu.Lock()
	defer s.mu.Unlock()
	now := time.Now()
	count := 0
	for current, job := range s.jobs {
		if now.Sub(job.created) >= recognitionLifetime {
			delete(s.jobs, current)
		} else if current == key {
			return *job, http.StatusAccepted, false
		} else if current.owner == key.owner {
			count++
		}
	}
	if count >= userTaskLimit {
		return task{}, http.StatusTooManyRequests, false
	}
	job := &task{ID: key.id, State: "queued", created: now}
	s.jobs[key] = job
	s.queue <- work{key: key, photo: photo, publish: publish}
	return *job, http.StatusAccepted, true
}

func (s *Service) findTask(key taskKey, latest bool) (task, bool) {
	s.mu.Lock()
	defer s.mu.Unlock()
	now := time.Now()
	if !latest {
		job := s.jobs[key]
		if job != nil && now.Sub(job.created) < recognitionLifetime {
			return *job, true
		}
		return task{}, false
	}
	var last *task
	for current, job := range s.jobs {
		if current.owner == key.owner && now.Sub(job.created) < recognitionLifetime &&
			(last == nil || job.created.After(last.created)) {
			last = job
		}
	}
	if last == nil {
		return task{}, false
	}
	return *last, true
}

func (s *Service) lookup(c *gin.Context, latest bool) {
	job, ok := s.findTask(taskKey{owner: c.GetUint("user_id"), id: c.Param("id")}, latest)
	if !ok {
		writeError(c, http.StatusNotFound, "campus_cat_recognition_missing", "这次识别已过期或不存在。")
		return
	}
	c.JSON(http.StatusOK, job)
}

func (s *Service) latest(c *gin.Context) { s.lookup(c, true) }
func (s *Service) get(c *gin.Context)    { s.lookup(c, false) }

func (s *Service) run(ctx context.Context) {
	for ctx.Err() == nil {
		select {
		case <-ctx.Done():
			return
		case work := <-s.queue:
			<-s.slots
			s.mu.Lock()
			job := s.jobs[work.key]
			if job != nil {
				job.State = "running"
			}
			s.mu.Unlock()
			if job == nil {
				continue
			}
			result, code := s.process(ctx, work)
			s.mu.Lock()
			job.Result, job.Code = result, code
			job.State = "done"
			if code != "" {
				job.State = "failed"
			}
			s.mu.Unlock()
		}
	}
}

func (s *Service) process(ctx context.Context, job work) (*recognitionResult, string) {
	if err := checkAccount(s.db.WithContext(ctx), job.key.owner, false); err != nil {
		if errors.Is(err, gorm.ErrRecordNotFound) {
			return nil, "campus_cat_account_unavailable"
		}
		return nil, "campus_cat_service_unavailable"
	}
	photo, err := preparePhoto(job.photo)
	if err != nil {
		return nil, "campus_cat_invalid_photo"
	}

	refs, complete, err := s.references(ctx)
	if err != nil {
		return nil, "campus_cat_service_unavailable"
	}
	detected, err := recognize(ctx, s.vision, photo, refs)
	if err != nil {
		class := "invalid_response"
		var providerError *ai.ProviderError
		var transportError *url.Error
		switch {
		case errors.As(err, &providerError):
			class = providerError.Class
		case errors.As(err, &transportError):
			class = "transport_error"
		}
		log.Printf("校园猫视觉识别失败，类别=%s", class)
		return nil, "campus_cat_vision_failed"
	}
	result := &recognitionResult{
		SceneStatus: "no_cat", ReferenceComplete: complete, Cats: make([]regionResult, len(detected)),
	}
	if len(detected) > 0 {
		result.SceneStatus = "cats"
	}
	var sightings []stagedSighting
	for i, cat := range detected {
		box := cat.Box
		result.Cats[i] = regionResult{
			Box: []float64{box[0], box[1], box[2] - box[0], box[3] - box[1]}, Candidates: cat.Candidates,
		}
		if !job.publish {
			continue
		}
		if !cat.Publishable {
			result.Cats[i].Decision = "private"
			continue
		}
		crop, thumb, err := prepareCrops(photo, cat.Box)
		if err != nil {
			return nil, "campus_cat_invalid_photo"
		}
		sightings = append(sightings, stagedSighting{Index: i, Model: cat, Crop: crop, Thumb: thumb})
	}
	if len(sightings) > 0 {
		if err := s.archive(ctx, job.key, sightings, result); err != nil {
			return nil, "campus_cat_archive_failed"
		}
	}
	return result, ""
}
