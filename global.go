package main

import (
	"bytes"
	_ "embed"
	"encoding/json"
	"encoding/xml"
	"fmt"
	"io"
	"net/http"
	"strings"
	"sync"
	"time"

	"github.com/shopspring/decimal"
)

const rbaURL = "https://www.rba.gov.au/rss/rss-cb-exchange-rates.xml"

var wisePairs = []string{"HKD", "CNY", "EUR", "JPY", "GBP", "SGD", "AUD", "CHF", "CAD", "NZD", "KRW", "THB"}

//go:embed wise.json
var wiseSeed []byte

//go:embed boc_ca.json
var bocCASeed []byte

//go:embed rba.xml
var rbaSeed []byte

func boccaURL() string {
	start := time.Now().AddDate(0, 0, -100).Format(time.DateOnly)
	return "https://www.bankofcanada.ca/valet/observations/FXUSDCAD,FXEURCAD,FXCNYCAD,FXHKDCAD,FXJPYCAD,FXGBPCAD,FXSGDCAD,FXAUDCAD,FXCHFCAD,FXNZDCAD,FXKRWCAD,FXTHBCAD,FXTWDCAD/json?start_date=" + start
}

// parseWise parses Wise snapshot / batch payload: {"asOf":"RFC3339","quotes":{"USD":"1",...}}
func parseWise(raw []byte) (feed, error) {
	var doc struct {
		AsOf   string            `json:"asOf"`
		Quotes map[string]string `json:"quotes"`
	}
	if err := json.Unmarshal(raw, &doc); err != nil {
		return feed{}, err
	}
	ts, err := time.Parse(time.RFC3339Nano, strings.TrimSpace(doc.AsOf))
	if err != nil || ts.After(time.Now().Add(10*time.Minute)) {
		return feed{}, fmt.Errorf("bad Wise timestamp")
	}
	quotes := map[string]string{"USD": "1"}
	for c, val := range doc.Quotes {
		if !code.MatchString(c) {
			continue
		}
		v, err := decimal.NewFromString(strings.TrimSpace(val))
		if err != nil || !v.IsPositive() {
			return feed{}, fmt.Errorf("bad Wise rate: %s", c)
		}
		quotes[c] = v.String()
	}
	if quotes["HKD"] == "" || quotes["CNY"] == "" || quotes["EUR"] == "" || len(quotes) < 8 {
		return feed{}, fmt.Errorf("incomplete Wise batch")
	}
	data, err := json.Marshal(quotes)
	return feed{ts.In(shanghai).Format(time.DateTime), data}, err
}

// fetchWiseBatch calls Wise's documented unauthenticated /v1/quotes endpoint across major USD pairs.
func fetchWiseBatch() ([]byte, error) {
	client := http.Client{Timeout: 12 * time.Second}
	type resItem struct {
		ccy, rate string
		ts        time.Time
		err       error
	}
	ch := make(chan resItem, len(wisePairs))
	sem := make(chan struct{}, 4)
	var wg sync.WaitGroup
	for _, t := range wisePairs {
		wg.Add(1)
		go func(target string) {
			defer wg.Done()
			sem <- struct{}{}
			defer func() { <-sem }()
			url := fmt.Sprintf("https://api.wise.com/v1/quotes?source=USD&target=%s&sourceAmount=1000&rateType=FIXED", target)
			res, err := client.Get(url)
			if err != nil {
				ch <- resItem{ccy: target, err: err}
				return
			}
			defer res.Body.Close()
			if res.StatusCode != 200 {
				ch <- resItem{ccy: target, err: fmt.Errorf("HTTP %d", res.StatusCode)}
				return
			}
			var item struct {
				Rate        json.Number `json:"rate"`
				CreatedTime string      `json:"createdTime"`
			}
			dec := json.NewDecoder(res.Body)
			dec.UseNumber()
			if err := dec.Decode(&item); err != nil {
				ch <- resItem{ccy: target, err: err}
				return
			}
			ts, err := time.Parse(time.RFC3339Nano, strings.TrimSpace(item.CreatedTime))
			if err != nil {
				ch <- resItem{ccy: target, err: err}
				return
			}
			ch <- resItem{ccy: target, rate: item.Rate.String(), ts: ts}
		}(t)
	}
	wg.Wait()
	close(ch)
	quotes := map[string]string{"USD": "1"}
	times := map[string]string{}
	var latest time.Time
	for r := range ch {
		if r.err != nil {
			continue
		}
		quotes[r.ccy] = r.rate
		times[r.ccy] = r.ts.In(shanghai).Format(time.DateTime)
		if r.ts.After(latest) {
			latest = r.ts
		}
	}
	if quotes["HKD"] == "" || quotes["CNY"] == "" || quotes["EUR"] == "" || len(quotes) < 8 || latest.IsZero() {
		return nil, fmt.Errorf("incomplete Wise live batch (%d quotes)", len(quotes))
	}
	return json.Marshal(struct {
		AsOf   string            `json:"asOf"`
		Quotes map[string]string `json:"quotes"`
		Times  map[string]string `json:"times"`
	}{AsOf: latest.UTC().Format(time.RFC3339Nano), Quotes: quotes, Times: times})
}

