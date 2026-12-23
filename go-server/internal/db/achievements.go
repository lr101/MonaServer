package db

import (
	"context"
	"time"

	"github.com/google/uuid"
	dbgen "github.com/lrprojects/monaserver/internal/gen/db"
)

const userAchievementDefinitionVersion int32 = 8

type AchievementDef struct {
	ID                int32
	Name              string
	Description       string
	Track             string
	Difficulty        string
	RewardXP          int32
	DefinitionVersion int32
	Threshold         int32
	ThresholdUp       bool
}

var achievementDefs = []AchievementDef{
	{
		ID: 0, Name: "Traveler", Description: "Add sticks in two different countries.",
		Track: "places", Difficulty: "easy", RewardXP: 20, DefinitionVersion: userAchievementDefinitionVersion,
		Threshold: 2, ThresholdUp: true,
	},
	{
		ID: 2, Name: "Joiner", Description: "Join two groups.",
		Track: "groups", Difficulty: "easy", RewardXP: 20, DefinitionVersion: userAchievementDefinitionVersion,
		Threshold: 2, ThresholdUp: true,
	},
	{
		ID: 3, Name: "Creator", Description: "Add two sticks.",
		Track: "sticks", Difficulty: "easy", RewardXP: 20, DefinitionVersion: userAchievementDefinitionVersion,
		Threshold: 2, ThresholdUp: true,
	},
	{
		ID: 4, Name: "Regular", Description: "Join five groups.",
		Track: "groups", Difficulty: "medium", RewardXP: 0, DefinitionVersion: userAchievementDefinitionVersion,
		Threshold: 5, ThresholdUp: true,
	},
	{
		ID: 5, Name: "Supporter", Description: "Give likes to twenty sticks from other people.",
		Track: "likes_given", Difficulty: "easy", RewardXP: 20, DefinitionVersion: userAchievementDefinitionVersion,
		Threshold: 20, ThresholdUp: true,
	},
	{
		ID: 6, Name: "Popular", Description: "Receive twenty likes on your sticks.",
		Track: "likes_received", Difficulty: "easy", RewardXP: 20, DefinitionVersion: userAchievementDefinitionVersion,
		Threshold: 20, ThresholdUp: true,
	},
	{
		ID: 7, Name: "Advocate", Description: "Give likes to two hundred sticks from other people.",
		Track: "likes_given", Difficulty: "medium", RewardXP: 0, DefinitionVersion: userAchievementDefinitionVersion,
		Threshold: 200, ThresholdUp: true,
	},
	{
		ID: 8, Name: "Favorite", Description: "Receive 200 likes on your sticks.",
		Track: "likes_received", Difficulty: "medium", RewardXP: 0, DefinitionVersion: userAchievementDefinitionVersion,
		Threshold: 200, ThresholdUp: true,
	},
	{
		ID: 9, Name: "Collector", Description: "Add forty sticks.",
		Track: "sticks", Difficulty: "medium", RewardXP: 0, DefinitionVersion: userAchievementDefinitionVersion,
		Threshold: 40, ThresholdUp: true,
	},
	{
		ID: 10, Name: "Explorer", Description: "Add sticks in ten different countries.",
		Track: "places", Difficulty: "medium", RewardXP: 0, DefinitionVersion: userAchievementDefinitionVersion,
		Threshold: 10, ThresholdUp: true,
	},
	{
		ID: 11, Name: "Adventurer", Description: "Add sticks in 25 different countries.",
		Track: "places", Difficulty: "hard", RewardXP: 0, DefinitionVersion: userAchievementDefinitionVersion,
		Threshold: 25, ThresholdUp: true,
	},
	{
		ID: 12, Name: "Veteran", Description: "Add two hundred sticks.",
		Track: "sticks", Difficulty: "hard", RewardXP: 0, DefinitionVersion: userAchievementDefinitionVersion,
		Threshold: 200, ThresholdUp: true,
	},
	{
		ID: 13, Name: "Contributor", Description: "Add sticks in three different groups.",
		Track: "contributing_groups", Difficulty: "medium", RewardXP: 0, DefinitionVersion: userAchievementDefinitionVersion,
		Threshold: 3, ThresholdUp: true,
	},
	{
		ID: 14, Name: "Champion", Description: "Give likes to four hundred sticks from other people.",
		Track: "likes_given", Difficulty: "hard", RewardXP: 0, DefinitionVersion: userAchievementDefinitionVersion,
		Threshold: 400, ThresholdUp: true,
	},
	{
		ID: 15, Name: "Celebrity", Description: "Receive 400 likes on your sticks.",
		Track: "likes_received", Difficulty: "hard", RewardXP: 0, DefinitionVersion: userAchievementDefinitionVersion,
		Threshold: 400, ThresholdUp: true,
	},
	{
		ID: 16, Name: "Legend", Description: "Add 400 sticks.",
		Track: "sticks", Difficulty: "hard", RewardXP: 0, DefinitionVersion: userAchievementDefinitionVersion,
		Threshold: 400, ThresholdUp: true,
	},
	{
		ID: 17, Name: "Storyteller", Description: "Have photos on two of your sticks.",
		Track: "photos", Difficulty: "easy", RewardXP: 20, DefinitionVersion: userAchievementDefinitionVersion,
		Threshold: 2, ThresholdUp: true,
	},
	{
		ID: 18, Name: "Photographer", Description: "Have photos on 40 of your sticks.",
		Track: "photos", Difficulty: "medium", RewardXP: 0, DefinitionVersion: userAchievementDefinitionVersion,
		Threshold: 40, ThresholdUp: true,
	},
	{
		ID: 19, Name: "Curator", Description: "Have photos on 200 of your sticks.",
		Track: "photos", Difficulty: "hard", RewardXP: 0, DefinitionVersion: userAchievementDefinitionVersion,
		Threshold: 200, ThresholdUp: true,
	},
	{
		ID: 20, Name: "Voyager", Description: "Add sticks in 50 different countries.",
		Track: "places", Difficulty: "hard", RewardXP: 0, DefinitionVersion: userAchievementDefinitionVersion,
		Threshold: 50, ThresholdUp: true,
	},
	{
		ID: 21, Name: "Builder", Description: "Add sticks in ten different groups.",
		Track: "contributing_groups", Difficulty: "hard", RewardXP: 0, DefinitionVersion: userAchievementDefinitionVersion,
		Threshold: 10, ThresholdUp: true,
	},
	{
		ID: 22, Name: "Patron", Description: "Give likes to 1,000 sticks from other people.",
		Track: "likes_given", Difficulty: "hard", RewardXP: 0, DefinitionVersion: userAchievementDefinitionVersion,
		Threshold: 1000, ThresholdUp: true,
	},
	{
		ID: 23, Name: "Icon", Description: "Receive 1,000 likes on your sticks.",
		Track: "likes_received", Difficulty: "hard", RewardXP: 0, DefinitionVersion: userAchievementDefinitionVersion,
		Threshold: 1000, ThresholdUp: true,
	},
	{
		ID: 24, Name: "Refresher", Description: "Add a photo update to a stick.",
		Track: "updates", Difficulty: "easy", RewardXP: 20, DefinitionVersion: userAchievementDefinitionVersion,
		Threshold: 1, ThresholdUp: true,
	},
	{
		ID: 25, Name: "Chronicler", Description: "Add 10 photo updates.",
		Track: "updates", Difficulty: "medium", RewardXP: 0, DefinitionVersion: userAchievementDefinitionVersion,
		Threshold: 10, ThresholdUp: true,
	},
	{
		ID: 26, Name: "Archivist", Description: "Add 50 photo updates.",
		Track: "updates", Difficulty: "hard", RewardXP: 0, DefinitionVersion: userAchievementDefinitionVersion,
		Threshold: 50, ThresholdUp: true,
	},
	{
		ID: 27, Name: "Spotter", Description: "Mark a stick as gone.",
		Track: "gone_pins", Difficulty: "easy", RewardXP: 20, DefinitionVersion: userAchievementDefinitionVersion,
		Threshold: 1, ThresholdUp: true,
	},
	{
		ID: 28, Name: "Caretaker", Description: "Mark 10 sticks as gone.",
		Track: "gone_pins", Difficulty: "medium", RewardXP: 0, DefinitionVersion: userAchievementDefinitionVersion,
		Threshold: 10, ThresholdUp: true,
	},
	{
		ID: 29, Name: "Steward", Description: "Mark 50 sticks as gone.",
		Track: "gone_pins", Difficulty: "hard", RewardXP: 0, DefinitionVersion: userAchievementDefinitionVersion,
		Threshold: 50, ThresholdUp: true,
	},
}

