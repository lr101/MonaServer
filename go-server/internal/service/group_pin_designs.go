package service

import (
	"context"
	"math"
	"regexp"

	"github.com/google/uuid"

	"github.com/lrprojects/monaserver/internal/apperrors"
	"github.com/lrprojects/monaserver/internal/db"
)

var (
	ErrInvalidGroupPinDesign     = apperrors.New(400, "invalid group pin design")
	ErrGroupPinDesignUnavailable = apperrors.New(503, "group pin design storage unavailable")
	ErrGroupPinStyleLocked       = apperrors.New(403, "group pin style is not unlocked")
)

type GroupPinDesignCatalogStore interface {
	GetGroupAchievementProgress(context.Context, uuid.UUID) ([]db.GroupAchievementProgress, error)
	IsGroupPinStyleUnlocked(context.Context, uuid.UUID, string) (bool, error)
	GetGroupPinDesignCatalog(context.Context, uuid.UUID) (db.GroupPinDesignCatalog, error)
	UpdateGroupPinDesignCatalog(context.Context, uuid.UUID, int64, []db.GroupPinDesign) (db.GroupPinDesignCatalog, error)
}

type GroupPinDesignCatalogBulkStore interface {
	ListGroupPinDesignCatalogsByGroupIDs(context.Context, []uuid.UUID) (map[uuid.UUID]db.GroupPinDesignCatalog, error)
	ListGroupAchievementClaimsByGroupIDs(context.Context, []uuid.UUID) (map[uuid.UUID][]int32, error)
}

type GroupPinDesignCatalogService struct {
	store GroupPinDesignCatalogStore
}

func NewGroupPinDesignCatalogService(store GroupPinDesignCatalogStore) *GroupPinDesignCatalogService {
	return &GroupPinDesignCatalogService{store: store}
}

func (s *GroupPinDesignCatalogService) Get(ctx context.Context, groupID uuid.UUID) (db.GroupPinDesignCatalog, error) {
	if s == nil || s.store == nil {
		return db.GroupPinDesignCatalog{}, ErrGroupPinDesignUnavailable
	}
	stored, err := s.store.GetGroupPinDesignCatalog(ctx, groupID)
	if err != nil {
		return db.GroupPinDesignCatalog{}, err
	}
	if bulk, ok := s.store.(GroupPinDesignCatalogBulkStore); ok {
		claims, err := bulk.ListGroupAchievementClaimsByGroupIDs(ctx, []uuid.UUID{groupID})
		if err != nil {
			return db.GroupPinDesignCatalog{}, err
		}
		return mergeGroupPinDesignCatalogClaims(stored, claims[groupID]), nil
	}
	progress, err := s.store.GetGroupAchievementProgress(ctx, groupID)
	if err != nil {
		return db.GroupPinDesignCatalog{}, err
	}
	return mergeGroupPinDesignCatalog(stored, progress), nil
}

func (s *GroupPinDesignCatalogService) GetMany(ctx context.Context, groupIDs []uuid.UUID) (map[uuid.UUID]db.GroupPinDesignCatalog, error) {
	out := make(map[uuid.UUID]db.GroupPinDesignCatalog, len(groupIDs))
	if len(groupIDs) == 0 {
		return out, nil
	}
	if s == nil || s.store == nil {
		return nil, ErrGroupPinDesignUnavailable
	}
	bulk, ok := s.store.(GroupPinDesignCatalogBulkStore)
	if !ok {
		for _, id := range groupIDs {
			cat, err := s.Get(ctx, id)
			if err != nil {
				return nil, err
			}
			out[id] = cat
		}
		return out, nil
	}
	storedByGroup, err := bulk.ListGroupPinDesignCatalogsByGroupIDs(ctx, groupIDs)
	if err != nil {
		return nil, err
	}
	claimsByGroup, err := bulk.ListGroupAchievementClaimsByGroupIDs(ctx, groupIDs)
	if err != nil {
		return nil, err
	}
	for _, id := range groupIDs {
		stored, ok := storedByGroup[id]
		if !ok {
			stored = db.GroupPinDesignCatalog{Revision: 1, Designs: []db.GroupPinDesign{}}
		}
		unlocked := map[string]bool{"classic": true}
		for _, achID := range claimsByGroup[id] {
			if style := db.RewardPinStyleForGroupAchievementID(achID); style != "" {
				unlocked[style] = true
			}
		}
		overrides := make(map[string]db.GroupPinDesign, len(stored.Designs))
		for _, design := range stored.Designs {
			design = normalizeGroupPinDesign(design)
			overrides[design.Style] = design
		}
		designs := make([]db.GroupPinDesign, 0, len(unlocked))
		for _, style := range db.GroupPinStyles() {
			if !unlocked[style] {
				continue
			}
			design, ok := overrides[style]
			if !ok {
				design = db.DefaultGroupPinDesign(style)
			}
			designs = append(designs, design)
		}
		out[id] = db.GroupPinDesignCatalog{Revision: stored.Revision, Designs: designs}
	}
	return out, nil
}

