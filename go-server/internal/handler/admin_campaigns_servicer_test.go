package handler

import (
	"context"
	"net/http"
	"testing"

	genserver "github.com/lrprojects/monaserver/internal/gen/server"
	"github.com/lrprojects/monaserver/internal/service"
)

func TestAdminCampaignsServicerEnforcesLifecycle(t *testing.T) {
	ctx := context.Background()
	authServicer, _ := setupAuthServicer(t)
	q := authServicer.q
	servicer := NewAdminCampaignsServicer(service.NewCampaignService(service.NewProductionCampaignStore(q)))
	subject := "September"

	created, err := servicer.CreateAdminCampaign(ctx, genserver.AdminCampaignCreateRequestDto{
		Name: "Newsletter", Channel: genserver.ADMINCAMPAIGNCHANNEL_EMAIL, Subject: &subject, Body: "Hello", Status: genserver.DRAFT,
	})
	if err != nil || created.Code != http.StatusCreated {
		t.Fatalf("create response = %#v, %v", created, err)
	}
	campaign, ok := created.Body.(genserver.AdminCampaignDto)
	if !ok || campaign.Revision != 1 {
		t.Fatalf("create body = %#v", created.Body)
	}

	updated, err := servicer.UpdateAdminCampaign(ctx, campaign.Id, genserver.AdminCampaignUpdateRequestDto{
		Name: "Newsletter", Channel: genserver.ADMINCAMPAIGNCHANNEL_EMAIL, Subject: &subject, Body: "Hello {{login_link}}", Status: genserver.ACTIVE, ExpectedRevision: campaign.Revision,
	})
	if err != nil || updated.Code != http.StatusOK {
		t.Fatalf("update response = %#v, %v", updated, err)
	}
	active := updated.Body.(genserver.AdminCampaignDto)
	deleteActive, err := servicer.DeleteAdminCampaign(ctx, active.Id, genserver.AdminCampaignRevisionRequestDto{ExpectedRevision: active.Revision})
	if err != nil || deleteActive.Code != http.StatusConflict {
		t.Fatalf("delete active response = %#v, %v", deleteActive, err)
	}
	archived, err := servicer.ArchiveAdminCampaign(ctx, active.Id, genserver.AdminCampaignRevisionRequestDto{ExpectedRevision: active.Revision})
	if err != nil || archived.Code != http.StatusOK || archived.Body.(genserver.AdminCampaignDto).Status != genserver.ARCHIVED {
		t.Fatalf("archive response = %#v, %v", archived, err)
	}
}
