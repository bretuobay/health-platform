// Package reports computes the PRD success metrics and statutory reports
// from operational tables (read model; no writes). Queries live here only,
// so moving them to a read replica later is a one-package change.
package reports

import (
	"fmt"
	"math"
	"sort"
	"time"
)

// Target is a PRD success metric with its goal and direction.
type Target struct {
	Key, Label, Unit string
	Value            *float64 // nil = not enough data yet
	Goal             float64
	LowerIsBetter    bool
}

func (t Target) Met() *bool {
	if t.Value == nil {
		return nil
	}
	m := *t.Value <= t.Goal
	if !t.LowerIsBetter {
		m = *t.Value >= t.Goal
	}
	return &m
}

func Ratio(num, den int) *float64 {
	if den == 0 {
		return nil
	}
	v := round1(float64(num) * 100 / float64(den))
	return &v
}

func round1(f float64) float64 { return math.Round(f*10) / 10 }

// ── DHIMS2 OPD morbidity ────────────────────────────────────────────────

// Age bands used on the GHS OPD morbidity form.
var AgeBands = []struct {
	Label  string
	Lo, Hi int // years, inclusive; Hi < 0 = open-ended
}{
	{"0-28d", 0, 0}, {"1-11m", 0, 0}, {"1-4", 1, 4}, {"5-9", 5, 9}, {"10-14", 10, 14}, {"15-17", 15, 17},
	{"18-19", 18, 19}, {"20-34", 20, 34}, {"35-49", 35, 49}, {"50-59", 50, 59}, {"60-69", 60, 69}, {"70+", 70, -1},
}

// AgeBand places a patient by age on the visit date. Neonates and infants are
// split by days, as the form does.
func AgeBand(dob, visit time.Time) string {
	days := int(visit.Sub(dob).Hours() / 24)
	if days <= 28 {
		return "0-28d"
	}
	years := visit.Year() - dob.Year()
	if visit.YearDay() < dob.YearDay() {
		years--
	}
	if years < 1 {
		return "1-11m"
	}
	for _, b := range AgeBands[2:] {
		if years >= b.Lo && (b.Hi < 0 || years <= b.Hi) {
			return b.Label
		}
	}
	return "70+"
}

type MorbidityRow struct {
	Code, Title, Band, Sex string
	Cases                  int
}

// MorbidityCSV renders one row per diagnosis with a column per band × sex.
func MorbidityCSV(facility, period string, rows []MorbidityRow) [][]string {
	header := []string{"facility", "period", "icd10", "diagnosis"}
	for _, b := range AgeBands {
		header = append(header, b.Label+" M", b.Label+" F")
	}
	header = append(header, "total")
	type key struct{ code, title string }
	counts := map[key]map[string]int{}
	var order []key
	for _, r := range rows {
		k := key{r.Code, r.Title}
		if counts[k] == nil {
			counts[k] = map[string]int{}
			order = append(order, k)
		}
		sex := "M"
		if r.Sex == "female" {
			sex = "F"
		}
		counts[k][r.Band+" "+sex] += r.Cases
	}
	sort.Slice(order, func(i, j int) bool { return order[i].code < order[j].code })
	out := [][]string{header}
	for _, k := range order {
		line := []string{facility, period, k.code, k.title}
		total := 0
		for _, b := range AgeBands {
			for _, s := range []string{"M", "F"} {
				n := counts[k][b.Label+" "+s]
				total += n
				line = append(line, fmt.Sprint(n))
			}
		}
		out = append(out, append(line, fmt.Sprint(total)))
	}
	return out
}
