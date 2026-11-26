package httpapi

import (
	"fmt"
	"testing"
	"time"
)

var subT0 = time.Date(2026, 11, 26, 12, 0, 0, 0, time.UTC)

func TestSubmissionsUserTableIsBounded(t *testing.T) {
	s := newSubmissions(3)
	for i := 0; i < 3; i++ {
		if r, _ := s.takeLookup(fmt.Sprintf("u%d", i), subT0.Add(time.Duration(i)*time.Minute)); r != budgetOK {
			t.Fatalf("user %d: %v", i, r)
		}
	}
	now := subT0.Add(time.Hour)
	if r, _ := s.takeLookup("new", now); r != budgetFull {
		t.Fatalf("new user in a full table = %v, want budgetFull", r)
	}
	if got := s.userCount(); got != 3 {
		t.Errorf("users = %d, want 3", got)
	}
	if r, _ := s.takeLookup("u1", now); r != budgetOK { // known users keep working when full
		t.Errorf("existing user = %v", r)
	}
	// Once the oldest entries leave the window they make room, one at a time.
	later := subT0.Add(submitWindow + time.Minute/2)
	if r, _ := s.takeLookup("new", later); r != budgetOK {
		t.Fatalf("new user after expiry = %v", r)
	}
	if got := s.userCount(); got > 3 {
		t.Errorf("users = %d, exceeds the cap", got)
	}
}

func TestSubmissionsEvictionIsNotAFullSweep(t *testing.T) {
	s := newSubmissions(1000)
	for i := 0; i < 1000; i++ {
		s.takeLookup(fmt.Sprintf("u%d", i), subT0)
	}
	// All expired; a new user frees only what it needs (the oldest entry),
	// it does not clear the table.
	if r, _ := s.takeLookup("new", subT0.Add(submitWindow+time.Second)); r != budgetOK {
		t.Fatal(r)
	}
	if got := s.userCount(); got < 999 {
		t.Errorf("users = %d: a new user swept the whole table", got)
	}
}
