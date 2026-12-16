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
	site        sightingSite
	key         taskKey
	photo       []byte
	publish     bool
	stage       bool
	referenceID uint
}

type task struct {
	Site       sightingSite       `json:"verified_site"`
	ID         string             `json:"id"`
	State      string             `json:"state"`
	Code       string             `json:"code,omitempty"`
	Result     *recognitionResult `json:"result,omitempty"`
	Published  bool               `json:"published,omitempty"`
	created    time.Time
	crops      []stagedSighting
	cropBytes  int
	publishing bool
}

type recognitionResult struct {
	SceneStatus       string         `json:"scene_status"`
	ReferenceComplete bool           `json:"reference_complete"`
	Cats              []regionResult `json:"cats"`
}

type regionResult struct {
	Box         []float64   `json:"box"`
	Candidates  []candidate `json:"candidates"`
	Decision    string      `json:"decision,omitempty"`
	SightingID  uint        `json:"sighting_id,omitempty"`
	CatID       *uint       `json:"cat_id,omitempty"`
	Publishable bool        `json:"publishable,omitempty"`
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
		Site        *sightingSite `json:"site"`
		Photo       []byte        `json:"photo"`
		Cloud       bool          `json:"cloud_photo"`
		Publish     bool          `json:"publish_photo"`
		Stage       bool          `json:"stage_publication"`
		ReferenceID uint          `json:"reference_cat_id"`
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
	case input.Stage && input.Publish:
		writeError(c, http.StatusBadRequest, "campus_cat_invalid_publication", "请先识别，再确认公开投稿。")
		return
	}

	if code, msg := campusAdmission(input.Site, time.Now()); code != "" {
		writeError(c, http.StatusUnprocessableEntity, code, msg)
		return
	}

	input.Site.Capture = nil
	reply, status, accepted := s.admit(work{
		site: *input.Site,
		key:  key, photo: input.Photo, publish: input.Publish,
		stage: input.Stage, referenceID: input.ReferenceID,
	})
	if status == http.StatusTooManyRequests {
		writeError(c, status, "campus_cat_recognition_limit", "近期识别次数已达上限，请稍后重试。")
		return
	}
	c.JSON(status, reply)
}

func (s *Service) admit(request work) (task, int, bool) {
	s.mu.Lock()
	defer s.mu.Unlock()
	now := time.Now()
	count := 0
	for current, job := range s.jobs {
		if now.Sub(job.created) >= recognitionLifetime {
			s.removeTask(current, job)
		} else if current == request.key {
			return *job, http.StatusAccepted, false
		} else if current.owner == request.key.owner {
			count++
		}
	}
	if count >= userTaskLimit {
		return task{}, http.StatusTooManyRequests, false
	}
	job := &task{Site: request.site, ID: request.key.id, State: "queued", created: now}
	s.jobs[request.key] = job
	s.queue <- request
	return *job, http.StatusAccepted, true
}

// 仅在持有识别任务锁时释放暂存图像。
func (s *Service) releaseCrops(job *task) {
	s.stagedBytes -= job.cropBytes
	job.crops, job.cropBytes = nil, 0
}

func (s *Service) removeTask(key taskKey, job *task) {
	s.releaseCrops(job)
	delete(s.jobs, key)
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
			result, crops, code := s.process(ctx, work)
			size := 0
			for _, crop := range crops {
				size += len(crop.Crop) + len(crop.Thumb)
			}
			s.mu.Lock()
			if s.jobs[work.key] != job {
				s.mu.Unlock()
				continue
			}
			if size > stagedCropLimit-s.stagedBytes {
				result, crops, size, code = nil, nil, 0, "campus_cat_preview_busy"
			}
			job.crops, job.cropBytes = crops, size
			s.stagedBytes += size
			job.Result, job.Code = result, code
			job.State = "done"
			if code != "" {
				job.State = "failed"
			}
			s.mu.Unlock()
		}
	}
}

func (s *Service) process(ctx context.Context, job work) (*recognitionResult, []stagedSighting, string) {
	if err := checkAccount(s.db.WithContext(ctx), job.key.owner, false); err != nil {
		if errors.Is(err, gorm.ErrRecordNotFound) {
			return nil, nil, "campus_cat_account_unavailable"
		}
		return nil, nil, "campus_cat_service_unavailable"
	}
	photo, err := preparePhoto(job.photo)
	if err != nil {
		return nil, nil, "campus_cat_invalid_photo"
	}

	refs, complete, err := s.references(ctx, job.referenceID)
	if err != nil {
		return nil, nil, "campus_cat_service_unavailable"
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
		return nil, nil, "campus_cat_vision_failed"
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
		if !job.publish && !job.stage {
			continue
		}
		if !cat.Publishable {
			result.Cats[i].Decision = "private"
			continue
		}
		crop, thumb, err := prepareCrops(photo, cat.Box)
		if err != nil {
			return nil, nil, "campus_cat_invalid_photo"
		}
		result.Cats[i].Publishable = job.stage
		sightings = append(sightings, stagedSighting{Index: i, Model: cat, Crop: crop, Thumb: thumb})
	}
	if job.publish && len(sightings) > 0 {
		if err := s.archive(ctx, job.key, sightings, result, nil); err != nil {
			return nil, nil, "campus_cat_archive_failed"
		}
		sightings = nil
	}
	return result, sightings, ""
}