type AchievementProgress struct {
	ID                int32
	Name              string
	Description       string
	Track             string
	Difficulty        string
	RewardXP          int32
	RewardType        string
	RewardColor       *string
	DefinitionVersion int32
	CurrentValue      int32
	Threshold         int32
	ThresholdUp       bool
	Claimed           bool
	Claimable         bool
	RewardAvailable   bool
}

type AchievementReward struct {
	Type  string
	Color *string
}

func achievementReward(def AchievementDef) AchievementReward {
	switch def.Difficulty {
	case "easy":
		return AchievementReward{Type: "xp"}
	case "medium":
		color := ""
		switch def.ID {
		case 4:
			color = "#FF7CB342"
		case 7:
			color = "#FF3F51B5"
		case 8:
			color = "#FFC62828"
		case 9:
			color = "#FF26A69A"
		case 10:
			color = "#FFD81B60"
		case 13:
			color = "#FF7B1FA2"
		case 18:
			color = "#FFFF7043"
		case 25:
			color = "#FF00897B"
		case 28:
			color = "#FF795548"
		default:
			return AchievementReward{Type: "color"}
		}
		return AchievementReward{Type: "color", Color: &color}
	case "hard":
		return AchievementReward{Type: "badge"}
	default:
		return AchievementReward{}
	}
}

