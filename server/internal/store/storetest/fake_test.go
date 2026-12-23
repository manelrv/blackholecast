package storetest

import (
	"testing"

	"blackholecast/server/internal/store"
)

func TestFakeSatisfiesContract(t *testing.T) {
	Run(t, func(*testing.T) store.Store { return NewFake() })
}

func TestFakeSatisfiesBlobContract(t *testing.T) {
	RunBlobs(t, func(*testing.T) BlobFixture { return NewFake() })
}

func TestFakeSatisfiesAnnouncementContract(t *testing.T) {
	RunAnnouncements(t, func(*testing.T) store.AnnouncementStore { return NewFake() })
}

func TestFakeSatisfiesShareContract(t *testing.T) {
	RunShares(t, func(*testing.T) store.ShareStore { return NewFake() })
}

func TestFakeSatisfiesMinBuildContract(t *testing.T) {
	RunMinBuilds(t, func(*testing.T) store.MinBuildStore { return NewFake() })
}

func TestFakeSatisfiesLoginMailContract(t *testing.T) {
	RunLoginMail(t, func(*testing.T) LoginMailFixture { return NewFake() })
}
