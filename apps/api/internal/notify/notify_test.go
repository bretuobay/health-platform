package notify

import (
	"strings"
	"testing"
	"unicode/utf8"
)

func TestWording(t *testing.T) {
	got := TokenIssuedText("Asafo Hospital Group", "A-003", "OPD-GEN", 3, 22)
	want := "Asafo Hospital Group: Your number is A-003 for General OPD. 2 ahead of you, about 22 min. We will text you when it is your turn."
	if got != want {
		t.Errorf("issued:\n got %q\nwant %q", got, want)
	}
	if got := TokenIssuedText("H", "A-001", "ANC", 1, 10); strings.Contains(got, "ahead") {
		t.Errorf("first in line should not mention people ahead: %q", got)
	}
	if got := TokenCalledText("H", "A-003", "Room 2"); got != "H: A-003, it is your turn. Please go to Room 2 now." {
		t.Errorf("called: %q", got)
	}
	if got := ReceiptText("H", 24460, "momo", "NKW-1"); got != "H: Payment of GHS 244.60 received (MoMo, ref NKW-1). Thank you, get well soon." {
		t.Errorf("receipt: %q", got)
	}
}

func TestSMSFitsOneSegment(t *testing.T) {
	long := strings.Repeat("Very Long Teaching Hospital Name ", 6)
	for _, s := range []string{
		TokenIssuedText(long, "A-003", "OPD-GEN", 40, 200),
		TokenCalledText(long, "A-003", "Room 12"),
		ReceiptText(long, 1234567, "momo", "NKW-0123456789abcdef"),
		ResultsReadyText(long, "Full blood count"),
		CriticalText("Abenaaaaaaaaaaaaaaa M.", "NKW-2026-000001", "Haemoglobin", "5.8", "g/dL"),
	} {
		if n := utf8.RuneCountInString(s); n > maxSMS {
			t.Errorf("%d chars > %d: %q", n, maxSMS, s)
		}
		if strings.Contains(s, "₵") {
			t.Errorf("₵ forces UCS-2 encoding (70-char segments): %q", s)
		}
	}
}
