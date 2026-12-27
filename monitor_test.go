package main

import (
	"encoding/csv"
	"encoding/json"
	"fmt"
	"net/http/httptest"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

func TestServerOwnsSchedule(t *testing.T) {
	now := time.Now().Unix()
	path := filepath.Join(t.TempDir(), "state.db")
	s, e := openStore(path)
	if e != nil {
		t.Fatal(e)
	}
	if !s.reserve(now) || s.reserve(now+899) {
		t.Fatal("gate")
	}
	if e = s.persist(round{At: now}); e != nil {
		t.Fatal(e)
	}
	s.db.Close()
	s, e = openStore(path)
	if e != nil {
		t.Fatal(e)
	}
	defer s.db.Close()
	if s.report.Load().(*snapshot).Summary.Rounds != 1 || s.reserve(now+899) || !s.reserve(now+900) {
		t.Fatal("restart gate")
	}
	s.offline = true
	if s.reserve(now + 1800) {
		t.Fatal("offline")
	}
	for _, path := range []string{"/api/board?poll=1", "/api/monitor", "/api/monitor.csv"} {
		w := httptest.NewRecorder()
		s.routes().ServeHTTP(w, httptest.NewRequest("GET", path, nil))
		if w.Code != 200 || w.Header().Get("X-Next-Seconds") != "0" {
			t.Fatal(path)
		}
	}
}
func TestWeek(t *testing.T) {
	s := fixture(t)
	at := time.Now().Unix()
	tx, _ := s.db.Begin()
	for i := 672; i >= 0; i-- {
		stamp := at - int64(i)*900
		r := round{At: stamp}
		for _, source := range sources {
			o := observation{Source: source, State: "ok", AsOf: local(stamp), MS: 20}
			for j := range pairs {
				o.Values[j] = point{"1", local(stamp), local(stamp)}
			}
			if source == "wise" {
				o.Values[1].Rate = "1.0031"
			}
			if i == 1 && source == "td" {
				o.State = "error"
			}
			if i == 2 && source == "td" {
				o.Values[1].Stamp = local(stamp - 301)
			}
			r.Data = append(r.Data, o)
		}
		b, _ := json.Marshal(r)
		if _, e := tx.Exec("INSERT INTO monitor VALUES(?,?)", stamp, b); e != nil {
			t.Fatal(e)
		}
	}
	if err := tx.Commit(); err != nil {
		t.Fatal(err)
	}
	if err := s.rebuild(at); err != nil {
		t.Fatal(err)
	}
	x := s.report.Load().(*snapshot)
	d := x.Summary.Stats[1]
	if x.Summary.Rounds != 672 || x.Summary.Sources[1].Success != 671 || d.N != 670 || d.Alert != 670 || d.Median != .31 || d.P95 != .31 {
		t.Fatalf("%+v", d)
	}
	rows, e := csv.NewReader(strings.NewReader(string(x.CSV))).ReadAll()
	if e != nil || len(rows) != 672*len(sources)+1 {
		t.Fatalf("%d %v", len(rows), e)
	}
	t.Log(len(x.CSV), "bytes CSV")
}
func TestThresholds(t *testing.T) {
	var d distribution
	for _, x := range []float64{0, .05, .050001, .1, .1001, .3, .301} {
		d.add(1, x)
	}
	if d.Alert != 1 || d.Review != 2 || d.Watch != 2 {
		t.Fatal(d)
	}
	ts := time.Now().Unix()
	if _, ok := gap(point{"1", local(ts - 901), local(ts - 901)}, point{"1", local(ts - 901), local(ts - 901)}, ts); ok {
		t.Fatal("stale")
	}
}
func TestSafety(t *testing.T) {
	s := fixture(t)
	var o observation
	f, e := parseWise(wiseSeed)
	if e != nil {
		t.Fatal(e)
	}
	var m map[string]string
	json.Unmarshal(f.Data, &m)
	delete(m, "JPY")
	f.Data, _ = json.Marshal(m)
	if s.accept(&o, "WISE", f, stamps{"USD": f.Date}) == nil || o.State != "partial" {
		t.Fatal("partial feed")
	}
	if _, e := parseRBA(rbaSeed[:len(rbaSeed)-100]); e == nil {
		t.Fatal("broken RBA")
	}
	tomorrow := time.Now().In(shanghai).AddDate(0, 0, 1).Format(time.DateOnly)
	raw := strings.ReplaceAll(string(latest), "2026-12-26", tomorrow)
	_ = s.save([]byte(raw), true)
	var n int
	s.db.QueryRow("SELECT count(*) FROM rates WHERE d>?", today()).Scan(&n)
	if n != 0 {
		t.Fatal(n)
	}
}
func TestFed(t *testing.T) {
	raw := "Release Date: January 5, 2026"
	for i, d := range []string{"Dec. 29", "Dec. 30", "Dec. 31", "Jan. 1", "Jan. 2"} {
		raw += fmt.Sprintf("<th id=\"a%d\">%s</th>", i+3, d)
	}
	for k, x := range map[string]string{"*EMU MEMBERS": "1.25", "HONG KONG": "7.8", "JAPAN": "150", "CHINA, P.R.": "7"} {
		raw += "<tr><th>" + k + "</th><td>unit</td>" + strings.Repeat("<td>"+x+"</td>", 5) + "</tr>"
	}
	f, e := parseFed([]byte(raw))
	if e != nil {
		t.Fatal(e)
	}
	var h table
	json.Unmarshal(f.Data, &h)
	if h["2025-12-31"]["EUR"] != "0.8" || h["2026-01-02"]["JPY"] != "150" {
		t.Fatal(h)
	}
}
