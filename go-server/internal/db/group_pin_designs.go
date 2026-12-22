package db

import (
	"context"
	"encoding/json"
	"errors"

	"github.com/google/uuid"
	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgtype"

	"github.com/lrprojects/monaserver/internal/apperrors"
	dbgen "github.com/lrprojects/monaserver/internal/gen/db"
)

type GroupPinDesign struct {
	Style            string  `json:"style"`
	Name             string  `json:"name"`
	Shape            string  `json:"shape"`
	BodyColor        string  `json:"bodyColor"`
	OutlineColor     string  `json:"outlineColor"`
	OutlineWidth     float64 `json:"outlineWidth"`
	ImageInset       float64 `json:"imageInset"`
	ImageZoom        float64 `json:"imageZoom"`
	ImageAlignmentX  float64 `json:"imageAlignmentX"`
	ImageAlignmentY  float64 `json:"imageAlignmentY"`
	ImageBorderColor string  `json:"imageBorderColor"`
	Badge            string  `json:"badge"`
	Shadow           bool    `json:"shadow"`
}

type GroupPinDesignCatalog struct {
	Revision int64            `json:"revision"`
	Designs  []GroupPinDesign `json:"designs"`
}

func DefaultGroupPinDesign(style string) GroupPinDesign {
	design := GroupPinDesign{
		Style: style, Name: "Classic", Shape: "circle", BodyColor: "#2457D6",
		OutlineColor: "#FFFFFF", OutlineWidth: 2, ImageInset: 2, ImageZoom: 1,
		ImageAlignmentX: 0, ImageAlignmentY: 0, ImageBorderColor: "#FFFFFF",
		Badge: "none", Shadow: true,
	}
	switch style {
	case "moss":
		design.Name, design.BodyColor = "Moss", "#668465"
		design.Shape, design.OutlineColor = "teardrop", "#D6EACD"
	case "sunset":
		design.Name, design.BodyColor = "Sunset", "#D57B50"
		design.Shape, design.OutlineColor = "circle", "#5A2F54"
	case "aurora":
		design.Name, design.BodyColor = "Aurora", "#6D77BA"
		design.Shape, design.OutlineColor = "shield", "#C4F4EF"
		design.Badge = "spark"
	case "seafoam":
		design.Name, design.BodyColor = "Seafoam", "#4F9A91"
		design.Shape, design.OutlineColor = "circle", "#D6F3E9"
	case "honey":
		design.Name, design.BodyColor = "Honey", "#D69B2D"
		design.Shape, design.OutlineColor = "teardrop", "#FFF1C2"
		design.Badge = "sun"
	case "orchid":
		design.Name, design.BodyColor = "Orchid", "#8855A5"
		design.Shape, design.OutlineColor = "shield", "#EDDAF7"
		design.Badge = "star"
	case "copper":
		design.Name, design.BodyColor = "Copper", "#A85B3B"
		design.Shape, design.OutlineColor = "teardrop", "#FFDCC5"
	case "jade":
		design.Name, design.BodyColor = "Jade", "#388E67"
		design.Shape, design.OutlineColor = "circle", "#D4F0DC"
	case "ember":
		design.Name, design.BodyColor = "Ember", "#C74C3D"
		design.Shape, design.OutlineColor = "teardrop", "#FFD6C8"
		design.Badge = "spark"
	case "glacier":
		design.Name, design.BodyColor = "Glacier", "#4895B3"
		design.Shape, design.OutlineColor = "circle", "#D6F4FF"
	case "rose":
		design.Name, design.BodyColor = "Rose", "#C35C84"
		design.Shape, design.OutlineColor = "circle", "#FDE0EB"
	case "midnight":
		design.Name, design.BodyColor = "Midnight", "#4D568E"
		design.Shape, design.OutlineColor = "shield", "#DDE3FF"
		design.Badge = "star"
	}
	return design
}

func (q *Queries) GetGroupPinDesignCatalog(ctx context.Context, groupID uuid.UUID) (GroupPinDesignCatalog, error) {
	row, err := q.g.GetGroupPinDesignCatalog(ctx, pgUUID(groupID))
	if errors.Is(err, pgx.ErrNoRows) {
		return GroupPinDesignCatalog{Revision: 1, Designs: []GroupPinDesign{}}, nil
	}
	if err != nil {
		return GroupPinDesignCatalog{}, err
	}
	var designs []GroupPinDesign
	if err := json.Unmarshal(row.Designs, &designs); err != nil {
		return GroupPinDesignCatalog{}, err
	}
	if designs == nil {
		designs = []GroupPinDesign{}
	}
	return GroupPinDesignCatalog{Revision: row.Revision, Designs: designs}, nil
}

func (q *Queries) UpdateGroupPinDesignCatalog(ctx context.Context, groupID uuid.UUID, expectedRevision int64, designs []GroupPinDesign) (GroupPinDesignCatalog, error) {
	encoded, err := json.Marshal(designs)
	if err != nil {
		return GroupPinDesignCatalog{}, err
	}
	row, err := q.g.UpdateGroupPinDesignCatalog(ctx, dbgen.UpdateGroupPinDesignCatalogParams{
		GroupID:          pgUUID(groupID),
		ExpectedRevision: expectedRevision,
		Designs:          encoded,
	})
	if errors.Is(err, pgx.ErrNoRows) {
		return GroupPinDesignCatalog{}, apperrors.ErrConflict
	}
	if err != nil {
		return GroupPinDesignCatalog{}, err
	}
	var updated []GroupPinDesign
	if err := json.Unmarshal(row.Designs, &updated); err != nil {
		return GroupPinDesignCatalog{}, err
	}
	if updated == nil {
		updated = []GroupPinDesign{}
	}
	return GroupPinDesignCatalog{Revision: row.Revision, Designs: updated}, nil
}

func (q *Queries) ListGroupPinDesignCatalogsByGroupIDs(ctx context.Context, groupIDs []uuid.UUID) (map[uuid.UUID]GroupPinDesignCatalog, error) {
	out := make(map[uuid.UUID]GroupPinDesignCatalog, len(groupIDs))
	if len(groupIDs) == 0 {
		return out, nil
	}
	pgIDs := make([]pgtype.UUID, len(groupIDs))
	for i, id := range groupIDs {
		pgIDs[i] = pgUUID(id)
	}
	rows, err := q.g.ListGroupPinDesignCatalogsByGroupIDs(ctx, pgIDs)
	if err != nil {
		return nil, err
	}
	for _, row := range rows {
		var designs []GroupPinDesign
		if err := json.Unmarshal(row.Designs, &designs); err != nil {
			return nil, err
		}
		if designs == nil {
			designs = []GroupPinDesign{}
		}
		out[goUUID(row.GroupID)] = GroupPinDesignCatalog{Revision: row.Revision, Designs: designs}
	}
	return out, nil
}

func (q *Queries) ListGroupAchievementClaimsByGroupIDs(ctx context.Context, groupIDs []uuid.UUID) (map[uuid.UUID][]int32, error) {
	out := make(map[uuid.UUID][]int32, len(groupIDs))
	if len(groupIDs) == 0 {
		return out, nil
	}
	pgIDs := make([]pgtype.UUID, len(groupIDs))
	for i, id := range groupIDs {
		pgIDs[i] = pgUUID(id)
	}
	rows, err := q.g.ListGroupAchievementClaimsByGroupIDs(ctx, pgIDs)
	if err != nil {
		return nil, err
	}
	for _, row := range rows {
		gid := goUUID(row.GroupID)
		out[gid] = append(out[gid], row.AchievementID)
	}
	return out, nil
}
