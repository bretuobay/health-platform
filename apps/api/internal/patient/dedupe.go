package patient

import (
	"sort"
	"strings"
	"unicode"

	"golang.org/x/text/runes"
	"golang.org/x/text/transform"
	"golang.org/x/text/unicode/norm"
)

// MatchStrength ranks how likely a candidate is the same person.
type MatchStrength string

const (
	MatchDefinite MatchStrength = "definite" // national identifier match: block creation
	MatchProbable MatchStrength = "probable" // warn; registrar must confirm "new patient"
	MatchPossible MatchStrength = "possible" // show in list only
)

type Match struct {
	Patient  Patient
	Score    float64
	Strength MatchStrength
	Reasons  []string
}

// ScoreMatch is the pure duplicate-detection rule. Ghanaian naming makes
// exact-name matching useless: day names (Kwame/Kwabena…), order swaps
// ("Mensah Ama" vs "Ama Mensah") and spelling drift (Owusu/Owusuh) are common,
// so names are compared as sorted, accent-folded token sets with Jaro-Winkler.
func ScoreMatch(r Registration, c Patient) (Match, bool) {
	m := Match{Patient: c}
	add := func(score float64, why string) {
		if score > m.Score {
			m.Score = score
		}
		m.Reasons = append(m.Reasons, why)
	}
	if r.GhanaCard != "" && r.GhanaCard == c.GhanaCard {
		add(1.0, "same Ghana Card")
	}
	if r.NHIS != "" && r.NHIS == c.NHIS {
		add(0.97, "same NHIS number")
	}
	name := nameSimilarity(r.GivenName+" "+r.OtherNames+" "+r.FamilyName, c.FullName())
	sameDOB := r.BirthDate.Date.Equal(c.BirthDate.Date)
	closeDOB := sameDOB || ((r.BirthDate.Estimated || c.BirthDate.Estimated) &&
		abs(r.BirthDate.Date.Year()-c.BirthDate.Date.Year()) <= 2)
	if r.Phone != "" && r.Phone == c.Phone {
		switch {
		case name > 0.85:
			add(0.9, "same phone and similar name")
		default:
			add(0.4, "same phone (family member?)") // shared family phones are the norm
		}
	}
	if name > 0.92 && sameDOB {
		add(0.88, "similar name and same birth date")
	} else if name > 0.88 && closeDOB {
		add(0.7, "similar name and close birth year")
	}
	switch {
	case m.Score >= 0.97:
		m.Strength = MatchDefinite
	case m.Score >= 0.85:
		m.Strength = MatchProbable
	case m.Score >= 0.6:
		m.Strength = MatchPossible
	default:
		return Match{}, false
	}
	return m, true
}

// RankMatches scores candidates and returns those that match, strongest first.
func RankMatches(r Registration, candidates []Patient) []Match {
	out := make([]Match, 0, len(candidates))
	for _, c := range candidates {
		if m, ok := ScoreMatch(r, c); ok {
			out = append(out, m)
		}
	}
	sort.SliceStable(out, func(i, j int) bool { return out[i].Score > out[j].Score })
	return out
}

func nameSimilarity(a, b string) float64 {
	return jaroWinkler(canonicalName(a), canonicalName(b))
}

var foldAccents = transform.Chain(norm.NFD, runes.Remove(runes.In(unicode.Mn)), norm.NFC)

// canonicalName lowercases, strips accents/punctuation (Ɔ→ɔ stays, é→e) and
// sorts tokens so order does not matter.
func canonicalName(s string) string {
	s, _, _ = transform.String(foldAccents, strings.ToLower(s))
	toks := strings.FieldsFunc(s, func(r rune) bool { return !unicode.IsLetter(r) })
	sort.Strings(toks)
	return strings.Join(toks, " ")
}

func jaroWinkler(a, b string) float64 {
	ra, rb := []rune(a), []rune(b)
	if len(ra) == 0 || len(rb) == 0 {
		return 0
	}
	window := max(len(ra), len(rb))/2 - 1
	window = max(window, 0)
	ma, mb := make([]bool, len(ra)), make([]bool, len(rb))
	matches := 0
	for i := range ra {
		for j := max(0, i-window); j < min(len(rb), i+window+1); j++ {
			if !mb[j] && ra[i] == rb[j] {
				ma[i], mb[j] = true, true
				matches++
				break
			}
		}
	}
	if matches == 0 {
		return 0
	}
	t, k := 0, 0
	for i := range ra {
		if !ma[i] {
			continue
		}
		for !mb[k] {
			k++
		}
		if ra[i] != rb[k] {
			t++
		}
		k++
	}
	m := float64(matches)
	jaro := (m/float64(len(ra)) + m/float64(len(rb)) + (m-float64(t)/2)/m) / 3
	prefix := 0
	for i := 0; i < min(4, len(ra), len(rb)) && ra[i] == rb[i]; i++ {
		prefix++
	}
	return jaro + float64(prefix)*0.1*(1-jaro)
}

func abs(x int) int {
	if x < 0 {
		return -x
	}
	return x
}
