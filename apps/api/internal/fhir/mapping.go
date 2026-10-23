// Package fhir exposes the record as HL7 FHIR R4 (read-only): Patient,
// Encounter, Condition, Observation and MedicationRequest, for the national
// health exchange and partner systems. Mapping is pure; queries are a read
// model over the operational tables.
package fhir

import (
	"strconv"
	"strings"
	"time"
)

type R = map[string]any // a FHIR resource / element

const (
	SystemMRN       = "urn:nkwa:mrn"
	SystemGhanaCard = "http://nia.gov.gh/fhir/ghana-card"
	SystemNHIS      = "http://nhis.gov.gh/fhir/membership"
	SystemICD10     = "http://hl7.org/fhir/sid/icd-10"
	SystemLOINC     = "http://loinc.org"
	SystemUCUM      = "http://unitsofmeasure.org"
	systemObsCat    = "http://terminology.hl7.org/CodeSystem/observation-category"
	systemInterp    = "http://terminology.hl7.org/CodeSystem/v3-ObservationInterpretation"
	systemActCode   = "http://terminology.hl7.org/CodeSystem/v3-ActCode"
	systemCondCat   = "http://terminology.hl7.org/CodeSystem/condition-category"
	systemCondVer   = "http://terminology.hl7.org/CodeSystem/condition-ver-status"
	systemTiming    = "http://terminology.hl7.org/CodeSystem/v3-GTSAbbreviation"
)

func coding(system, code, display string) R {
	c := R{"system": system, "code": code}
	if display != "" {
		c["display"] = display
	}
	return c
}

func concept(system, code, display string) R {
	return R{"coding": []R{coding(system, code, display)}, "text": display}
}

func ref(kind, id string) R { return R{"reference": kind + "/" + id} }

type PatientRow struct {
	ID, MRN, Given, Other, Family, Sex, Phone, GhanaCard, NHIS string
	BirthDate                                                  time.Time
	Estimated                                                  bool
}

func Patient(p PatientRow) R {
	ids := []R{{"use": "usual", "system": SystemMRN, "value": p.MRN}}
	if p.GhanaCard != "" {
		ids = append(ids, R{"use": "official", "system": SystemGhanaCard, "value": p.GhanaCard})
	}
	if p.NHIS != "" {
		ids = append(ids, R{"use": "secondary", "system": SystemNHIS, "value": p.NHIS})
	}
	given := []string{p.Given}
	if p.Other != "" {
		given = append(given, strings.Fields(p.Other)...)
	}
	res := R{
		"resourceType": "Patient", "id": p.ID, "identifier": ids,
		"name":      []R{{"use": "official", "family": p.Family, "given": given}},
		"gender":    map[string]string{"female": "female", "male": "male"}[p.Sex],
		"birthDate": p.BirthDate.Format(time.DateOnly),
		"telecom":   []R{{"system": "phone", "value": p.Phone, "use": "mobile"}},
	}
	if res["gender"] == "" {
		res["gender"] = "other"
	}
	if p.Estimated {
		// Estimated DOBs are common for elderly patients; flag rather than hide.
		res["_birthDate"] = R{"extension": []R{{"url": "urn:nkwa:birthdate-estimated", "valueBoolean": true}}}
	}
	return res
}

type EncounterRow struct {
	ID, PatientID, Kind, Status string
	Start                       time.Time
	End                         *time.Time
}

func Encounter(e EncounterRow) R {
	class := map[string]R{
		"opd":       coding(systemActCode, "AMB", "ambulatory"),
		"ipd":       coding(systemActCode, "IMP", "inpatient encounter"),
		"emergency": coding(systemActCode, "EMER", "emergency"),
	}[e.Kind]
	status := "in-progress"
	if e.Status == "closed" {
		status = "finished"
	}
	period := R{"start": e.Start.Format(time.RFC3339)}
	if e.End != nil {
		period["end"] = e.End.Format(time.RFC3339)
	}
	return R{"resourceType": "Encounter", "id": e.ID, "status": status, "class": class,
		"subject": ref("Patient", e.PatientID), "period": period}
}

