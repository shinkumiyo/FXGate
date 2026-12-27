package main

import (
	"encoding/json"
	"fmt"
	"log"
	"os"
	"strings"
	"sync"
	"time"

	"github.com/shopspring/decimal"
)

const interval int64 = 900
const week int64 = 7 * 86400

var pairs = [5]string{"USD/CNY", "HKD/CNY", "USD/HKD", "EUR/USD", "USD/JPY"}
var sources = []string{"wise", "td", "ecb", "fed", "ff", "cfets", "bocca", "rba", "boc", "cmb", "bochk", "hsbchk"}

type point struct {
	Rate  string
	Stamp string
	End   string
}
type observation struct {
	Source string
	State  string
	MS     int64
	AsOf   string
	Values [5]point
}
type round struct {
	At   int64
	Data []observation
}
type quotes map[string][2]string
type stamps map[string]string

func today() string                  { return time.Now().In(shanghai).Format(time.DateOnly) }
func local(sec int64) string         { return time.Unix(sec, 0).In(shanghai).Format(time.DateTime) }
func marketDue(now, last int64) bool { return now-last >= interval }

func (s *store) initMonitor() error {
	_, err := s.db.Exec("CREATE TABLE IF NOT EXISTS monitor(at INTEGER PRIMARY KEY, raw BLOB NOT NULL); CREATE TABLE IF NOT EXISTS quote_clock(k TEXT PRIMARY KEY, data BLOB NOT NULL); INSERT OR IGNORE INTO meta VALUES('monitor_last','0');")
	if err != nil {
		return err
	}
	var last int64
	if err = s.db.QueryRow("SELECT v FROM meta WHERE k='monitor_last'").Scan(&last); err != nil {
		return err
	}
	s.next.Store(last + interval)
	return s.rebuild(time.Now().Unix())
}

// Persist the attempt before contacting providers. Even a restart cannot
// double-spend a batch, and page requests never trigger network calls.
func (s *store) reserve(at int64) bool {
	if s.offline || !marketDue(at, s.next.Load()-interval) {
		return false
	}
	res, err := s.db.Exec("UPDATE meta SET v=? WHERE k='monitor_last' AND CAST(v AS INTEGER)<=?", at, at-interval)
	if err != nil {
		log.Print(err)
		return false
	}
	n, err := res.RowsAffected()
	if err != nil || n != 1 {
		return false
	}
	s.next.Store(at + interval)
	return true
}
func (s *store) schedule() {
	for {
		wait := time.Until(time.Unix(s.next.Load(), 0))
		if wait > 0 {
			time.Sleep(wait)
		}
		if !s.collect() {
			time.Sleep(time.Second)
		}
	}
}
func (s *store) collect() bool {
	s.refreshMu.Lock()
	defer s.refreshMu.Unlock()
	now := time.Now().Unix()
	if !s.reserve(now) {
		return false
	}
	s.busy.Store(true)
	defer s.busy.Store(false)
	r := round{At: now, Data: make([]observation, len(sources))}
	var wg sync.WaitGroup
	for i, k := range sources {
		wg.Add(1)
		go func() {
			defer wg.Done()
			start := time.Now()
			o := observation{Source: k, State: "ok"}
			if err := s.pull(&o); err != nil {
				if o.State == "ok" {
					o.State = "error"
				}
				log.Printf("%s: %s (%v)", k, o.State, err)
			}
			o.MS = time.Since(start).Milliseconds()
			r.Data[i] = o
		}()
	}
	wg.Wait()
	if err := s.persist(r); err != nil {
		log.Print("monitor: ", err)
	}
	if err := s.publish(); err != nil {
		log.Print("publish: ", err)
	}
	log.Printf("sample %s, next %s", local(now), local(now+interval))
	return true
}