func mergeGroupPinDesignCatalogClaims(stored db.GroupPinDesignCatalog, claimIDs []int32) db.GroupPinDesignCatalog {
	unlocked := map[string]bool{"classic": true}
	for _, achID := range claimIDs {
		if style := db.RewardPinStyleForGroupAchievementID(achID); style != "" {
			unlocked[style] = true
		}
	}
	overrides := make(map[string]db.GroupPinDesign, len(stored.Designs))
	for _, design := range stored.Designs {
		design = normalizeGroupPinDesign(design)
		overrides[design.Style] = design
	}
	designs := make([]db.GroupPinDesign, 0, len(unlocked))
	for _, style := range db.GroupPinStyles() {
		if !unlocked[style] {
			continue
		}
		design, ok := overrides[style]
		if !ok {
			design = db.DefaultGroupPinDesign(style)
		}
		designs = append(designs, design)
	}
	return db.GroupPinDesignCatalog{Revision: stored.Revision, Designs: designs}
}

func mergeGroupPinDesignCatalog(stored db.GroupPinDesignCatalog, progress []db.GroupAchievementProgress) db.GroupPinDesignCatalog {
	unlocked := map[string]bool{"classic": true}
	for _, achievement := range progress {
		if achievement.Claimed && achievement.RewardPinStyle != "" {
			unlocked[achievement.RewardPinStyle] = true
		}
	}
	overrides := make(map[string]db.GroupPinDesign, len(stored.Designs))
	for _, design := range stored.Designs {
		design = normalizeGroupPinDesign(design)
		overrides[design.Style] = design
	}

	designs := make([]db.GroupPinDesign, 0, len(unlocked))
	for _, style := range db.GroupPinStyles() {
		if !unlocked[style] {
			continue
		}
		design, ok := overrides[style]
		if !ok {
			design = db.DefaultGroupPinDesign(style)
		}
		designs = append(designs, design)
	}
	return db.GroupPinDesignCatalog{Revision: stored.Revision, Designs: designs}
}

func (s *GroupPinDesignCatalogService) Update(ctx context.Context, groupID uuid.UUID, expectedRevision int64, design db.GroupPinDesign) (db.GroupPinDesignCatalog, error) {
	if s == nil || s.store == nil {
		return db.GroupPinDesignCatalog{}, ErrGroupPinDesignUnavailable
	}
	design = normalizeGroupPinDesign(design)
	if expectedRevision < 1 || !validGroupPinDesign(design) {
		return db.GroupPinDesignCatalog{}, ErrInvalidGroupPinDesign
	}
	if design.Style == "classic" {
		return db.GroupPinDesignCatalog{}, ErrGroupPinStyleLocked
	}
	unlocked, err := s.store.IsGroupPinStyleUnlocked(ctx, groupID, design.Style)
	if err != nil {
		return db.GroupPinDesignCatalog{}, err
	}
	if !unlocked {
		return db.GroupPinDesignCatalog{}, ErrGroupPinStyleLocked
	}
	design.Name = db.DefaultGroupPinDesign(design.Style).Name

	stored, err := s.store.GetGroupPinDesignCatalog(ctx, groupID)
	if err != nil {
		return db.GroupPinDesignCatalog{}, err
	}
	if stored.Revision != expectedRevision {
		return db.GroupPinDesignCatalog{}, apperrors.ErrConflict
	}
	designs := make([]db.GroupPinDesign, 0, len(stored.Designs)+1)
	updated := false
	for _, current := range stored.Designs {
		if current.Style == design.Style {
			designs = append(designs, design)
			updated = true
		} else {
			designs = append(designs, current)
		}
	}
	if !updated {
		designs = append(designs, design)
	}
	updatedCatalog, err := s.store.UpdateGroupPinDesignCatalog(ctx, groupID, expectedRevision, designs)
	if err != nil {
		return db.GroupPinDesignCatalog{}, err
	}
	if bulk, ok := s.store.(GroupPinDesignCatalogBulkStore); ok {
		claims, err := bulk.ListGroupAchievementClaimsByGroupIDs(ctx, []uuid.UUID{groupID})
		if err != nil {
			return db.GroupPinDesignCatalog{}, err
		}
		return mergeGroupPinDesignCatalogClaims(updatedCatalog, claims[groupID]), nil
	}
	progress, err := s.store.GetGroupAchievementProgress(ctx, groupID)
	if err != nil {
		return db.GroupPinDesignCatalog{}, err
	}
	return mergeGroupPinDesignCatalog(updatedCatalog, progress), nil
}

func normalizeGroupPinDesign(design db.GroupPinDesign) db.GroupPinDesign {
	design.Badge = db.DefaultGroupPinDesign(design.Style).Badge
	design.Shadow = true
	return design
}

var groupPinHexColor = regexp.MustCompile(`^#[0-9A-Fa-f]{6}$`)

func validGroupPinDesign(design db.GroupPinDesign) bool {
	if !db.ValidGroupPinStyle(design.Style) {
		return false
	}
	if design.Shape != "teardrop" && design.Shape != "circle" && design.Shape != "shield" {
		return false
	}
	if !groupPinHexColor.MatchString(design.BodyColor) || !groupPinHexColor.MatchString(design.OutlineColor) || !groupPinHexColor.MatchString(design.ImageBorderColor) {
		return false
	}
	if !inRange(design.OutlineWidth, 0, 5) || !inRange(design.ImageInset, 0, 8) || !inRange(design.ImageZoom, 1, 2.5) || !inRange(design.ImageAlignmentX, -1, 1) || !inRange(design.ImageAlignmentY, -1, 1) {
		return false
	}
	switch design.Badge {
	case "none", "star", "leaf", "sun", "spark":
		return true
	default:
		return false
	}
}

func inRange(value, minimum, maximum float64) bool {
	return !math.IsNaN(value) && !math.IsInf(value, 0) && value >= minimum && value <= maximum
}
