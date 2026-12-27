package main

import (
	"database/sql"
	"embed"
	"encoding/json"
	"flag"
	"fmt"
	"github.com/go-chi/chi/v5"
	"github.com/shopspring/decimal"
	"io"
	"io/fs"
	"log"
	_ "modernc.org/sqlite"
	"net/http"
	"os"
	"path/filepath"
	"regexp"
	"strings"
	"sync"
	"sync/atomic"
	"time"
)

//go:embed web/dist
var assets embed.FS

//go:embed rates.json
var latest []byte

//go:embed history.json
var history []byte

const endpoint = "https://api.frankfurter.dev/v2/rates?base=USD"
const bocURL = "https://www.bochk.com/whk/rates/exchangeRatesHKD/exchangeRatesHKD-input.action?lang=cn"

type Point struct {
	Date, Quote, Base string
	Rate              decimal.Decimal
}

//go:embed bank.json
var bankSeed string

type Board struct {
	States       map[string]string
	BanksOff     bool
	Fed          table
	FedChecked   string
	Clocks       map[string]stamps
	History      map[string]map[string]map[string][2]string
	WiseHistory  map[string]map[string]string
	Wise         map[string]string
	WiseAsOf     string
	WiseChecked  string
	BoCCA        table
	BoCCAChecked string
	RBAHistory   map[string]map[string]string
	RBA          map[string]string
	RBAAsOf      string
	RBAChecked   string
	TDHistory    map[string]map[string]string
	TD           map[string]string
	TDAsOf       string
	TDChecked    string
	TDEnabled    bool
	TDUsed       int
	TDCap        int
	CFETSHistory map[string]map[string]string
	CFETS        map[string]string
	CFETSAsOf    string
	CFETSChecked string
	CMBTT        map[string][2]string
	CMBAsOf      string
	CMBChecked   string
	HSBCTT       map[string][2]string
	HSBCAsOf     string
	HSBCChecked  string
	HKChecked    string
	CNChecked    string
	ECB          table
	ECBChecked   string
	CNTT         map[string][2]string
	CNAsOf       string
	Daily        map[string]map[string]string
	TT           map[string][2]string
	AsOf         string
	Checked      string
}
type store struct {
	db        *sql.DB
	response  atomic.Value
	refreshMu sync.Mutex
	next      atomic.Int64
	busy      atomic.Bool
	offline   bool
	report    atomic.Value
}

var shanghai = time.FixedZone("HKT", 8*3600)

func openStore(path string) (*store, error) {
	db, err := sql.Open("sqlite", path)
	if err != nil {
		return nil, err
	}
	db.SetMaxOpenConns(1)
	_, err = db.Exec("PRAGMA journal_mode=WAL; PRAGMA busy_timeout=3000; CREATE TABLE IF NOT EXISTS rates(d TEXT,c TEXT,v TEXT,PRIMARY KEY(d,c)); CREATE TABLE IF NOT EXISTS meta(k TEXT PRIMARY KEY,v TEXT); INSERT OR IGNORE INTO meta VALUES('asof','2026-12-26 18:02:58');")
	if err != nil {
		return nil, err
	}
	s := &store{db: db}
	if err = s.initFeeds(); err != nil {
		db.Close()
		return nil, err
	}
	var n int
	if err = db.QueryRow("SELECT count(*) FROM rates").Scan(&n); err != nil {
		return nil, err
	}
	if n == 0 {
		for _, seed := range [][]byte{history, latest} {
			if err = s.save(seed, false); err != nil {
				return nil, err
			}
		}
	}
	if err = s.initMonitor(); err != nil {
		db.Close()
		return nil, err
	}
	return s, s.publish()
}

var code = regexp.MustCompile("^[A-Z]{3,5}$")