func (s *store) persist(r round) error {
	raw, err := json.Marshal(r)
	if err != nil {
		return err
	}
	if _, err = s.db.Exec("INSERT INTO monitor(at,raw) VALUES(?,?)", r.At, raw); err != nil {
		return err
	}
	if _, err = s.db.Exec("DELETE FROM monitor WHERE at<=?", r.At-week); err != nil {
		return err
	}
	return s.rebuild(r.At)
}

func quotePair(o *observation, i int, bid, ask, stamp, end string) {
	a, e := decimal.NewFromString(bid)
	b, f := decimal.NewFromString(ask)
	if e != nil || f != nil || !a.IsPositive() || !b.IsPositive() {
		return
	}
	o.Values[i] = point{a.DivRound(b, 12).String(), stamp, end}
}
func capture(o *observation, raw []byte, times stamps) error {
	if o.Source == "fed" || o.Source == "ff" || o.Source == "ecb" || o.Source == "bocca" {
		var hist table
		if err := json.Unmarshal(raw, &hist); err != nil {
			return err
		}
		for d, m := range hist {
			if d > today() {
				continue
			}
			for i, p := range pairs {
				if d > o.Values[i].Stamp && m[p[:3]] != "" && m[p[4:]] != "" {
					quotePair(o, i, m[p[4:]], m[p[:3]], d, d)
				}
			}
		}
		return nil
	}
	bank := isBank(o.Source)
	var m map[string]string
	var q quotes
	if bank {
		if err := json.Unmarshal(raw, &q); err != nil {
			return err
		}
	} else if err := json.Unmarshal(raw, &m); err != nil {
		return err
	}
	for i, p := range pairs {
		x, y := p[:3], p[4:]
		lo, hi := times[x], times[y]
		if lo == "" {
			lo = hi
		}
		if hi == "" {
			hi = lo
		}
		if hi == "" {
			lo = o.AsOf
			hi = lo
		}
		if lo > hi {
			lo, hi = hi, lo
		}
		if bank {
			quotePair(o, i, q[x][0], q[y][1], lo, hi)
		} else {
			quotePair(o, i, m[y], m[x], lo, hi)
		}
	}
	return nil
}
func isBank(k string) bool { return k == "boc" || k == "cmb" || k == "bochk" || k == "hsbchk" }

func (s *store) pull(o *observation) error {
	k := o.Source
	if isBank(k) && os.Getenv("FX_BANK") == "off" || k == "td" && tdKey() == "" {
		o.State = "off"
		return nil
	}
	if k == "ff" {
		return s.frankfurter(o)
	}
	if k == "bochk" {
		raw, err := download(bocURL)
		if err != nil {
			return err
		}
		q, d, err := parseBank(string(raw))
		if err != nil {
			return err
		}
		var prev, old string
		if err = s.db.QueryRow("SELECT v FROM meta WHERE k='asof'").Scan(&prev); err != nil {
			return err
		}
		if d < prev {
			o.State = "rollback"
			return fmt.Errorf("older BOCHK")
		}
		if err = s.db.QueryRow("SELECT COALESCE((SELECT v FROM meta WHERE k='tt'),?)", bankSeed).Scan(&old); err != nil {
			return err
		}
		if lostKeys([]byte(old), []byte(q)) {
			o.State = "partial"
			return fmt.Errorf("missing bank currency")
		}
		if err = s.saveBank(string(raw)); err != nil {
			return err
		}
		if _, err = s.db.Exec("INSERT OR REPLACE INTO meta VALUES('hkchecked',?)", local(time.Now().Unix())); err != nil {
			return err
		}
		o.AsOf = d
		return capture(o, []byte(q), nil)
	}
	if k == "fed" {
		var checked string
		_ = s.db.QueryRow("SELECT checked FROM external_feeds WHERE k='FED'").Scan(&checked)
		if checked > local(time.Now().Unix()-43200) {
			o.State = "idle"
			return nil
		}
	}
	var raw []byte
	var parse func([]byte) (feed, error)
	var err error
	switch k {
	case "wise":
		raw, err = fetchWiseBatch()
		parse = parseWise
	case "td":
		if s.tdCreditsToday()+tdBatchCredits > tdDailyCap {
			o.State = "limit"
			return nil
		}
		if err = s.addTDCredits(tdBatchCredits); err != nil {
			return err
		}
		raw, err = fetchTwelveData(tdKey())
		parse = parseTwelveData
	case "fed":
		raw, err = download(fedURL)
		parse = parseFed
	case "ecb":
		raw, err = download(ecbURL)
		parse = euroRates
	case "boc":
		raw, err = download(mainlandURL)
		parse = mainlandRates
	case "bocca":
		raw, err = download(boccaURL())
		parse = parseBoCCA
	case "rba":
		raw, err = download(rbaURL)
		parse = parseRBA
	case "cfets":
		raw, err = download(cfetsURL)
		parse = parseCFETS
	case "cmb":
		raw, err = download(cmbURL)
		parse = parseCMB
	case "hsbchk":
		raw, err = download(hsbcURL)
		parse = parseHSBCHK
	default:
		return fmt.Errorf("unknown source")
	}
	if err != nil {
		return err
	}
	f, err := parse(raw)
	if err != nil {
		return err
	}
	times := extractTimes(k, raw)
	key := strings.ToUpper(k)
	if err = s.accept(o, key, f, times); err != nil {
		return err
	}
	o.AsOf = f.Date
	return capture(o, f.Data, times)
}