// parseBoCCA parses Bank of Canada Valet JSON observations into CAD-base daily map (1 CAD = X foreign).
func parseBoCCA(raw []byte) (feed, error) {
	var doc struct {
		Observations []map[string]json.RawMessage `json:"observations"`
	}
	if err := json.Unmarshal(raw, &doc); err != nil {
		return feed{}, err
	}
	one := decimal.NewFromInt(1)
	daily := table{}
	latest := ""

	for _, obs := range doc.Observations {
		var dStr string
		if err := json.Unmarshal(obs["d"], &dStr); err != nil {
			continue
		}
		dt, err := time.Parse(time.DateOnly, dStr)
		if err != nil || dt.Format(time.DateOnly) > today() {
			continue
		}
		m := map[string]string{"CAD": "1"}
		for k, msg := range obs {
			if !strings.HasPrefix(k, "FX") || !strings.HasSuffix(k, "CAD") || len(k) != 8 {
				continue
			}
			c := k[2:5]
			var cell struct {
				V string `json:"v"`
			}
			if err := json.Unmarshal(msg, &cell); err != nil || strings.TrimSpace(cell.V) == "" {
				continue
			}
			v, err := decimal.NewFromString(strings.TrimSpace(cell.V))
			if err != nil || !v.IsPositive() {
				continue
			}
			// FX<C>CAD is CAD per 1 <C> => 1 CAD = 1/v <C>
			m[c] = one.DivRound(v, 10).String()
		}
		if m["USD"] == "" || m["EUR"] == "" || len(m) < 6 {
			continue
		}
		daily[dStr] = m
		if dStr > latest {
			latest = dStr
		}
	}
	if len(daily) < 10 || latest == "" {
		return feed{}, fmt.Errorf("incomplete BoC Canada feed (%d days)", len(daily))
	}
	data, err := json.Marshal(daily)
	return feed{latest, data}, err
}

// parseRBA parses Reserve Bank of Australia daily RSS XML (1 AUD = X foreign).
func parseRBA(raw []byte) (feed, error) {
	dec := xml.NewDecoder(bytes.NewReader(raw))
	quotes := map[string]string{"AUD": "1"}
	var latest time.Time
	inItem := false
	var curTag, curBase, curTarget, curVal, curDate string
	for {
		tok, err := dec.Token()
		if err != nil && err != io.EOF {
			return feed{}, err
		}
		if err != nil {
			break
		}
		switch el := tok.(type) {
		case xml.StartElement:
			if el.Name.Local == "item" {
				inItem = true
				curBase, curTarget, curVal, curDate = "", "", "", ""
			} else if inItem {
				curTag = el.Name.Local
			}
		case xml.CharData:
			if !inItem {
				continue
			}
			s := strings.TrimSpace(string(el))
			if s == "" {
				continue
			}
			switch curTag {
			case "baseCurrency":
				curBase = s
			case "targetCurrency":
				curTarget = s
			case "value":
				curVal = s
			case "date":
				curDate = s
			}
		case xml.EndElement:
			if el.Name.Local == "item" && inItem {
				inItem = false
				if curBase == "AUD" && code.MatchString(curTarget) && curTarget != "XXX" && curTarget != "XDR" && curVal != "" {
					if v, err := decimal.NewFromString(curVal); err == nil && v.IsPositive() {
						quotes[curTarget] = v.String()
						dt, err := time.Parse(time.RFC3339, curDate)
						if err != nil || (!latest.IsZero() && !dt.Equal(latest)) {
							return feed{}, fmt.Errorf("inconsistent RBA timestamps")
						}
						latest = dt
					}
				}
			}
			curTag = ""
		}
	}
	if quotes["USD"] == "" || quotes["CNY"] == "" || quotes["EUR"] == "" || len(quotes) < 10 || latest.IsZero() || latest.After(time.Now().Add(2*time.Minute)) {
		return feed{}, fmt.Errorf("incomplete RBA feed (%d quotes)", len(quotes))
	}
	data, err := json.Marshal(quotes)
	return feed{latest.In(shanghai).Format(time.DateTime), data}, err
}

