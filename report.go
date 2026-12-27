package main

import (
	"bytes"
	"encoding/csv"
	"encoding/json"
	"github.com/go-chi/chi/v5"
	"math"
	"net/http"
	"sort"
	"strconv"
	"time"
)

type status struct {
	Source, State, AsOf   string
	Attempts, Success     int
	LastOK, Last, MS, P95 int64
	Values                [5]point
}
type distribution struct {
	Pair                    string
	N, Watch, Review, Alert int
	Median, P95, Max, Last  float64
	At                      int64
}
type summary struct {
	Start, Last int64
	Rounds      int
	Sources     []*status
	Stats       [5]distribution
}
type snapshot struct {
	Summary   summary
	JSON, CSV []byte
}

func quantile(n int, p float64) int { return int(math.Ceil(float64(n)*p)) - 1 }
func gap(a, b point, at int64) (float64, bool) {
	vals := []string{a.Stamp, a.End, b.Stamp, b.End}
	if a.Stamp > a.End || b.Stamp > b.End {
		return 0, false
	}
	for _, v := range vals {
		if _, e := time.ParseInLocation(time.DateTime, v, shanghai); e != nil {
			return 0, false
		}
	}
	sort.Strings(vals)
	lo, e := time.ParseInLocation(time.DateTime, vals[0], shanghai)
	hi, f := time.ParseInLocation(time.DateTime, vals[3], shanghai)
	if e != nil || f != nil || hi.Sub(lo) > 5*time.Minute || lo.Unix() < at-900 || hi.Unix() > at+120 {
		return 0, false
	}
	x, _ := strconv.ParseFloat(a.Rate, 64)
	y, _ := strconv.ParseFloat(b.Rate, 64)
	if x <= 0 || y <= 0 {
		return 0, false
	}
	return math.Round(math.Abs(x/y-1)*1e10) / 1e8, true
}
func (d *distribution) add(at int64, v float64) string {
	d.At = at
	d.N++
	d.Last = v
	d.Max = math.Max(d.Max, v)
	switch {
	case v > .3:
		d.Alert++
		return "alert"
	case v > .1:
		d.Review++
		return "review"
	case v > .05:
		d.Watch++
		return "watch"
	}
	return "normal"
}
func (s *store) rebuild(now int64) error {
	var shot snapshot
	h := &shot.Summary
	st := map[string]*status{}
	ms := map[string][]int64{}
	var diffs [5][]float64
	for i, p := range pairs {
		h.Stats[i].Pair = p
	}
	for _, k := range sources {
		z := &status{Source: k, State: "pending"}
		h.Sources = append(h.Sources, z)
		st[k] = z
	}
	var buf bytes.Buffer
	w := csv.NewWriter(&buf)
	header := []string{"sample_utc_plus_8", "source", "status", "fetch_ms", "as_of_utc_plus_8_or_date"}
	for _, pair := range pairs {
		header = append(header, pair, pair+"_from", pair+"_to")
	}
	for _, p := range pairs {
		header = append(header, p+"_abs_gap_percent", p+"_level")
	}
	w.Write(header)
	rows, err := s.db.Query("SELECT raw FROM monitor WHERE at>? AND at<=? ORDER BY at", now-week, now)
	if err != nil {
		return err
	}
	defer rows.Close()
	for rows.Next() {
		var raw []byte
		var r round
		if err = rows.Scan(&raw); err != nil {
			return err
		}
		if err = json.Unmarshal(raw, &r); err != nil {
			return err
		}
		h.Rounds++
		h.Last = r.At
		if h.Start == 0 {
			h.Start = r.At
		}
		var wise, td observation
		for _, o := range r.Data {
			z := st[o.Source]
			if z == nil || o.State == "idle" {
				continue
			}
			z.State = o.State
			if o.State == "off" || o.State == "limit" {
				continue
			}
			z.Attempts++
			z.Last = r.At
			z.MS = o.MS
			ms[o.Source] = append(ms[o.Source], o.MS)
			if o.State == "ok" {
				z.Success++
				z.LastOK = r.At
				z.AsOf = o.AsOf
				z.Values = o.Values
				if o.Source == "wise" {
					wise = o
				}
				if o.Source == "td" {
					td = o
				}
			}
		}
		fields := make([]string, 10)
		for i := range pairs {
			if v, ok := gap(wise.Values[i], td.Values[i], r.At); ok {
				fields[2*i] = strconv.FormatFloat(v, 'f', 6, 64)
				fields[2*i+1] = h.Stats[i].add(r.At, v)
				diffs[i] = append(diffs[i], v)
			}
		}
		for _, o := range r.Data {
			if o.State == "idle" || o.State == "off" {
				continue
			}
			rec := []string{local(r.At), o.Source, o.State, strconv.FormatInt(o.MS, 10), o.AsOf}
			for _, v := range o.Values {
				rec = append(rec, v.Rate, v.Stamp, v.End)
			}
			if o.Source == "wise" {
				rec = append(rec, fields...)
			} else {
				rec = append(rec, make([]string, 10)...)
			}
			w.Write(rec)
		}
	}
	if err = rows.Err(); err != nil {
		return err
	}
	for k, t := range ms {
		sort.Slice(t, func(i, j int) bool { return t[i] < t[j] })
		st[k].P95 = t[quantile(len(t), .95)]
	}
	for i, x := range diffs {
		n := len(x)
		if n == 0 {
			continue
		}
		sort.Float64s(x)
		h.Stats[i].Median = (x[(n-1)/2] + x[n/2]) / 2
		h.Stats[i].P95 = x[quantile(n, .95)]
	}
	w.Flush()
	if e := w.Error(); e != nil {
		return e
	}
	shot.CSV = buf.Bytes()
	shot.JSON, err = json.Marshal(h)
	if err == nil {
		s.report.Store(&shot)
	}
	return err
}
func (s *store) monitorHeaders(w http.ResponseWriter) {
	h := w.Header()
	h.Set("Cache-Control", "no-store")
	h.Set("X-FX-Time", strconv.FormatInt(time.Now().Unix(), 10))
	wait := s.next.Load() - time.Now().Unix()
	if wait < 1 || s.busy.Load() {
		wait = 5
	}
	if s.offline {
		wait = 0
	}
	h.Set("X-Next-Seconds", strconv.FormatInt(wait, 10))
	h.Set("X-FX-Busy", strconv.FormatBool(s.busy.Load()))
}
func (s *store) monitorRoutes(r chi.Router) {
	r.Get("/api/monitor", func(w http.ResponseWriter, r *http.Request) {
		s.monitorHeaders(w)
		w.Header().Set("Content-Type", "application/json")
		w.Write(s.report.Load().(*snapshot).JSON)
	})
	r.Get("/api/monitor.csv", func(w http.ResponseWriter, r *http.Request) {
		s.monitorHeaders(w)
		w.Header().Set("Content-Type", "text/csv; charset=utf-8")
		w.Header().Set("Content-Disposition", "attachment; filename=fxgate-7d.csv")
		w.Write(s.report.Load().(*snapshot).CSV)
	})
}

// /health is liveness. /ready checks the default HKD/CNY estimate independently.
func (s *store) ready(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Cache-Control", "no-store")
	if !s.offline {
		shot := s.report.Load().(*snapshot)
		for _, z := range shot.Summary.Sources {
			if z.Source != "wise" || z.State != "ok" {
				continue
			}
			p := z.Values[1]
			if _, ok := gap(p, p, time.Now().Unix()); ok {
				var b struct {
					Wise        map[string]string
					Clocks      map[string]stamps
					WiseChecked string
				}
				if json.Unmarshal(s.response.Load().([]byte), &b) == nil && b.WiseChecked != "" {
					// Ensure the published board contains the same rate and timestamps.
					raw, _ := json.Marshal(b.Wise)
					check := observation{Source: "wise"}
					if capture(&check, raw, b.Clocks["wise"]) == nil && check.Values[1] == p {
						w.Write([]byte("OK\n"))
						return
					}
				}
			}
		}
	}
	http.Error(w, "No fresh Wise HKD/CNY estimate", http.StatusServiceUnavailable)
}