func lostKeys(old, new []byte) bool {
	var a, b map[string]json.RawMessage
	if len(old) == 0 {
		return false
	}
	if json.Unmarshal(old, &a) != nil || json.Unmarshal(new, &b) != nil {
		return true
	}
	for k := range a {
		if _, ok := b[k]; !ok {
			return true
		}
	}
	return false
}

func (s *store) accept(o *observation, key string, f feed, ts stamps) error {
	tx, err := s.db.Begin()
	if err != nil {
		return err
	}
	defer tx.Rollback()
	var prev string
	var old, clock []byte
	err = tx.QueryRow("SELECT COALESCE((SELECT d FROM external_feeds WHERE k=?),''),(SELECT raw FROM external_feeds WHERE k=?),(SELECT data FROM quote_clock WHERE k=?)", key, key, key).Scan(&prev, &old, &clock)
	if err != nil {
		return err
	}
	if prev > f.Date {
		o.State = "rollback"
		return fmt.Errorf("older batch")
	}
	if key != "FED" && key != "ECB" && key != "BOCCA" && lostKeys(old, f.Data) {
		o.State = "partial"
		return fmt.Errorf("missing currency")
	}
	if key == "WISE" || key == "TD" {
		var values map[string]string
		if err = json.Unmarshal(f.Data, &values); err != nil {
			return err
		}
		expected := wisePairs
		if key == "TD" {
			expected = tdPairs
		}
		for _, c := range expected {
			if values[c] == "" || ts[c] == "" {
				o.State = "partial"
				return fmt.Errorf("missing %s or timestamp", c)
			}
		}
		last, e := time.ParseInLocation(time.DateTime, f.Date, shanghai)
		if e != nil {
			return e
		}
		for c := range values {
			if c == "USD" {
				continue
			}
			d, e := time.ParseInLocation(time.DateTime, ts[c], shanghai)
			if e != nil || d.After(last) || last.Sub(d) > 5*time.Minute {
				o.State = "skew"
				return fmt.Errorf("inconsistent time for %s", c)
			}
		}
	}
	var before stamps
	if len(clock) > 0 {
		if err = json.Unmarshal(clock, &before); err != nil {
			return err
		}
	}
	for c, d := range before {
		if ts[c] < d {
			o.State = "rollback"
			return fmt.Errorf("older %s", c)
		}
	}
	for _, d := range ts {
		if d > local(time.Now().Unix()+120) {
			return fmt.Errorf("future quote")
		}
	}
	stamp, err := json.Marshal(ts)
	if err != nil {
		return err
	}
	if _, err = tx.Exec("INSERT OR REPLACE INTO quote_clock VALUES(?,?)", key, stamp); err != nil {
		return err
	}
	if _, err = tx.Exec("INSERT OR REPLACE INTO external_feeds VALUES(?,?,?,?)", key, f.Date, f.Data, local(time.Now().Unix())); err != nil {
		return err
	}
	return tx.Commit()
}

