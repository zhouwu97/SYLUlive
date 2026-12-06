package models

import "fmt"

// AppealAppellantNotification 描述历史申诉的结果通知。
type AppealAppellantNotification struct {
	Type     string
	Content  string
	DedupKey string
	// PostScoped 表示帖子类复核结果可直接定位到相应帖子。
	PostScoped bool
}

// ResolveAppealAppellantNotification 推导申诉人的主通知。
//
// 一次结案只产生一条。此前帖子类申诉同时发 appeal_result 与
// appeal_approved / appeal_rejected，作者会连续收到「申诉已通过」+
// 「申诉结案结果」两条指向同一件事的通知。
//
// 只有目标本身是帖子的申诉才改挂 PostID：回复类申诉的 PostID 只是所属帖子，
// 指向它并向申诉人宣称「帖子已恢复展示」是错的。
func ResolveAppealAppellantNotification(
	appeal Appeal,
	closedByHumanReview bool,
) AppealAppellantNotification {
	closed := appeal.Status == AppealStatusPass || appeal.Status == AppealStatusReject
	if appeal.TargetType == "post" && appeal.PostID > 0 && closed {
		if appeal.Status == AppealStatusPass {
			return AppealAppellantNotification{
				Type:       NotificationTypeAppealApproved,
				Content:    "经复核，帖子的限制已解除，现已恢复正常公开展示。",
				DedupKey:   fmt.Sprintf("appeal-approved:%d", appeal.ID),
				PostScoped: true,
			}
		}
		return AppealAppellantNotification{
			Type:       NotificationTypeAppealRejected,
			Content:    "申诉未通过：经复核原处理结果维持不变。你仍可以修改帖子后提交整改复审。",
			DedupKey:   fmt.Sprintf("appeal-rejected:%d", appeal.ID),
			PostScoped: true,
		}
	}
	if appeal.Status == AppealStatusReview {
		return AppealAppellantNotification{
			Type:     NotificationTypeAppealReviewRequired,
			Content:  "历史申诉已转交独立管理员复核，请等待最终结果。",
			DedupKey: fmt.Sprintf("appeal-review-required:%d:appellant", appeal.ID),
		}
	}
	content := "历史申诉已结案。"
	if closedByHumanReview {
		if appeal.Status == AppealStatusPass {
			content = "人工复核通过，原处理已撤销。"
		} else {
			content = "人工复核已完成，维持原处理。"
		}
	}
	return AppealAppellantNotification{
		Type:     NotificationTypeAppealResult,
		Content:  content,
		DedupKey: fmt.Sprintf("appeal-result:%d:appellant", appeal.ID),
	}
}