type ConditionRow struct {
	ID, PatientID, EncounterID, Code, Title string
	Primary                                 bool
	Recorded                                time.Time
}

func Condition(c ConditionRow) R {
	res := R{"resourceType": "Condition", "id": c.ID,
		"verificationStatus": concept(systemCondVer, "confirmed", "Confirmed"),
		"category":           []R{concept(systemCondCat, "encounter-diagnosis", "Encounter Diagnosis")},
		"code":               concept(SystemICD10, c.Code, c.Title),
		"subject":            ref("Patient", c.PatientID), "encounter": ref("Encounter", c.EncounterID),
		"recordedDate": c.Recorded.Format(time.RFC3339)}
	if c.Primary {
		res["extension"] = []R{{"url": "urn:nkwa:primary-diagnosis", "valueBoolean": true}}
	}
	return res
}

// Vital sign LOINC codes and UCUM units.
var vitalCodes = map[string]struct{ Code, Display, Unit, UCUM string }{
	"systolic":  {"8480-6", "Systolic blood pressure", "mmHg", "mm[Hg]"},
	"diastolic": {"8462-4", "Diastolic blood pressure", "mmHg", "mm[Hg]"},
	"pulse":     {"8867-4", "Heart rate", "/min", "/min"},
	"temp":      {"8310-5", "Body temperature", "°C", "Cel"},
	"resp":      {"9279-1", "Respiratory rate", "/min", "/min"},
	"spo2":      {"59408-5", "Oxygen saturation in Arterial blood by Pulse oximetry", "%", "%"},
	"weight":    {"29463-7", "Body weight", "kg", "kg"},
}

type VitalsRow struct {
	ID, PatientID, EncounterID                 string
	At                                         time.Time
	Systolic, Diastolic, Pulse, RespRate, SpO2 *int
	TempC, WeightKg                            *float64
}

// Vitals expands one vitals row into FHIR Observations (blood pressure as a
// panel with two components, the rest one Observation each).
func Vitals(v VitalsRow) []R {
	base := func(suffix string, code R) R {
		return R{"resourceType": "Observation", "id": v.ID + "-" + suffix, "status": "final",
			"category": []R{concept(systemObsCat, "vital-signs", "Vital Signs")}, "code": code,
			"subject": ref("Patient", v.PatientID), "encounter": ref("Encounter", v.EncounterID),
			"effectiveDateTime": v.At.Format(time.RFC3339)}
	}
	qty := func(key string, val float64) R {
		c := vitalCodes[key]
		return R{"value": val, "unit": c.Unit, "system": SystemUCUM, "code": c.UCUM}
	}
	var out []R
	if v.Systolic != nil && v.Diastolic != nil {
		o := base("bp", concept(SystemLOINC, "85354-9", "Blood pressure panel"))
		o["component"] = []R{
			{"code": concept(SystemLOINC, vitalCodes["systolic"].Code, vitalCodes["systolic"].Display), "valueQuantity": qty("systolic", float64(*v.Systolic))},
			{"code": concept(SystemLOINC, vitalCodes["diastolic"].Code, vitalCodes["diastolic"].Display), "valueQuantity": qty("diastolic", float64(*v.Diastolic))},
		}
		out = append(out, o)
	}
	add := func(key string, val *float64) {
		if val == nil {
			return
		}
		c := vitalCodes[key]
		o := base(key, concept(SystemLOINC, c.Code, c.Display))
		o["valueQuantity"] = qty(key, *val)
		out = append(out, o)
	}
	f := func(i *int) *float64 {
		if i == nil {
			return nil
		}
		x := float64(*i)
		return &x
	}
	add("pulse", f(v.Pulse))
	add("temp", v.TempC)
	add("resp", f(v.RespRate))
	add("spo2", f(v.SpO2))
	add("weight", v.WeightKg)
	return out
}

