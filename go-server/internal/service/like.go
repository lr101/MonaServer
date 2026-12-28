package service

import (
	"context"

	"github.com/google/uuid"

	"github.com/lrprojects/monaserver/internal/apperrors"
	"github.com/lrprojects/monaserver/internal/db"
)

type Like struct{ q *db.Queries }

func NewLike(q *db.Queries) *Like { return &Like{q: q} }

func (s *Like) ParentPinID(ctx context.Context, photoID uuid.UUID) (uuid.UUID, error) {
	return s.q.PinIDForLikeTarget(ctx, photoID)
}

type CreateLikeInput struct {
	UserID uuid.UUID `json:"userId"`
	Like   *bool     `json:"like,omitempty"`
}

type PinLikeDTO struct {
	LikeCount   int64 `json:"likeCount"`
	LikedByUser bool  `json:"likedByUser"`
}

type UserLikesDTO struct {
	LikeCount int64 `json:"likeCount"`
}

func (s *Like) CreateOrUpdate(ctx context.Context, pinID uuid.UUID, in CreateLikeInput) (*PinLikeDTO, error) {
	parentPinID, err := s.ParentPinID(ctx, pinID)
	if err != nil {
		return nil, err
	}
	return s.CreateOrUpdateWithParent(ctx, pinID, parentPinID, in)
}

func (s *Like) CreateOrUpdateWithParent(ctx context.Context, pinID, parentPinID uuid.UUID, in CreateLikeInput) (*PinLikeDTO, error) {
	if in.Like != nil {
		if *in.Like {
			if err := s.q.UpsertLike(ctx, in.UserID, parentPinID, pinID, db.LikeFlags{LikeAll: true}); err != nil {
				return nil, err
			}
		} else if err := s.q.DeleteLike(ctx, in.UserID, pinID); err != nil {
			return nil, err
		}
	}
	return s.CountByPin(ctx, pinID, in.UserID)
}

func (s *Like) CountByPin(ctx context.Context, pinID, userID uuid.UUID) (*PinLikeDTO, error) {
	summary, err := s.q.GetPinLikeSummary(ctx, pinID, userID)
	if err != nil {
		return nil, err
	}
	return &PinLikeDTO{LikeCount: summary.LikeCount, LikedByUser: summary.LikedByUser}, nil
}

func (s *Like) BatchByPins(ctx context.Context, viewerID uuid.UUID, photoIDs []uuid.UUID) (map[uuid.UUID]db.BatchPinLikes, error) {
	return s.q.GetPinLikesBatch(ctx, viewerID, photoIDs)
}

func (s *Like) UserLikes(ctx context.Context, userID uuid.UUID) (*UserLikesDTO, error) {
	c, err := s.q.CountLikesForCreator(ctx, userID)
	if err != nil {
		return nil, err
	}
	return &UserLikesDTO{LikeCount: c}, nil
}

var _ = apperrors.ErrNotFound
