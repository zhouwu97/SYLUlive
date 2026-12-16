package campuscats

import (
	"math"
	"time"
)

// WGS84，浑南校区南屏中路6号。边界数据 © OpenStreetMap contributors（ODbL）。
// https://www.openstreetmap.org/way/53696355，版本 8；https://www.openstreetmap.org/copyright
var hunnanRing = [...][2]float64{
	{123.4751348, 41.7255661},
	{123.4772779, 41.7248055},
	{123.4779596, 41.7242987},
	{123.4783803, 41.7235082},
	{123.4804134, 41.7237725},
	{123.4813146, 41.7234842},
	{123.4820871, 41.7208416},
	{123.4822330, 41.7207175},
	{123.4825335, 41.7206126},
	{123.4845762, 41.7206174},
	{123.4944896, 41.7255661},
	{123.4998236, 41.7281460},
	{123.4991107, 41.7303218},
}

// CampusAreas 使用校界内的近似网格点，地点名称由发布者另外填写。
var CampusAreas = []struct {
	ID   string `json:"id"`
	Name string `json:"name"`
	Lat  int    `json:"lat"`
	Lon  int    `json:"lon"`
}{
	{"west", "校区西侧", 41725, 123480},
	{"central", "校区中部", 41726, 123486},
	{"east", "校区东侧", 41728, 123496},
}

func HasCampusArea(id string) bool {
	for _, area := range CampusAreas {
		if area.ID == id {
			return true
		}
	}
	return false
}

// 现场模式用相机打开前、返回后的两次系统定位包住本次拍摄；不把编辑页按钮的时间当作快门时间。
type cameraWindow struct {
	Lat      int       `json:"start_lat_e3"`
	Lon      int       `json:"start_lon_e3"`
	Accuracy *float64  `json:"start_accuracy_m"`
	FirstFix time.Time `json:"start_fix_at"`
	Opened   time.Time `json:"opened_at"`
	Returned time.Time `json:"returned_at"`
	LastFix  time.Time `json:"end_fix_at"`
}

type sightingSite struct {
	Capture    *cameraWindow `json:"capture,omitempty"`
	Lat        int           `json:"lat_e3"`
	Lon        int           `json:"lon_e3"`
	Source     string        `json:"source"`
	Accuracy   *float64      `json:"accuracy_m,omitempty"`
	CapturedAt *time.Time    `json:"captured_at,omitempty"`
}

// 判定网格中心到最近校界的距离。量化半对角线与现场测量误差都必须落在校内。
func campusAdmission(p *sightingSite, now time.Time) (string, string) {
	if p == nil || (p.Source != "photo" && p.Source != "camera") {
		return "campus_cat_site_required", "仅接受沈阳理工大学校内的猫。请选择带拍摄地点的原图，或在校内现场拍照定位。"
	}
	const north = 111100.
	east := north * math.Cos(41.726*math.Pi/180)
	margin := .0005 * math.Hypot(east, north)
	lon, lat := float64(p.Lon)/1000, float64(p.Lat)/1000
	var accuracy float64
	if p.Accuracy != nil {
		accuracy = *p.Accuracy
	}
	if p.Source == "camera" {
		w := p.Capture
		if w == nil || w.Accuracy == nil || p.Accuracy == nil || p.CapturedAt == nil ||
			w.FirstFix.IsZero() || w.LastFix.IsZero() || w.Opened.Before(w.FirstFix.Add(-2*time.Second)) ||
			w.Opened.Sub(w.FirstFix) > 15*time.Second || w.Returned.Before(w.Opened) || w.Returned.Sub(w.Opened) > 90*time.Second ||
			w.LastFix.Before(w.Returned.Add(-2*time.Second)) || w.LastFix.Sub(w.Returned) > 20*time.Second ||
			w.LastFix.Before(w.FirstFix) || w.LastFix.After(now.Add(time.Minute)) || now.Sub(w.Returned) > 5*time.Minute ||
			p.CapturedAt.Before(w.Opened.Add(-2*time.Second)) || p.CapturedAt.After(w.Returned.Add(2*time.Second)) ||
			*w.Accuracy <= 0 || *p.Accuracy <= 0 {
			return "campus_cat_site_required", "缺少与本次拍照同时采集的位置，或拍摄已超时，请在目击现场重拍。"
		}
		dx := (float64(w.Lon)/1000 - lon)
		dy := (float64(w.Lat)/1000 - lat)
		gap := math.Hypot(dx*east, dy*north)
		if gap > 150 {
			return "campus_cat_site_uncertain", "拍摄前后位置变化过大，不能核验本次目击。"
		}
		// 用包住两个网格和各自误差的圆核验，不能跨越凹形校界。
		lon += dx / 2
		lat += dy / 2
		margin += gap / 2
		accuracy = math.Max(accuracy, *w.Accuracy)
	}
	if accuracy < 0 || accuracy > 250 || (p.Accuracy != nil && *p.Accuracy < 0) {
		return "campus_cat_site_uncertain", "定位范围过大，不能确认目击地点在校内。"
	}
	margin += accuracy
	inside := false
	nearest := math.Inf(1)
	prev := hunnanRing[len(hunnanRing)-1]
	for _, v := range hunnanRing {
		ax, ay := (prev[0]-lon)*east, (prev[1]-lat)*north
		bx, by := (v[0]-lon)*east, (v[1]-lat)*north
		if (ay > 0) != (by > 0) && ax-ay*(bx-ax)/(by-ay) > 0 {
			inside = !inside
		}
		dx, dy := bx-ax, by-ay
		t := math.Max(0, math.Min(1, -(ax*dx+ay*dy)/(dx*dx+dy*dy)))
		nearest = math.Min(nearest, math.Hypot(ax+t*dx, ay+t*dy))
		prev = v
	}
	if !inside {
		return "campus_cat_outside_campus", "目击地点不在沈阳理工大学浑南校区，不能识别或投稿。"
	}
	if nearest <= margin {
		return "campus_cat_site_uncertain", "目击地点靠近校界，无法确认完全位于校内，本次不收录。"
	}
	return "", ""
}
