package main

import (
	"bytes"
	_ "embed"
	"encoding/json"
	"fmt"
	"regexp"
	"strings"
	"time"

	"github.com/shopspring/decimal"
)

const cfetsURL = "https://www.chinamoney.com.cn/r/cms/www/chinamoney/data/fx/ccpr.json"
const cmbURL = "https://fx.cmbchina.com/api/v1/fx/rate"
const hsbcURL = "https://rbwm-api.hsbc.com.hk/digital-pws-tools-investments-eapi-prod-proxy/v1/investments/exchange-rate?locale=zh_HK"

//go:embed cfets.json
var cfetsSeed []byte

//go:embed cmb.json
var cmbSeed []byte

//go:embed hsbc.json
var hsbcSeed []byte

var cfetsPairRe = regexp.MustCompile(`^(100)?([A-Z]{3})/([A-Z]{3})$`)
var cfetsDateRe = regexp.MustCompile(`^(\d{4}-\d{2}-\d{2})\s+(\d{1,2}):(\d{2})$`)
var cmbCodeRe = regexp.MustCompile(`([A-Z]{3})\s*$`)
var cmbDateRe = regexp.MustCompile(`^(\d{4})年(\d{1,2})月(\d{1,2})日\s+(\d{2}:\d{2}:\d{2})$`)

// parseCFETS normalizes PBOC/CFETS central parity rates to CNY-base (1 CNY = X foreign).
func parseCFETS(raw []byte) (feed, error) {
	var doc struct {
		Data struct {
			LastDate string `json:"lastDate"`
		} `json:"data"`
		Records []struct {
			Pair  string `json:"vrtEName"`
			Price string `json:"price"`
		} `json:"records"`
	}
	if err := json.Unmarshal(raw, &doc); err != nil {
		return feed{}, err
	}
	m := cfetsDateRe.FindStringSubmatch(strings.TrimSpace(doc.Data.LastDate))
	if len(m) != 4 {
		return feed{}, fmt.Errorf("bad CFETS date")
	}
	hour := m[2]
	if len(hour) == 1 {
		hour = "0" + hour
	}
	tsStr := m[1] + " " + hour + ":" + m[3] + ":00"
	ts, err := time.ParseInLocation(time.DateTime, tsStr, shanghai)
	if err != nil || ts.After(time.Now().Add(10*time.Minute)) {
		return feed{}, fmt.Errorf("invalid CFETS timestamp")
	}
	one := decimal.NewFromInt(1)
	hundred := decimal.NewFromInt(100)
	quotes := map[string]string{"CNY": "1"}
	for _, r := range doc.Records {
		pm := cfetsPairRe.FindStringSubmatch(strings.TrimSpace(r.Pair))
		if len(pm) != 4 {
			continue
		}
		v, err := decimal.NewFromString(strings.TrimSpace(r.Price))
		if err != nil || !v.IsPositive() {
			continue
		}
		scale := one
		if pm[1] == "100" {
			scale = hundred
		}
		if pm[3] == "CNY" {
			// e.g. USD/CNY = 6.7004 or 100JPY/CNY = 4.1342 => 1 CNY = scale / v foreign
			quotes[pm[2]] = scale.DivRound(v, 10).String()
		} else if pm[2] == "CNY" {
			// e.g. CNY/KRW = 199.57 => 1 CNY = v / scale foreign
			quotes[pm[3]] = v.DivRound(scale, 10).String()
		}
	}
	if quotes["USD"] == "" || quotes["HKD"] == "" || quotes["EUR"] == "" || len(quotes) < 10 {
		return feed{}, fmt.Errorf("incomplete CFETS feed")
	}
	data, err := json.Marshal(quotes)
	return feed{ts.Format(time.DateTime), data}, err
}

// parseCMB parses China Merchants Bank TT buy/sell quotes (per 100 foreign => CNY per 1).
func parseCMB(raw []byte) (feed, error) {
	var doc struct {
		ReturnCode string `json:"returnCode"`
		Body       []struct {
			Eng    string `json:"ccyNbrEng"`
			Bid    string `json:"rthBid"`
			Ask    string `json:"rthOfr"`
			RatDat string `json:"ratDat"`
			RatTim string `json:"ratTim"`
		} `json:"body"`
	}
	if err := json.Unmarshal(raw, &doc); err != nil {
		return feed{}, err
	}
	if doc.ReturnCode != "SUC0000" {
		return feed{}, fmt.Errorf("bad CMB returnCode")
	}
	quotes := map[string][2]string{"CNY": {"1", "1"}}
	var latest time.Time
	for _, r := range doc.Body {
		cm := cmbCodeRe.FindStringSubmatch(r.Eng)
		if len(cm) != 2 || !code.MatchString(cm[1]) {
			continue
		}
		bid, e := decimal.NewFromString(strings.TrimSpace(r.Bid))
		ask, f := decimal.NewFromString(strings.TrimSpace(r.Ask))
		if e != nil || f != nil || !bid.IsPositive() || ask.LessThan(bid) || ask.GreaterThan(bid.Mul(decimal.NewFromInt(2))) {
			continue
		}
		dm := cmbDateRe.FindStringSubmatch(strings.TrimSpace(r.RatDat) + " " + strings.TrimSpace(r.RatTim))
		if len(dm) != 5 {
			return feed{}, fmt.Errorf("bad CMB timestamp")
		}
		if len(dm[2]) == 1 {
			dm[2] = "0" + dm[2]
		}
		if len(dm[3]) == 1 {
			dm[3] = "0" + dm[3]
		}
		t, err := time.ParseInLocation(time.DateTime, dm[1]+"-"+dm[2]+"-"+dm[3]+" "+dm[4], shanghai)
		if err != nil || t.After(time.Now().Add(10*time.Minute)) {
			return feed{}, fmt.Errorf("bad CMB timestamp")
		}
		if t.After(latest) {
			latest = t
		}
		quotes[cm[1]] = [2]string{bid.Shift(-2).String(), ask.Shift(-2).String()}
	}
	if quotes["USD"][0] == "" || quotes["HKD"][0] == "" || len(quotes) < 6 {
		return feed{}, fmt.Errorf("incomplete CMB feed")
	}
	data, err := json.Marshal(quotes)
	return feed{latest.Format(time.DateTime), data}, err
}