func (s *store) initGlobalFeeds() error {
	for _, tbl := range []string{
		"CREATE TABLE IF NOT EXISTS wise_days (d TEXT PRIMARY KEY,ts TEXT,q BLOB)",
		"CREATE TABLE IF NOT EXISTS rba_days (d TEXT PRIMARY KEY,ts TEXT,q BLOB)",
	} {
		if _, err := s.db.Exec(tbl); err != nil {
			return err
		}
	}
	seeds := []struct {
		key   string
		raw   []byte
		parse func([]byte) (feed, error)
	}{
		{"WISE", wiseSeed, parseWise},
		{"BOCCA", bocCASeed, parseBoCCA},
		{"RBA", rbaSeed, parseRBA},
	}
	for _, p := range seeds {
		f, err := p.parse(p.raw)
		if err != nil {
			return err
		}
		if err := s.saveFeed(p.key, f, false); err != nil {
			return err
		}
	}

	return nil
}

func (s *store) extendGlobalFeeds(b *Board) error {
	var raw []byte
	// Wise
	if err := s.db.QueryRow("SELECT d,raw,checked FROM external_feeds WHERE k='WISE'").Scan(&b.WiseAsOf, &raw, &b.WiseChecked); err != nil {
		return err
	}
	if err := json.Unmarshal(raw, &b.Wise); err != nil {
		return err
	}
	if len(b.WiseAsOf) >= 10 {
		if _, err := s.db.Exec("INSERT INTO wise_days VALUES(?,?,?) ON CONFLICT(d) DO UPDATE SET ts=excluded.ts,q=excluded.q WHERE excluded.ts>=wise_days.ts", b.WiseAsOf[:10], b.WiseAsOf, raw); err != nil {
			return err
		}
	}
	if _, err := s.db.Exec("DELETE FROM wise_days WHERE d<date('now','-7 days')"); err != nil {
		return err
	}
	b.WiseHistory = map[string]map[string]string{}
	wrows, err := s.db.Query("SELECT d,q FROM wise_days")
	if err != nil {
		return err
	}
	for wrows.Next() {
		var d string
		var qraw []byte
		var q map[string]string
		if err := wrows.Scan(&d, &qraw); err != nil {
			wrows.Close()
			return err
		}
		if err := json.Unmarshal(qraw, &q); err != nil {
			wrows.Close()
			return err
		}
		b.WiseHistory[d] = q
	}
	wrows.Close()
	if err := wrows.Err(); err != nil {
		return err
	}

	// Bank of Canada (90-day daily map)
	if err := s.db.QueryRow("SELECT raw,checked FROM external_feeds WHERE k='BOCCA'").Scan(&raw, &b.BoCCAChecked); err != nil {
		return err
	}
	if err := json.Unmarshal(raw, &b.BoCCA); err != nil {
		return err
	}

	// Reserve Bank of Australia
	if err := s.db.QueryRow("SELECT d,raw,checked FROM external_feeds WHERE k='RBA'").Scan(&b.RBAAsOf, &raw, &b.RBAChecked); err != nil {
		return err
	}
	if err := json.Unmarshal(raw, &b.RBA); err != nil {
		return err
	}
	if len(b.RBAAsOf) >= 10 {
		if _, err := s.db.Exec("INSERT INTO rba_days VALUES(?,?,?) ON CONFLICT(d) DO UPDATE SET ts=excluded.ts,q=excluded.q WHERE excluded.ts>rba_days.ts", b.RBAAsOf[:10], b.RBAAsOf, raw); err != nil {
			return err
		}
	}
	if _, err := s.db.Exec("DELETE FROM rba_days WHERE d<date('now','-100 days')"); err != nil {
		return err
	}
	b.RBAHistory = map[string]map[string]string{}
	rrows, err := s.db.Query("SELECT d,q FROM rba_days")
	if err != nil {
		return err
	}
	defer rrows.Close()
	for rrows.Next() {
		var d string
		var qraw []byte
		var q map[string]string
		if err := rrows.Scan(&d, &qraw); err != nil {
			return err
		}
		if err := json.Unmarshal(qraw, &q); err != nil {
			return err
		}
		b.RBAHistory[d] = q
	}
	return rrows.Err()
}
