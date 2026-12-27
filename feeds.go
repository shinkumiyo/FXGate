package main

import (
	_ "embed"
	"encoding/json"
	"encoding/xml"
	"fmt"
	"regexp"
	"time"

	"github.com/shopspring/decimal"
)

const ecbURL = "https://www.ecb.europa.eu/stats/eurofxref/eurofxref-hist-90d.xml"
const mainlandURL = "https://www.boc.cn/sourcedb/whpj/"

//go:embed ecb.xml
var euroSeed []byte

//go:embed boc-sample.html
var mainlandSeed []byte

type table map[string]map[string]string
type feed struct {
	Date string
	Data []byte
}

func euroRates(raw []byte) (feed, error) {
	var doc struct {
		Days []struct {
			Date  string `xml:"time,attr"`
			Rates []struct {
				Currency string `xml:"currency,attr"`
				Rate     string `xml:"rate,attr"`
			} `xml:"Cube"`
		} `xml:"Cube>Cube"`
	}
	if err := xml.Unmarshal(raw, &doc); err != nil {
		return feed{}, err
	}
	daily := table{}
	latest := ""
	for _, day := range doc.Days {
		d, e := time.Parse(time.DateOnly, day.Date)
		if e != nil || d.Format(time.DateOnly) > today() || daily[day.Date] != nil {
			return feed{}, fmt.Errorf("bad ECB date")
		}
		m := map[string]string{"EUR": "1"}
		for _, p := range day.Rates {
			v, err := decimal.NewFromString(p.Rate)
			if err != nil || !v.IsPositive() || !code.MatchString(p.Currency) || m[p.Currency] != "" {
				return feed{}, fmt.Errorf("bad ECB rate")
			}
			m[p.Currency] = p.Rate
		}
		if m["CNY"] == "" || m["HKD"] == "" || m["USD"] == "" || len(m) < 20 {
			return feed{}, fmt.Errorf("incomplete ECB rate list")
		}
		daily[day.Date] = m
		if latest < day.Date {
			latest = day.Date
		}
	}
	if len(daily) < 45 {
		return feed{}, fmt.Errorf("incomplete ECB 90-day feed")
	}
	data, err := json.Marshal(daily)
	return feed{latest, data}, err
}

var cnRows = regexp.MustCompile("(?is)<tr[^>]*data-currency=[^>]*>(.*?)</tr>")
var cnCells = regexp.MustCompile("(?is)<td[^>]*>\\s*([^<]*?)\\s*</td>")
var cnCodes = map[string]string{
	"美元": "USD", "港币": "HKD", "日元": "JPY", "英镑": "GBP", "欧元": "EUR", "新加坡元": "SGD", "加拿大元": "CAD", "澳大利亚元": "AUD", "澳门元": "MOP", "瑞士法郎": "CHF", "新西兰元": "NZD", "泰国铢": "THB", "韩国元": "KRW", "新台币": "TWD", "丹麦克朗": "DKK", "印度卢比": "INR", "瑞典克朗": "SEK", "南非兰特": "ZAR", "阿联酋迪拉姆": "AED", "卢布": "RUB", "墨西哥比索": "MXN", "挪威克朗": "NOK", "菲律宾比索": "PHP", "土耳其里拉": "TRY", "林吉特": "MYR", "印尼卢比": "IDR", "沙特里亚尔": "SAR",
}

// Use TT buy / sell only. Cash and central parity columns are separate quotes.
func mainlandRates(raw []byte) (feed, error) {
	quotes := map[string][2]string{"CNY": {"1", "1"}}
	ts := ""
	for _, row := range cnRows.FindAllStringSubmatch(string(raw), -1) {
		fields := cnCells.FindAllStringSubmatch(row[1], -1)
		if len(fields) < 8 {
			continue
		}
		c := cnCodes[fields[0][1]]
		if c == "" || fields[1][1] == "" || fields[3][1] == "" {
			continue
		}
		date, err := time.ParseInLocation("2006/01/02 15:04:05", fields[6][1], shanghai)
		if err != nil || date.After(time.Now().Add(10*time.Minute)) {
			return feed{}, fmt.Errorf("bad BOC date")
		}
		current := date.Format(time.DateTime)
		if ts != "" && ts != current {
			return feed{}, fmt.Errorf("mixed BOC timestamps")
		}
		ts = current
		bid, e := decimal.NewFromString(fields[1][1])
		ask, f := decimal.NewFromString(fields[3][1])
		if e != nil || f != nil || !bid.IsPositive() || ask.LessThan(bid) || ask.GreaterThan(bid.Mul(decimal.NewFromInt(2))) {
			return feed{}, fmt.Errorf("bad BOC spread")
		}
		quotes[c] = [2]string{bid.Shift(-2).String(), ask.Shift(-2).String()}
	}
	if quotes["USD"][0] == "" || quotes["HKD"][0] == "" || len(quotes) < 8 {
		return feed{}, fmt.Errorf("incomplete BOC feed")
	}
	data, err := json.Marshal(quotes)
	return feed{ts, data}, err
}