func (s *store) frankfurter(o *observation) error {
	var backfill string
	_ = s.db.QueryRow("SELECT v FROM meta WHERE k='ff_backfill'").Scan(&backfill)
	if backfill != today() {
		u := endpoint + "&quotes=CNY,HKD,EUR,GBP,JPY,SGD,CNH,AUD,CAD,TWD,MOP,KRW,THB,CHF,NZD&from=" + time.Now().AddDate(0, 0, -93).Format(time.DateOnly)
		if b, e := download(u); e == nil && s.save(b, false) == nil {
			_, _ = s.db.Exec("INSERT OR REPLACE INTO meta VALUES('ff_backfill',?)", today())
		}
	}
	raw, err := download(endpoint)
	if err != nil {
		return err
	}
	if err = s.save(raw, true); err != nil {
		return err
	}
	var pts []Point
	if err = json.Unmarshal(raw, &pts); err != nil {
		return err
	}
	hist := table{}
	for _, p := range pts {
		if p.Date > today() || p.Base != "USD" || !p.Rate.IsPositive() {
			continue
		}
		if _, e := time.Parse(time.DateOnly, p.Date); e != nil {
			continue
		}
		if hist[p.Date] == nil {
			hist[p.Date] = map[string]string{"USD": "1"}
		}
		hist[p.Date][p.Quote] = p.Rate.String()
		if p.Date > o.AsOf {
			o.AsOf = p.Date
		}
	}
	rows, e := s.db.Query("SELECT d,c,v FROM rates WHERE d<=? AND c IN ('CNY','HKD','EUR','JPY') AND d>=date('now','-10 days')", today())
	if e != nil {
		return e
	}
	defer rows.Close()
	for rows.Next() {
		var d, c, v string
		if e := rows.Scan(&d, &c, &v); e != nil {
			return e
		}
		if hist[d] == nil {
			hist[d] = map[string]string{"USD": "1"}
		}
		hist[d][c] = v
	}
	if e = rows.Err(); e != nil {
		return e
	}
	data, err := json.Marshal(hist)
	if err != nil {
		return err
	}
	return capture(o, data, nil)
}

func extractTimes(key string, raw []byte) stamps {
	m := stamps{}
	switch key {
	case "wise":
		var doc struct{ Times stamps }
		if json.Unmarshal(raw, &doc) == nil {
			m = doc.Times
		}
	case "td":
		var doc map[string]struct{ Timestamp int64 }
		if json.Unmarshal(raw, &doc) == nil {
			for k, v := range doc {
				if strings.HasPrefix(k, "USD/") {
					m[k[4:]] = local(v.Timestamp)
				}
			}
		}
	case "cmb":
		var doc struct {
			Body []struct{ CcyNbrEng, RatDat, RatTim string }
		}
		if json.Unmarshal(raw, &doc) == nil {
			for _, r := range doc.Body {
				c := cmbCodeRe.FindStringSubmatch(r.CcyNbrEng)
				t, e := time.ParseInLocation("2006年1月2日 15:04:05", r.RatDat+" "+r.RatTim, shanghai)
				if len(c) == 2 && e == nil {
					m[c[1]] = t.Format(time.DateTime)
				}
			}
		}
	case "hsbchk":
		var doc struct {
			DetailRates []struct{ CCY, LastUpdateDate string }
		}
		if json.Unmarshal(raw, &doc) == nil {
			for _, r := range doc.DetailRates {
				if d, e := time.Parse("2006-01-02 15:04:05 -0700", r.LastUpdateDate); e == nil {
					m[r.CCY] = d.In(shanghai).Format(time.DateTime)
				}
			}
		}
	}
	return m
}
