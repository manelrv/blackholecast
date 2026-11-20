package storetest

import (
	"testing"

	"blackholecast/server/internal/store"
)

func TestFakeSatisfiesContract(t *testing.T) {
	Run(t, func(*testing.T) store.Store { return NewFake() })
}