func (s *store) saveFeed(key string, f feed, live bool) error {
	checked := ""
	if live {
		checked = time.Now().In(shanghai).Format(time.DateTime)
	}
	_, err := s.db.Exec("INSERT INTO external_feeds(k,d,raw,checked) VALUES(?,?,?,?) ON CONFLICT(k) DO UPDATE SET d=excluded.d,raw=excluded.raw,checked=excluded.checked WHERE excluded.d>=external_feeds.d AND excluded.checked<>''", key, f.Date, f.Data, checked)
	return err
}
func (s *store) initFeeds() error {
	if _, err := s.db.Exec("CREATE TABLE IF NOT EXISTS external_feeds(k TEXT PRIMARY KEY,d TEXT,raw BLOB,checked TEXT)"); err != nil {
		return err
	}
	if _, err := s.db.Exec("CREATE TABLE IF NOT EXISTS bank_days (k TEXT,d TEXT,ts TEXT,q BLOB,PRIMARY KEY(k,d))"); err != nil {
		return err
	}
	if err := s.initTD(); err != nil {
		return err
	}
	if err := s.initInstitutions(); err != nil {
		return err
	}
	if err := s.initGlobalFeeds(); err != nil {
		return err
	}
	for _, p := range feeds {
		f, e := p.parse(p.seed)
		if e != nil {
			return e
		}
		if e = s.saveFeed(p.key, f, false); e != nil {
			return e
		}
	}
	return nil
}

var feeds = []struct {
	key, url string
	seed     []byte
	parse    func([]byte) (feed, error)
}{
	{"ECB", ecbURL, euroSeed, euroRates},
	{"BOC", mainlandURL, mainlandSeed, mainlandRates},
}

func (s *store) extend(b *Board) error {
	var raw []byte
	if err := s.db.QueryRow("SELECT raw,checked FROM external_feeds WHERE k='ECB'").Scan(&raw, &b.ECBChecked); err != nil {
		return err
	}
	if err := json.Unmarshal(raw, &b.ECB); err != nil {
		return err
	}
	if err := s.extendGlobalFeeds(b); err != nil {
		return err
	}
	if err := s.extendTD(b); err != nil {
		return err
	}
	if err := s.extendInstitutions(b); err != nil {
		return err
	}
	if err := s.db.QueryRow("SELECT d,raw,checked FROM external_feeds WHERE k='BOC'").Scan(&b.CNAsOf, &raw, &b.CNChecked); err != nil {
		return err
	}
	if err := json.Unmarshal(raw, &b.CNTT); err != nil {
		return err
	}
	b.History = map[string]map[string]map[string][2]string{"boc": {}, "bochk": {}}
	for _, k := range []string{"boc", "bochk"} {
		ts := b.CNAsOf
		data := raw
		if k == "bochk" {
			if err := s.db.QueryRow("SELECT v FROM meta WHERE k='asof'").Scan(&ts); err != nil {
				return err
			}
			if err := s.db.QueryRow("SELECT v FROM meta WHERE k='tt'").Scan(&data); err != nil {
				ts = "2026-12-26 18:02:58"
				data = []byte(bankSeed)
			}
		}
		if len(ts) < 10 {
			return fmt.Errorf("bad bank timestamp")
		}
		if _, err := s.db.Exec("INSERT INTO bank_days VALUES(?,?,?,?) ON CONFLICT(k,d) DO UPDATE SET ts=excluded.ts,q=excluded.q WHERE excluded.ts>=bank_days.ts", k, ts[:10], ts, data); err != nil {
			return err
		}
	}
	if _, err := s.db.Exec("DELETE FROM bank_days WHERE d<date('now','-100 days')"); err != nil {
		return err
	}
	rows, err := s.db.Query("SELECT k,d,q FROM bank_days")
	if err != nil {
		return err
	}
	defer rows.Close()
	for rows.Next() {
		var k, d string
		var raw []byte
		var q map[string][2]string
		if err = rows.Scan(&k, &d, &raw); err != nil {
			return err
		}
		if err = json.Unmarshal(raw, &q); err != nil {
			return err
		}
		b.History[k][d] = q
	}
	return rows.Err()
}
