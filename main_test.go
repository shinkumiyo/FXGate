package main

import (
	"encoding/json"
	"net/http/httptest"
	"strings"
	"testing"
	"time"
)

func fixture(t *testing.T) *store {
	t.Helper()
	s, e := openStore(":memory:")
	if e != nil {
		t.Fatal(e)
	}
	t.Cleanup(func() { s.db.Close() })
	return s
}
func TestSnapshot(t *testing.T) {
	s := fixture(t)
	for _, path := range []string{"/", "/health", "/api/board"} {
		w := httptest.NewRecorder()
		s.routes().ServeHTTP(w, httptest.NewRequest("GET", path, nil))
		if w.Code != 200 {
			t.Fatalf("%s %d", path, w.Code)
		}
		if path == "/api/board" {
			var b Board
			if err := json.Unmarshal(w.Body.Bytes(), &b); err != nil {
				t.Fatal(err)
			}
			if b.TT["CNY"][1] != "1.178620" || b.TT["CNH"][1] != "1.178600" || len(b.Daily) < 80 || b.Daily["2026-12-26"]["HKD"] != "7.8435" {
				t.Fatal("wrong snapshot")
			}
		}
	}
}
func TestRejectPartialFeed(t *testing.T) {
	s := fixture(t)
	before := string(s.response.Load().([]byte))
	if s.save([]byte(`[{"date":"2026-12-26","base":"USD","quote":"HKD","rate":42}]`), true) == nil {
		t.Fatal("incomplete daily feed accepted")
	}
	if s.publish() != nil || before != string(s.response.Load().([]byte)) {
		t.Fatal("feed was partially applied")
	}
}
func TestBank(t *testing.T) {
	s := fixture(t)
	html := "香港时间： 2026/12/26 18:03:00 <td>人民币(离岸)</td><td>1.16</td><td>1.171</td><td>人民币(在岸)</td><td>1.15</td><td>1.172</td><td>美元</td><td>7.81</td><td>7.86</td>"
	if err := s.saveBank(html); err != nil {
		t.Fatal(err)
	}
	if err := s.saveBank(strings.Replace(html, "7.81", "8.1", 1)); err == nil {
		t.Fatal("reversed bid-ask accepted")
	}
	old := strings.Replace(strings.Replace(html, "18:03:00", "18:02:59", 1), "1.171", "1.177", 1)
	if err := s.saveBank(old); err != nil {
		t.Fatal(err)
	}
	if err := s.publish(); err != nil {
		t.Fatal(err)
	}
	var b Board
	if err := json.Unmarshal(s.response.Load().([]byte), &b); err != nil {
		t.Fatal(err)
	}
	if b.TT["CNH"][1] != "1.171" || b.TT["CNY"][1] != "1.172" || b.TT["USD"][0] != "7.81" {
		t.Fatal("stale or reversed bank quotes")
	}
}
func TestFeedsAndRollback(t *testing.T) {
	s := fixture(t)
	var b Board
	if err := json.Unmarshal(s.response.Load().([]byte), &b); err != nil {
		t.Fatal(err)
	}
	if len(b.ECB) < 45 || b.CNTT["USD"][0] == "" || len(b.Wise) < 10 || b.WiseAsOf == "" || len(b.BoCCA) < 30 || len(b.RBA) < 10 || b.RBAAsOf == "" {
		t.Fatalf("missing feed seeds: ecb=%d wise=%d bocca=%d rba=%d cn=%v", len(b.ECB), len(b.Wise), len(b.BoCCA), len(b.RBA), b.CNTT["USD"])
	}
	if len(b.History["bochk"]) == 0 || len(b.History["boc"]) == 0 || len(b.WiseHistory) == 0 || len(b.RBAHistory) == 0 {
		t.Fatal("missing daily history tables")
	}
	if _, err := euroRates([]byte("<Cube/>")); err == nil {
		t.Fatal("bad ECB XML accepted")
	}
	if _, err := mainlandRates([]byte("<tr data-currency='美元'><td>美元</td><td>7.00</td><td>7.00</td><td>6.50</td><td>6.50</td><td>6.70</td><td>2026/12/26 10:30:00</td><td>10:30:00</td></tr>")); err == nil {
		t.Fatal("reversed BOC spread accepted")
	}
	if _, err := parseWise([]byte(`{"asOf":"bad","quotes":{"HKD":"7.8"}}`)); err == nil {
		t.Fatal("bad Wise payload accepted")
	}
	if _, err := parseBoCCA([]byte(`{"observations":[]}`)); err == nil {
		t.Fatal("empty BoC Canada payload accepted")
	}
	if _, err := parseRBA([]byte(`<rdf:RDF/>`)); err == nil {
		t.Fatal("empty RBA XML accepted")
	}
	// Stale Wise quote must not overwrite newer snapshot
	older := strings.Replace(string(wiseSeed), "2026-12-26T12:48:23.928Z", "2026-12-26T11:00:00.000Z", 1)
	older = strings.Replace(older, `"6.6809"`, `"9.9999"`, 1)
	f, err := parseWise([]byte(older))
	if err != nil {
		t.Fatal(err)
	}
	if err := s.saveFeed("WISE", f, true); err != nil {
		t.Fatal(err)
	}
	if err := s.publish(); err != nil {
		t.Fatal(err)
	}
	if err := json.Unmarshal(s.response.Load().([]byte), &b); err != nil {
		t.Fatal(err)
	}
	if b.Wise["CNY"] == "9.9999" {
		t.Fatalf("stale Wise quote overwrote current value: %s", b.Wise["CNY"])
	}
}
func TestTwelveDataParseAndThrottle(t *testing.T) {
	sample := []byte(`{"USD/CNY":{"symbol":"USD/CNY","rate":6.68139,"timestamp":1798286460},"USD/HKD":{"symbol":"USD/HKD","rate":7.83802,"timestamp":1798286460},"USD/EUR":{"symbol":"USD/EUR","rate":0.93421,"timestamp":1798286460},"USD/JPY":{"symbol":"USD/JPY","rate":162.00001,"timestamp":1798286460},"USD/GBP":{"symbol":"USD/GBP","rate":0.78176,"timestamp":1798286460},"USD/SGD":{"symbol":"USD/SGD","rate":1.29901,"timestamp":1798286460},"USD/AUD":{"symbol":"USD/AUD","rate":1.5344,"timestamp":1798286460},"USD/CHF":{"symbol":"USD/CHF","rate":0.8621,"timestamp":1798286460}}`)
	f, err := parseTwelveData(sample)
	if err != nil {
		t.Fatal(err)
	}
	if f.Date != "2026-12-26 20:01:00" {
		t.Fatalf("unexpected TD timestamp: %s", f.Date)
	}
	if _, err := parseTwelveData([]byte(`{"code":429,"message":"run out of credits","status":"error"}`)); err == nil {
		t.Fatal("TD error payload accepted")
	}
	s := fixture(t)
	if err := s.saveFeed("TD", f, true); err != nil {
		t.Fatal(err)
	}
	older := strings.Replace(strings.ReplaceAll(string(sample), "1798286460", "1798285560"), "6.68139", "9.99999", 1)
	oldFeed, err := parseTwelveData([]byte(older))
	if err != nil {
		t.Fatal(err)
	}
	if err := s.saveFeed("TD", oldFeed, true); err != nil {
		t.Fatal(err)
	}
	if err := s.publish(); err != nil {
		t.Fatal(err)
	}
	var b Board
	if err := json.Unmarshal(s.response.Load().([]byte), &b); err != nil {
		t.Fatal(err)
	}
	if b.TD["CNY"] != "6.68139" || b.TDAsOf != "2026-12-26 20:01:00" || len(b.TDHistory) != 1 {
		t.Fatalf("TD rollback guard failed: cny=%s asof=%s hist=%d", b.TD["CNY"], b.TDAsOf, len(b.TDHistory))
	}
	t.Setenv("TWELVE_DATA_KEY", "test-only-dummy")
	now := time.Now().Unix()
	if marketDue(now, now-899) {
		t.Fatal("TD ran early")
	}
	s.addTDCredits(tdDailyCap)
	if s.tdCreditsToday()+tdBatchCredits <= tdDailyCap {
		t.Fatal("TD polled past daily credit safety cap")
	}
}
func TestInstitutions(t *testing.T) {
	s := fixture(t)
	var b Board
	if err := json.Unmarshal(s.response.Load().([]byte), &b); err != nil {
		t.Fatal(err)
	}
	if b.CFETS["CNY"] != "1" || b.CFETS["USD"] == "" || b.CFETS["HKD"] == "" || b.CFETS["JPY"] == "" || len(b.CFETSHistory) == 0 {
		t.Fatalf("missing CFETS seed: asof=%s len=%d", b.CFETSAsOf, len(b.CFETS))
	}
	if b.CMBTT["USD"][0] == "" || b.CMBTT["HKD"][0] == "" || b.HSBCTT["CNY"][1] == "" || b.HSBCTT["USD"][0] == "" {
		t.Fatalf("missing bank seeds: cmb=%v hsbc=%v", b.CMBTT["HKD"], b.HSBCTT["CNY"])
	}
	// Verify CFETS 100JPY/CNY normalization (4.1342 => 100/4.1342 ≈ 24.1884766097)
	if !strings.HasPrefix(b.CFETS["JPY"], "24.188") {
		t.Fatalf("wrong CFETS JPY normalization: %s", b.CFETS["JPY"])
	}
	// Verify CMB bid/ask scaled by 1e-2 (85.089 => 0.85089)
	if b.CMBTT["HKD"][0] != "0.85089" {
		t.Fatalf("wrong CMB HKD scale: %s", b.CMBTT["HKD"][0])
	}
	// Verify HSBC HK skips empty MYR ttBuyRt
	if b.HSBCTT["MYR"][0] != "" {
		t.Fatalf("expected HSBC MYR to be skipped, got %v", b.HSBCTT["MYR"])
	}
	if _, err := parseCFETS([]byte(`{"data":{"lastDate":"bad"},"records":[]}`)); err == nil {
		t.Fatal("bad CFETS accepted")
	}
	if _, err := parseCMB([]byte(`{"returnCode":"ERR","body":[]}`)); err == nil {
		t.Fatal("bad CMB accepted")
	}
	if _, err := parseHSBCHK([]byte(`{"detailRates":[]}`)); err == nil {
		t.Fatal("empty HSBC accepted")
	}
}