func AchievementRewardForID(achievementID int32) AchievementReward {
	def, ok := achievementDefinition(achievementID)
	if !ok {
		return AchievementReward{}
	}
	return achievementReward(def)
}

func (q *Queries) HasUserAchievementRewardColor(ctx context.Context, userID uuid.UUID, color string) (bool, error) {
	ids, err := q.g.ListCurrentClaimedUserAchievementIDs(ctx, pgUUID(userID))
	if err != nil {
		return false, err
	}
	for _, id := range ids {
		def, ok := achievementDefinition(id)
		if !ok {
			continue
		}
		reward := achievementReward(def)
		if reward.Color != nil && *reward.Color == color {
			return true, nil
		}
		if legacyColor, ok := legacyAchievementRewardColor(id); ok && legacyColor == color {
			return true, nil
		}
		if (id == 7 && color == "#FFE53935") || (id == 13 && color == "#FFC2185B") {
			return true, nil
		}
	}
	return false, nil
}

func legacyAchievementRewardColor(achievementID int32) (string, bool) {
	switch achievementID {
	case 4:
		return "#FF8BC34A", true
	case 7, 8:
		return "#FFFF5252", true
	case 9:
		return "#FF64FFDA", true
	case 10:
		return "#FFE91E63", true
	case 18:
		return "#FFFF7043", true
	default:
		return "", false
	}
}

func (q *Queries) GetAchievementProgress(ctx context.Context, userID uuid.UUID) ([]AchievementProgress, error) {
	claimed, err := q.ListUserAchievements(ctx, userID)
	if err != nil {
		return nil, err
	}
	claimedSet := make(map[int32]bool, len(claimed))
	for _, c := range claimed {
		if c.Claimed {
			claimedSet[c.AchievementID] = true
		}
	}
	rewards, err := q.g.ListUserAchievementRewardAwards(ctx, pgUUID(userID))
	if err != nil {
		return nil, err
	}
	rewardedSet := make(map[int32]bool, len(rewards))
	for _, id := range rewards {
		rewardedSet[id] = true
	}
	legacyRewards, err := q.g.ListUserAchievementRewardAwardsBeforeVersion(
		ctx,
		dbgen.ListUserAchievementRewardAwardsBeforeVersionParams{
			UserID:            pgUUID(userID),
			DefinitionVersion: userAchievementDefinitionVersion,
		},
	)
	if err != nil {
		return nil, err
	}
	legacyRewardedSet := make(map[int32]bool, len(legacyRewards))
	for _, id := range legacyRewards {
		if def, ok := achievementDefinition(id); ok && (def.Track == "places" || def.Track == "contributing_groups" || def.Track == "sticks") {
			continue
		}
		legacyRewardedSet[id] = true
	}

	type currentProgress struct {
		def   AchievementDef
		value int32
	}
	currentByTrack, err := q.achievementMetrics(ctx, userID, allAchievementTracks)
	if err != nil {
		return nil, err
	}
	currents := make([]currentProgress, 0, len(achievementDefs))
	qualifies := make(map[int32]bool, len(achievementDefs))
	for _, def := range achievementDefs {
		cur := currentByTrack[def.Track]
		qualifies[def.ID] = cur >= def.Threshold
		currents = append(currents, currentProgress{def: def, value: cur})
	}

	for _, c := range claimed {
		if !c.Claimed || qualifies[c.AchievementID] || legacyRewardedSet[c.AchievementID] {
			continue
		}
		if err := q.g.ReconcileUserAchievementClaim(ctx, dbgen.ReconcileUserAchievementClaimParams{
			ID: pgUUID(userID), AchievementID: c.AchievementID,
		}); err != nil {
			return nil, err
		}
		delete(claimedSet, c.AchievementID)
	}

	out := make([]AchievementProgress, 0, len(currents))
	for _, current := range currents {
		def := current.def
		claimed := claimedSet[def.ID]
		reward := achievementReward(def)
		out = append(out, AchievementProgress{
			ID:                def.ID,
			Name:              def.Name,
			Description:       def.Description,
			Track:             def.Track,
			Difficulty:        def.Difficulty,
			RewardXP:          def.RewardXP,
			RewardType:        reward.Type,
			RewardColor:       reward.Color,
			DefinitionVersion: def.DefinitionVersion,
			CurrentValue:      current.value,
			Threshold:         def.Threshold,
			ThresholdUp:       def.ThresholdUp,
			Claimed:           claimed,
			Claimable:         !claimed && qualifies[def.ID],
			RewardAvailable:   reward.Type == "xp" && !rewardedSet[def.ID],
		})
	}
	return out, nil
}