type LabRow struct {
	ID, PatientID, EncounterID, LOINC, Name, Unit, Value, Flag string
	Numeric                                                    bool
	At                                                         time.Time
	RefLow, RefHigh                                            *float64
}

var interpretation = map[string][2]string{
	"normal": {"N", "Normal"}, "low": {"L", "Low"}, "high": {"H", "High"},
	"critical_low": {"LL", "Critical low"}, "critical_high": {"HH", "Critical high"}, "abnormal": {"A", "Abnormal"},
}

func Lab(l LabRow) R {
	o := R{"resourceType": "Observation", "id": l.ID, "status": "final",
		"category": []R{concept(systemObsCat, "laboratory", "Laboratory")},
		"code":     concept(SystemLOINC, l.LOINC, l.Name),
		"subject":  ref("Patient", l.PatientID), "encounter": ref("Encounter", l.EncounterID),
		"effectiveDateTime": l.At.Format(time.RFC3339)}
	if n, err := strconv.ParseFloat(l.Value, 64); l.Numeric && err == nil {
		o["valueQuantity"] = R{"value": n, "unit": l.Unit}
	} else {
		o["valueString"] = l.Value
	}
	if i, ok := interpretation[l.Flag]; ok {
		o["interpretation"] = []R{concept(systemInterp, i[0], i[1])}
	}
	if l.RefLow != nil && l.RefHigh != nil {
		o["referenceRange"] = []R{{"low": R{"value": *l.RefLow, "unit": l.Unit}, "high": R{"value": *l.RefHigh, "unit": l.Unit}}}
	}
	return o
}

type MedicationRow struct {
	ID, PatientID, EncounterID, Drug, Status, Instructions, Frequency string
	Quantity, DurationDays                                            int
	Authored                                                          time.Time
}

func MedicationRequest(m MedicationRow) R {
	status := map[string]string{"ordered": "active", "in_progress": "active", "completed": "completed", "cancelled": "cancelled"}[m.Status]
	dosage := R{"text": strings.TrimSpace(strings.Join([]string{m.Instructions, m.Frequency}, " "))}
	if code, ok := map[string]string{"od": "QD", "bd": "BID", "tds": "TID", "qds": "QID"}[m.Frequency]; ok {
		timing := R{"code": concept(systemTiming, code, strings.ToUpper(m.Frequency))}
		if m.DurationDays > 0 {
			timing["repeat"] = R{"boundsDuration": R{"value": m.DurationDays, "unit": "d", "system": SystemUCUM, "code": "d"}}
		}
		dosage["timing"] = timing
	}
	if m.Frequency == "prn" {
		dosage["asNeededBoolean"] = true
	}
	return R{"resourceType": "MedicationRequest", "id": m.ID, "status": status, "intent": "order",
		"medicationCodeableConcept": R{"text": m.Drug},
		"subject":                   ref("Patient", m.PatientID), "encounter": ref("Encounter", m.EncounterID),
		"authoredOn": m.Authored.Format(time.RFC3339), "dosageInstruction": []R{dosage},
		"dispenseRequest": R{"quantity": R{"value": m.Quantity}}}
}

// Bundle wraps resources as a searchset.
func Bundle(base string, rs []R) R {
	entries := make([]R, len(rs))
	for i, r := range rs {
		entries[i] = R{"fullUrl": base + "/" + r["resourceType"].(string) + "/" + r["id"].(string), "resource": r,
			"search": R{"mode": "match"}}
	}
	return R{"resourceType": "Bundle", "type": "searchset", "total": len(rs), "entry": entries}
}

func OperationOutcome(code, msg string) R {
	return R{"resourceType": "OperationOutcome", "issue": []R{{"severity": "error", "code": code, "diagnostics": msg}}}
}