// parseHSBCHK parses HSBC Hong Kong TT buy/sell quotes (HKD per 1 foreign).
func parseHSBCHK(raw []byte) (feed, error) {
	var doc struct {
		DetailRates []struct {
			CCY     string `json:"ccy"`
			TTBuy   string `json:"ttBuyRt"`
			TTSell  string `json:"ttSelRt"`
			Updated string `json:"lastUpdateDate"`
		} `json:"detailRates"`
	}
	dec := json.NewDecoder(bytes.NewReader(raw))
	dec.UseNumber()
	if err := dec.Decode(&doc); err != nil {
		return feed{}, err
	}
	quotes := map[string][2]string{"HKD": {"1", "1"}}
	var latest time.Time
	for _, r := range doc.DetailRates {
		c := strings.TrimSpace(r.CCY)
		bs := strings.TrimSpace(r.TTBuy)
		as := strings.TrimSpace(r.TTSell)
		if !code.MatchString(c) || bs == "" || as == "" {
			continue
		}
		bid, e := decimal.NewFromString(bs)
		ask, f := decimal.NewFromString(as)
		if e != nil || f != nil || !bid.IsPositive() || ask.LessThan(bid) || ask.GreaterThan(bid.Mul(decimal.NewFromInt(2))) {
			continue
		}
		t, err := time.Parse("2006-01-02 15:04:05 -0700", strings.TrimSpace(r.Updated))
		if err != nil || t.After(time.Now().Add(10*time.Minute)) {
			continue
		}
		t = t.In(shanghai)
		if t.After(latest) {
			latest = t
		}
		quotes[c] = [2]string{bs, as}
	}
	if quotes["USD"][0] == "" || quotes["CNY"][0] == "" || len(quotes) < 6 {
		return feed{}, fmt.Errorf("incomplete HSBC HK feed")
	}
	data, err := json.Marshal(quotes)
	return feed{latest.Format(time.DateTime), data}, err
}

func (s *store) initInstitutions() error {
	if _, err := s.db.Exec("CREATE TABLE IF NOT EXISTS cfets_days (d TEXT PRIMARY KEY,ts TEXT,q BLOB)"); err != nil {
		return err
	}
	seeds := []struct {
		key   string
		raw   []byte
		parse func([]byte) (feed, error)
	}{
		{"CFETS", cfetsSeed, parseCFETS},
		{"CMB", cmbSeed, parseCMB},
		{"HSBCHK", hsbcSeed, parseHSBCHK},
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

func (s *store) extendInstitutions(b *Board) error {
	var raw []byte
	if err := s.db.QueryRow("SELECT d,raw,checked FROM external_feeds WHERE k='CFETS'").Scan(&b.CFETSAsOf, &raw, &b.CFETSChecked); err != nil {
		return err
	}
	if err := json.Unmarshal(raw, &b.CFETS); err != nil {
		return err
	}
	if len(b.CFETSAsOf) >= 10 {
		if _, err := s.db.Exec("INSERT INTO cfets_days VALUES(?,?,?) ON CONFLICT(d) DO UPDATE SET ts=excluded.ts,q=excluded.q WHERE excluded.ts>cfets_days.ts", b.CFETSAsOf[:10], b.CFETSAsOf, raw); err != nil {
			return err
		}
	}
	if _, err := s.db.Exec("DELETE FROM cfets_days WHERE d<date('now','-100 days')"); err != nil {
		return err
	}
	b.CFETSHistory = map[string]map[string]string{}
	rows, err := s.db.Query("SELECT d,q FROM cfets_days")
	if err != nil {
		return err
	}
	for rows.Next() {
		var d string
		var qraw []byte
		var q map[string]string
		if err := rows.Scan(&d, &qraw); err != nil {
			rows.Close()
			return err
		}
		if err := json.Unmarshal(qraw, &q); err != nil {
			rows.Close()
			return err
		}
		b.CFETSHistory[d] = q
	}
	rows.Close()
	if err := rows.Err(); err != nil {
		return err
	}

	if err := s.db.QueryRow("SELECT d,raw,checked FROM external_feeds WHERE k='CMB'").Scan(&b.CMBAsOf, &raw, &b.CMBChecked); err != nil {
		return err
	}
	if err := json.Unmarshal(raw, &b.CMBTT); err != nil {
		return err
	}
	if err := s.db.QueryRow("SELECT d,raw,checked FROM external_feeds WHERE k='HSBCHK'").Scan(&b.HSBCAsOf, &raw, &b.HSBCChecked); err != nil {
		return err
	}
	return json.Unmarshal(raw, &b.HSBCTT)
}