func (q *Queries) GetClaimedAchievementProgress(ctx context.Context, userID uuid.UUID) ([]AchievementProgress, error) {
	claimedIDs, err := q.g.ListCurrentClaimedUserAchievementIDs(ctx, pgUUID(userID))
	if err != nil {
		return nil, err
	}
	return publicAchievementProgress(claimedIDs), nil
}

func publicAchievementProgress(claimedIDs []int32) []AchievementProgress {
	claimedSet := make(map[int32]bool, len(claimedIDs))
	for _, id := range claimedIDs {
		claimedSet[id] = true
	}
	progress := make([]AchievementProgress, 0, len(claimedSet))
	for _, def := range achievementDefs {
		if !claimedSet[def.ID] {
			continue
		}
		progress = append(progress, AchievementProgress{
			ID:           def.ID,
			Name:         def.Name,
			Description:  def.Description,
			Track:        def.Track,
			Difficulty:   def.Difficulty,
			CurrentValue: def.Threshold,
			Threshold:    def.Threshold,
			ThresholdUp:  def.ThresholdUp,
			Claimed:      true,
		})
	}
	return progress
}

func (q *Queries) CheckAchievementClaimable(ctx context.Context, achievementID int32, userID uuid.UUID) (bool, error) {
	def, ok := achievementDefinition(achievementID)
	if !ok {
		return false, nil
	}
	metrics, err := q.achievementMetrics(ctx, userID, def.Track)
	if err != nil {
		return false, err
	}
	return metrics[def.Track] >= def.Threshold, nil
}

func achievementDefinition(achievementID int32) (AchievementDef, bool) {
	for _, def := range achievementDefs {
		if def.ID == achievementID {
			return def, true
		}
	}
	return AchievementDef{}, false
}

func (q *Queries) HasUserAchievementActivitySince(ctx context.Context, userID uuid.UUID, since time.Time) (bool, error) {
	changed, err := q.g.HasUserAchievementActivitySince(ctx, dbgen.HasUserAchievementActivitySinceParams{
		UserID: pgUUID(userID), Since: pgTZ(&since),
	})
	if err != nil {
		return true, err
	}
	return changed, nil
}

const allAchievementTracks = ""

func (q *Queries) achievementMetrics(ctx context.Context, userID uuid.UUID, track string) (map[string]int32, error) {
	metrics, err := q.g.GetUserAchievementMetrics(ctx, dbgen.GetUserAchievementMetricsParams{
		UserID: pgUUID(userID), Track: track,
	})
	if err != nil {
		return nil, err
	}
	return map[string]int32{
		"places":              metrics.Places,
		"groups":              metrics.JoinedGroups,
		"sticks":              metrics.Sticks,
		"likes_given":         metrics.LikesGiven,
		"likes_received":      metrics.LikesReceived,
		"contributing_groups": metrics.ContributingGroups,
		"photos":              metrics.Photos,
		"updates":             metrics.Updates,
		"gone_pins":           metrics.GonePins,
	}, nil
}
