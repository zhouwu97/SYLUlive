package handlers

import (
	"testing"

	"shenliyuan/internal/models"
)

func TestNormalizePostType(t *testing.T) {
	tests := []struct {
		name    string
		boardID models.BoardID
		input   string
		want    string
		wantErr bool
	}{
		{
			name:    "empty water post falls back to campus life",
			boardID: models.BoardShuitie,
			input:   "",
			want:    "campus_life",
		},
		{
			name:    "valid water post type is preserved",
			boardID: models.BoardShuitie,
			input:   "competition",
			want:    "competition",
		},
		{
			name:    "invalid water post type is rejected",
			boardID: models.BoardShuitie,
			input:   "admin",
			wantErr: true,
		},
		{
			name:    "market post type keeps original semantics",
			boardID: models.BoardMarket,
			input:   "sell",
			want:    "sell",
		},
		{
			name:    "legacy market sale uses current write type",
			boardID: models.BoardMarket,
			input:   "marketplace_sell",
			want:    "sell",
		},
		{
			name:    "legacy market request uses current write type",
			boardID: models.BoardMarket,
			input:   "marketplace_buy",
			want:    "buy",
		},
		{
			name:    "market empty post type remains empty",
			boardID: models.BoardMarket,
			input:   "",
			want:    "",
		},
	}

	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			got, err := normalizePostType(tt.boardID, tt.input)
			if tt.wantErr {
				if err == nil {
					t.Fatal("expected error, got nil")
				}
				return
			}
			if err != nil {
				t.Fatalf("unexpected error: %v", err)
			}
			if got != tt.want {
				t.Fatalf("got %q, want %q", got, tt.want)
			}
		})
	}
}
