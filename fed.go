package main

import (
	"encoding/json"
	"fmt"
	"github.com/shopspring/decimal"
	"regexp"
	"strings"
	"time"
)

const fedURL = "https://www.federalreserve.gov/releases/h10/current/"

var releaseRE = regexp.MustCompile("Release Date: *([A-Za-z]+ [0-9]{1,2}, [0-9]{4})")
var datesRE = regexp.MustCompile("(?i)<th[^>]*id=\"a[3-7]\"[^>]*>\\s*([a-zA-Z]+)\\.?\\s+([0-9]{1,2})\\s*</th>")
var trRE = regexp.MustCompile("(?is)<tr[^>]*>(.*?)</tr>")
var cellRE = regexp.MustCompile("(?is)<t[dh][^>]*>\\s*([^<]*?)\\s*</t[dh]>")

func parseFed(b []byte) (feed, error) {
	html := string(b)
	release := releaseRE.FindStringSubmatch(html)
	headers := datesRE.FindAllStringSubmatch(html, -1)
	bad := fmt.Errorf("invalid H.10 release")
	if len(release) != 2 || len(headers) != 5 {
		return feed{}, bad
	}
	date, e := time.Parse("January 2, 2006", release[1])
	if e != nil || date.Format(time.DateOnly) > today() {
		return feed{}, bad
	}
	days := [5]string{}
	hist := table{}
	for i, h := range headers {
		if len(h[1]) < 3 {
			return feed{}, bad
		}
		d, e := time.Parse("Jan 2 2006", h[1][:3]+" "+h[2]+" "+date.Format("2006"))
		if e != nil {
			return feed{}, bad
		}
		if d.After(date) {
			d = d.AddDate(-1, 0, 0)
		}
		if date.Sub(d) > 16*24*time.Hour {
			return feed{}, bad
		}
		days[i] = d.Format(time.DateOnly)
		if i > 0 && days[i-1] >= days[i] {
			return feed{}, bad
		}
		hist[days[i]] = map[string]string{"USD": "1"}
	}
	for _, r := range trRE.FindAllStringSubmatch(html, -1) {
		cols := cellRE.FindAllStringSubmatch(r[1], -1)
		if len(cols) != 7 {
			continue
		}
		var c string
		switch strings.TrimSpace(cols[0][1]) {
		case "CHINA, P.R.":
			c = "CNY"
		case "HONG KONG":
			c = "HKD"
		case "*EMU MEMBERS":
			c = "EUR"
		case "JAPAN":
			c = "JPY"
		default:
			continue
		}
		for i, f := range cols[2:] {
			v, e := decimal.NewFromString(strings.TrimSpace(f[1]))
			if e != nil || !v.IsPositive() {
				continue
			}
			if c == "EUR" {
				v = decimal.NewFromInt(1).DivRound(v, 16)
			}
			hist[days[i]][c] = v.String()
		}
	}
	latest := ""
	for _, day := range days {
		if len(hist[day]) != 5 {
			delete(hist, day)
		} else {
			latest = day
		}
	}
	if len(hist) < 2 {
		return feed{}, bad
	}
	raw, e := json.Marshal(hist)
	return feed{latest, raw}, e
}
func (s *store) extendMonitor(b *Board) error {
	b.Fed = table{}
	b.Clocks = map[string]stamps{}
	var raw []byte
	if err := s.db.QueryRow("SELECT COALESCE((SELECT checked FROM external_feeds WHERE k='FED'),''),(SELECT raw FROM external_feeds WHERE k='FED')").Scan(&b.FedChecked, &raw); err != nil {
		return err
	}
	if len(raw) > 0 {
		if err := json.Unmarshal(raw, &b.Fed); err != nil {
			return err
		}
	}
	rows, err := s.db.Query("SELECT lower(k),data FROM quote_clock")
	if err != nil {
		return err
	}
	defer rows.Close()
	for rows.Next() {
		var k string
		var clocks stamps
		if e := rows.Scan(&k, &raw); e != nil {
			return e
		}
		if e := json.Unmarshal(raw, &clocks); e != nil {
			return e
		}
		if clocks != nil {
			b.Clocks[k] = clocks
		}
	}
	return rows.Err()
}
