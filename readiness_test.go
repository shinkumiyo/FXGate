package main

import (
	"encoding/json"
	"net/http/httptest"
	"strings"
	"testing"
	"time"
)

func TestConsistentMarketTimes(t *testing.T) {
	s := fixture(t)
	f, err := parseWise(wiseSeed)
	if err != nil {
		t.Fatal(err)
	}
	at := time.Now().Unix()
	f.Date = local(at)
	times := stamps{}
	for _, c := range wisePairs {
		times[c] = f.Date
	}
	o := observation{Source: "wise", State: "ok"}
	delete(times, "THB")
	if s.accept(&o, "WISE", f, times) == nil || o.State != "partial" {
		t.Fatal("missing timestamp")
	}
	times["THB"] = local(at - 301)
	if s.accept(&o, "WISE", f, times) == nil || o.State != "skew" {
		t.Fatal("mixed times")
	}
	times["THB"] = local(at - 300)
	if err := s.accept(&o, "WISE", f, times); err != nil {
		t.Fatal(err)
	}
	times["THB"] = local(at + 1)
	if s.accept(&o, "WISE", f, times) == nil {
		t.Fatal("newer than batch")
	}
	if _, ok := gap(point{"1", local(at - 5), "broken"}, point{"1", local(at - 10), local(at)}, at); ok {
		t.Fatal("bad stamp")
	}
	raw := strings.Replace(string(rbaSeed), "2026-12-24T16:30:00+11:00", "2026-12-23T16:30:00+11:00", -1)
	raw = strings.Replace(raw, "<dc:date>2026-12-23", "<dc:date>2026-12-22", 2)
	if _, err := parseRBA([]byte(raw)); err == nil {
		t.Fatal("mixed RBA dates")
	}
}

func TestPublishedQuoteReadiness(t *testing.T) {
	t.Setenv("FX_BANK", "off")
	s := fixture(t)
	check := func(want int) {
		t.Helper()
		w := httptest.NewRecorder()
		s.routes().ServeHTTP(w, httptest.NewRequest("GET", "/ready", nil))
		if w.Code != want {
			t.Fatalf("got %d want %d", w.Code, want)
		}
	}
	check(503)
	f, err := parseWise(wiseSeed)
	if err != nil {
		t.Fatal(err)
	}
	now := time.Now().Unix()
	for _, age := range []int64{901, 0} {
		f.Date = local(now - age)
		ts := stamps{}
		for _, c := range wisePairs {
			ts[c] = f.Date
		}
		o := observation{Source: "wise", State: "ok", AsOf: f.Date}
		if err = s.accept(&o, "WISE", f, ts); err != nil {
			t.Fatal(err)
		}
		if err = capture(&o, f.Data, ts); err != nil {
			t.Fatal(err)
		}
		if err = s.persist(round{At: now - age, Data: []observation{o}}); err != nil {
			t.Fatal(err)
		}
		check(503)
		if err = s.publish(); err != nil {
			t.Fatal(err)
		}
		if age > 0 {
			check(503)
		} else {
			check(200)
		}
	}
	s.offline = true
	check(503)
	s.offline = false
	if err = s.persist(round{At: now + 1, Data: []observation{{Source: "wise", State: "error"}}}); err != nil {
		t.Fatal(err)
	}
	if err = s.publish(); err != nil {
		t.Fatal(err)
	}
	check(503)
	var b Board
	if err = json.Unmarshal(s.response.Load().([]byte), &b); err != nil || b.States["wise"] != "error" || b.Wise["CNY"] == "" || !b.BanksOff {
		t.Fatal("missing board fallback state")
	}
}
