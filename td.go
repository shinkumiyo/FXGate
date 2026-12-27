package main

import (
	"bufio"
	"bytes"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"time"

	"github.com/shopspring/decimal"
)

var tdPairs = []string{"CNY", "HKD", "EUR", "JPY", "GBP", "SGD", "AUD", "CHF"}
var tdURL = "https://api.twelvedata.com/exchange_rate?symbol=USD/" + strings.Join(tdPairs, ",USD/")
var tdBatchCredits = len(tdPairs)

const tdDailyCap = 768 // hard safety cap matching 96×8 under Twelve Data's 800/day free quota

func loadLocalEnv() {
	if strings.TrimSpace(os.Getenv("TWELVE_DATA_KEY")) != "" {
		return
	}
	candidates := []string{"fxgate.env"}
	if exe, err := os.Executable(); err == nil {
		dir := filepath.Dir(exe)
		if p := filepath.Join(dir, "fxgate.env"); p != "fxgate.env" {
			candidates = append(candidates, p)
		}
	}
	for _, path := range candidates {
		f, err := os.Open(path)
		if err != nil {
			continue
		}
		sc := bufio.NewScanner(f)
		for sc.Scan() {
			line := strings.TrimSpace(sc.Text())
			if line == "" || strings.HasPrefix(line, "#") {
				continue
			}
			k, v, ok := strings.Cut(line, "=")
			if !ok {
				continue
			}
			k = strings.TrimSpace(k)
			v = strings.Trim(strings.TrimSpace(v), `"'`)
			if k == "TWELVE_DATA_KEY" && v != "" && os.Getenv(k) == "" {
				_ = os.Setenv(k, v)
			}
		}
		f.Close()
		if tdKey() != "" {
			return
		}
	}
}

func tdKey() string {
	return strings.TrimSpace(os.Getenv("TWELVE_DATA_KEY"))
}

func parseTwelveData(raw []byte) (feed, error) {
	var top map[string]json.RawMessage
	dec := json.NewDecoder(bytes.NewReader(raw))
	dec.UseNumber()
	if err := dec.Decode(&top); err != nil {
		return feed{}, err
	}
	if _, hasErr := top["code"]; hasErr {
		return feed{}, fmt.Errorf("Twelve Data error response")
	}
	if statusRaw, hasStatus := top["status"]; hasStatus {
		var st string
		if json.Unmarshal(statusRaw, &st) == nil && st == "error" {
			return feed{}, fmt.Errorf("Twelve Data error status")
		}
	}
	quotes := map[string]string{"USD": "1"}
	var latest int64
	nowLimit := time.Now().Add(10 * time.Minute).Unix()
	for k, msg := range top {
		if !strings.HasPrefix(k, "USD/") {
			continue
		}
		var item struct {
			Symbol    string      `json:"symbol"`
			Rate      json.Number `json:"rate"`
			Timestamp int64       `json:"timestamp"`
		}
		d := json.NewDecoder(bytes.NewReader(msg))
		d.UseNumber()
		if err := d.Decode(&item); err != nil {
			return feed{}, fmt.Errorf("bad Twelve Data item: %s", k)
		}
		c := strings.TrimPrefix(k, "USD/")
		if item.Symbol != "" && item.Symbol != k {
			return feed{}, fmt.Errorf("TD symbol mismatch")
		}
		if !code.MatchString(c) {
			continue
		}
		v, err := decimal.NewFromString(item.Rate.String())
		if err != nil || !v.IsPositive() {
			return feed{}, fmt.Errorf("bad Twelve Data rate: %s", c)
		}
		if item.Timestamp < 1700000000 || item.Timestamp > nowLimit {
			return feed{}, fmt.Errorf("bad Twelve Data timestamp: %s", c)
		}
		quotes[c] = item.Rate.String()
		if item.Timestamp > latest {
			latest = item.Timestamp
		}
	}
	if quotes["HKD"] == "" || quotes["CNY"] == "" || len(quotes) < 6 {
		return feed{}, fmt.Errorf("incomplete Twelve Data batch")
	}
	ts := time.Unix(latest, 0).In(shanghai).Format(time.DateTime)
	data, err := json.Marshal(quotes)
	return feed{ts, data}, err
}

func fetchTwelveData(key string) ([]byte, error) {
	req, err := http.NewRequest("GET", tdURL, nil)
	if err != nil {
		return nil, err
	}
	req.Header.Set("Authorization", "apikey "+key)
	client := http.Client{Timeout: 22 * time.Second}
	res, err := client.Do(req)
	if err != nil {
		return nil, fmt.Errorf("request failed")
	}
	defer res.Body.Close()
	if res.StatusCode != 200 {
		return nil, fmt.Errorf("HTTP %d", res.StatusCode)
	}
	return io.ReadAll(io.LimitReader(res.Body, 2<<20))
}

func (s *store) tdCreditsToday() int {
	today := time.Now().UTC().Format(time.DateOnly)
	var d, raw string
	_ = s.db.QueryRow("SELECT v FROM meta WHERE k='td_day'").Scan(&d)
	if d != today {
		return 0
	}
	_ = s.db.QueryRow("SELECT v FROM meta WHERE k='td_used'").Scan(&raw)
	n, _ := strconv.Atoi(raw)
	return n
}

func (s *store) addTDCredits(n int) error {
	day := time.Now().UTC().Format(time.DateOnly)
	used := s.tdCreditsToday() + n
	_, e := s.db.Exec("INSERT OR REPLACE INTO meta VALUES('td_day',?),('td_used',?)", day, strconv.Itoa(used))
	return e
}
func (s *store) initTD() error {
	if _, err := s.db.Exec("CREATE TABLE IF NOT EXISTS td_days (d TEXT PRIMARY KEY,ts TEXT,q BLOB)"); err != nil {
		return err
	}
	return nil
}

func (s *store) extendTD(b *Board) error {
	b.TDEnabled = tdKey() != ""
	b.TDUsed = s.tdCreditsToday()
	b.TDCap = tdDailyCap
	b.TD = map[string]string{}
	b.TDHistory = map[string]map[string]string{}
	var raw []byte
	err := s.db.QueryRow("SELECT d,raw,checked FROM external_feeds WHERE k='TD'").Scan(&b.TDAsOf, &raw, &b.TDChecked)
	if err == nil && len(raw) > 0 {
		if err := json.Unmarshal(raw, &b.TD); err != nil {
			return err
		}
		if len(b.TDAsOf) >= 10 {
			if _, err := s.db.Exec("INSERT INTO td_days VALUES(?,?,?) ON CONFLICT(d) DO UPDATE SET ts=excluded.ts,q=excluded.q WHERE excluded.ts>=td_days.ts", b.TDAsOf[:10], b.TDAsOf, raw); err != nil {
				return err
			}
		}
	}
	if _, err := s.db.Exec("DELETE FROM td_days WHERE d<date('now','-100 days')"); err != nil {
		return err
	}
	rows, err := s.db.Query("SELECT d,q FROM td_days")
	if err != nil {
		return err
	}
	defer rows.Close()
	for rows.Next() {
		var d string
		var qraw []byte
		var q map[string]string
		if err := rows.Scan(&d, &qraw); err != nil {
			return err
		}
		if err := json.Unmarshal(qraw, &q); err != nil {
			return err
		}
		b.TDHistory[d] = q
	}
	return rows.Err()
}