func (s *store) save(b []byte, live bool) error {
	var pts []Point
	if err := json.Unmarshal(b, &pts); err != nil {
		return err
	}
	seen := map[string]bool{}
	tx, err := s.db.Begin()
	if err != nil {
		return err
	}
	defer tx.Rollback()
	stmt, err := tx.Prepare("INSERT OR REPLACE INTO rates VALUES(?,?,?)")
	if err != nil {
		return err
	}
	defer stmt.Close()
	for _, p := range pts {
		d, err := time.Parse(time.DateOnly, p.Date)
		if err != nil || p.Base != "USD" || !code.MatchString(p.Quote) || !p.Rate.IsPositive() || d.Format(time.DateOnly) > today() {
			continue
		}
		if p.Quote == "USD" {
			continue
		}
		if _, err = stmt.Exec(p.Date, p.Quote, p.Rate.String()); err != nil {
			return err
		}
		seen[p.Quote] = true
	}
	if len(seen) < 5 || (!seen["HKD"] || !seen["CNY"]) && len(seen) < 30 {
		return fmt.Errorf("incomplete rate feed")
	}
	if live {
		if _, err = tx.Exec("INSERT OR REPLACE INTO meta VALUES('checked',?)", time.Now().In(shanghai).Format(time.DateTime)); err != nil {
			return err
		}
		if _, err = tx.Exec("DELETE FROM rates WHERE d < date('now','-105 days') AND d < (SELECT MAX(x.d) FROM rates x WHERE rates.c=x.c)"); err != nil {
			return err
		}
	}
	return tx.Commit()
}
func (s *store) publish() error {
	b := Board{Daily: table{}, States: map[string]string{}, BanksOff: os.Getenv("FX_BANK") == "off"}
	for _, z := range s.report.Load().(*snapshot).Summary.Sources {
		b.States[z.Source] = z.State
	}
	if err := s.extendMonitor(&b); err != nil {
		return err
	}
	if err := s.extend(&b); err != nil {
		return err
	}
	meta := map[string]string{}
	rows, err := s.db.Query("SELECT k,v FROM meta")
	if err != nil {
		return err
	}
	for rows.Next() {
		var k, v string
		if err := rows.Scan(&k, &v); err != nil {
			rows.Close()
			return err
		}
		meta[k] = v
	}
	rows.Close()
	raw := meta["tt"]
	if raw == "" {
		raw = bankSeed
		meta["asof"] = "2026-12-26 18:02:58"
	}
	if err := json.Unmarshal([]byte(raw), &b.TT); err != nil {
		return err
	}
	b.AsOf = meta["asof"]
	b.HKChecked = meta["hkchecked"]
	b.Checked = meta["checked"]
	rows, err = s.db.Query("SELECT d,c,v FROM rates WHERE d<=?", today())
	if err != nil {
		return err
	}
	defer rows.Close()
	for rows.Next() {
		var d, c, v string
		if err := rows.Scan(&d, &c, &v); err != nil {
			return err
		}
		if b.Daily[d] == nil {
			b.Daily[d] = map[string]string{"USD": "1"}
		}
		b.Daily[d][c] = v
	}
	if err := rows.Err(); err != nil {
		return err
	}
	data, err := json.Marshal(b)
	if err == nil {
		s.response.Store(data)
	}
	return err
}
func download(url string) ([]byte, error) {
	client := http.Client{Timeout: 22 * time.Second}
	res, err := client.Get(url)
	if err != nil {
		return nil, err
	}
	defer res.Body.Close()
	if res.StatusCode != 200 {
		return nil, fmt.Errorf("HTTP %d", res.StatusCode)
	}
	return io.ReadAll(io.LimitReader(res.Body, 8<<20))
}

var bocRow = regexp.MustCompile("<td>\\s*([^<\\s]+)\\s*</td>\\s*<td>\\s*([0-9.]+)\\s*</td>\\s*<td>\\s*([0-9.]+)\\s*</td>")
var bocTime = regexp.MustCompile("香港时间[：:]\\s*([0-9/]+ [0-9:]+)")
var labels = map[string]string{"人民币(在岸)": "CNY", "人民币(离岸)": "CNH", "人民币（在岸）": "CNY", "人民币（离岸）": "CNH", "美元": "USD", "英镑": "GBP", "日圆": "JPY", "澳元": "AUD", "纽元": "NZD", "加元": "CAD", "欧罗": "EUR", "瑞士法郎": "CHF", "丹麦克郎": "DKK", "挪威克郎": "NOK", "瑞典克郎": "SEK", "新加坡元": "SGD", "泰国铢": "THB", "文莱元": "BND", "南非兰特": "ZAR"}

