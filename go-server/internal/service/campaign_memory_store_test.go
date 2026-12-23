package service

import (
	"context"
	"sort"
	"sync"

	"github.com/google/uuid"
)

// MemoryCampaignStore keeps campaigns in memory for service tests.
type MemoryCampaignStore struct {
	mu    sync.RWMutex
	items map[uuid.UUID]Campaign
}

func NewMemoryCampaignStore() *MemoryCampaignStore {
	return &MemoryCampaignStore{items: make(map[uuid.UUID]Campaign)}
}

func (m *MemoryCampaignStore) ListCampaigns(_ context.Context, query CampaignListQuery) ([]Campaign, error) {
	if m == nil || query.Limit < 1 {
		return nil, ErrAdminRepositoryAbsent
	}
	m.mu.RLock()
	items := make([]Campaign, 0, len(m.items))
	for _, item := range m.items {
		items = append(items, *cloneCampaign(item))
	}
	m.mu.RUnlock()
	sort.Slice(items, func(i, j int) bool {
		if items[i].CreatedAt.Equal(items[j].CreatedAt) {
			return items[i].ID.String() > items[j].ID.String()
		}
		return items[i].CreatedAt.After(items[j].CreatedAt)
	})
	filtered := items[:0]
	for _, item := range items {
		if query.BeforeCreatedAt != nil && (item.CreatedAt.After(*query.BeforeCreatedAt) || (item.CreatedAt.Equal(*query.BeforeCreatedAt) && query.BeforeID != nil && item.ID.String() >= query.BeforeID.String())) {
			continue
		}
		filtered = append(filtered, item)
		if len(filtered) == query.Limit {
			break
		}
	}
	return append([]Campaign(nil), filtered...), nil
}

func (m *MemoryCampaignStore) GetCampaign(_ context.Context, id uuid.UUID) (*Campaign, error) {
	if m == nil {
		return nil, ErrAdminRepositoryAbsent
	}
	m.mu.RLock()
	item, ok := m.items[id]
	m.mu.RUnlock()
	if !ok {
		return nil, nil
	}
	return cloneCampaign(item), nil
}

func (m *MemoryCampaignStore) CreateCampaign(_ context.Context, campaign Campaign) (*Campaign, error) {
	if m == nil || campaign.ID == uuid.Nil {
		return nil, ErrAdminRepositoryAbsent
	}
	m.mu.Lock()
	m.items[campaign.ID] = *cloneCampaign(campaign)
	m.mu.Unlock()
	return cloneCampaign(campaign), nil
}

func (m *MemoryCampaignStore) UpdateCampaignIfRevision(_ context.Context, campaign Campaign, expectedRevision int64) (*Campaign, bool, error) {
	if m == nil {
		return nil, false, ErrAdminRepositoryAbsent
	}
	m.mu.Lock()
	current, ok := m.items[campaign.ID]
	if !ok || current.Revision != expectedRevision {
		m.mu.Unlock()
		return nil, false, nil
	}
	m.items[campaign.ID] = *cloneCampaign(campaign)
	m.mu.Unlock()
	return cloneCampaign(campaign), true, nil
}

func (m *MemoryCampaignStore) DeleteCampaignIfRevision(_ context.Context, id uuid.UUID, expectedRevision int64) (bool, error) {
	if m == nil {
		return false, ErrAdminRepositoryAbsent
	}
	m.mu.Lock()
	current, ok := m.items[id]
	if !ok || current.Revision != expectedRevision {
		m.mu.Unlock()
		return false, nil
	}
	delete(m.items, id)
	m.mu.Unlock()
	return true, nil
}

var _ CampaignStore = (*MemoryCampaignStore)(nil)