func parseBank(html string) (string, string, error) {
	t := bocTime.FindStringSubmatch(html)
	if len(t) != 2 {
		return "", "", fmt.Errorf("missing BOCHK date")
	}
	d, err := time.ParseInLocation("2006/01/02 15:04:05", t[1], shanghai)
	if err != nil || d.After(time.Now().Add(10*time.Minute)) {
		return "", "", fmt.Errorf("invalid BOCHK date")
	}
	table := map[string][2]string{"HKD": {"1", "1"}}
	for _, m := range bocRow.FindAllStringSubmatch(html, -1) {
		c, ok := labels[m[1]]
		if !ok {
			continue
		}
		bid, e := decimal.NewFromString(m[2])
		ask, f := decimal.NewFromString(m[3])
		if e != nil || f != nil || !bid.IsPositive() || ask.LessThan(bid) || ask.GreaterThan(bid.Mul(decimal.NewFromInt(2))) {
			return "", "", fmt.Errorf("invalid BOCHK spread: %s", c)
		}
		table[c] = [2]string{m[2], m[3]}
	}
	if table["CNY"][0] == "" || table["CNH"][0] == "" || table["USD"][0] == "" {
		return "", "", fmt.Errorf("incomplete BOCHK table")
	}
	data, err := json.Marshal(table)
	return string(data), d.Format(time.DateTime), err
}
func (s *store) saveBank(html string) error {
	quotes, when, err := parseBank(html)
	if err != nil {
		return err
	}
	tx, err := s.db.Begin()
	if err != nil {
		return err
	}
	defer tx.Rollback()
	r, err := tx.Exec("UPDATE meta SET v=? WHERE k='asof' AND v<=?", when, when)
	if err != nil {
		return err
	}
	n, err := r.RowsAffected()
	if err != nil || n == 0 {
		return err
	}
	if _, err = tx.Exec("INSERT OR REPLACE INTO meta VALUES('tt',?)", quotes); err != nil {
		return err
	}
	return tx.Commit()
}
func (s *store) routes() http.Handler {
	router := chi.NewRouter()
	router.Get("/api/board", func(w http.ResponseWriter, r *http.Request) {
		s.monitorHeaders(w)
		w.Header().Set("Content-Type", "application/json")
		w.Header().Set("Cache-Control", "no-store")
		w.Write(s.response.Load().([]byte))
	})
	s.monitorRoutes(router)
	router.Get("/ready", s.ready)
	router.Get("/health", func(w http.ResponseWriter, r *http.Request) { fmt.Fprintln(w, "FXGate OK") })
	dir, _ := fs.Sub(assets, "web/dist")
	files := http.FileServer(http.FS(dir))
	router.HandleFunc("/*", func(w http.ResponseWriter, r *http.Request) {
		if strings.HasPrefix(r.URL.Path, "/assets/") {
			w.Header().Set("Cache-Control", "public, max-age=31536000, immutable")
		} else {
			w.Header().Set("Cache-Control", "no-store, must-revalidate")
		}
		files.ServeHTTP(w, r)
	})
	return router
}
func main() {
	loadLocalEnv()
	addr := flag.String("listen", "127.0.0.1:7816", "HTTP listen address")
	path := flag.String("db", "data/fxgate.db", "SQLite path")
	offline := flag.Bool("offline", false, "Skip network updates")
	once := flag.Bool("refresh", false, "Update data once and exit")
	flag.Parse()
	if err := os.MkdirAll(filepath.Dir(*path), 0700); err != nil {
		log.Fatal(err)
	}
	s, err := openStore(*path)
	if err != nil {
		log.Fatal(err)
	}
	defer s.db.Close()
	s.offline = *offline
	if *once {
		if !s.offline {
			s.collect()
		}
		return
	}
	if !s.offline {
		go s.schedule()
	}
	log.Println("FXGate  http://" + *addr)
	srv := http.Server{Addr: *addr, Handler: s.routes(), ReadHeaderTimeout: 6 * time.Second, IdleTimeout: 60 * time.Second, WriteTimeout: 30 * time.Second, BaseContext: nil}
	if err = srv.ListenAndServe(); err != nil && err != http.ErrServerClosed {
		log.Fatal(err)
	}

}
