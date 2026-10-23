package billing

import (
	"crypto/hmac"
	"crypto/sha512"
	"encoding/hex"
	"errors"
	"testing"
)

func pp(v Pesewas) *Pesewas { return &v }

func TestPriceFor(t *testing.T) {
	covered := Price{Cash: 8000, NHIS: pp(4500)}
	notCovered := Price{Cash: 4000}
	cases := []struct {
		price     Price
		payer     Payer
		wantUnit  Pesewas
		wantPayer Payer
	}{
		{covered, PayerNHIS, 4500, PayerNHIS},
		{covered, PayerCash, 8000, PayerCash},
		{notCovered, PayerNHIS, 4000, PayerCash}, // NHIS patient pays cash for uncovered items
	}
	for _, c := range cases {
		if u, p := PriceFor(c.price, c.payer); u != c.wantUnit || p != c.wantPayer {
			t.Errorf("PriceFor(%+v, %s) = %d %s; want %d %s", c.price, c.payer, u, p, c.wantUnit, c.wantPayer)
		}
	}
}

func TestBillTotals(t *testing.T) {
	b := Bill{
		Charges:  []Charge{{Amount: 4500, Payer: PayerNHIS}, {Amount: 4000, Payer: PayerCash}, {Amount: 600, Payer: PayerCash}},
		Payments: []Payment{{Amount: 1000, Status: PaymentSucceeded}, {Amount: 9999, Status: PaymentFailed}},
	}
	if b.NHISTotal() != 4500 || b.PatientTotal() != 4600 || b.Paid() != 1000 || b.Balance() != 3600 {
		t.Fatalf("nhis %d patient %d paid %d balance %d", b.NHISTotal(), b.PatientTotal(), b.Paid(), b.Balance())
	}
	if err := b.ValidatePayment(3601); !errors.Is(err, ErrInvalid) {
		t.Error("overpayment must be rejected")
	}
	if err := b.ValidatePayment(3600); err != nil {
		t.Errorf("exact balance must be accepted: %v", err)
	}
	if Pesewas(4605).String() != "GH₵46.05" {
		t.Errorf("format = %s", Pesewas(4605))
	}
}

func TestPaystackSignature(t *testing.T) {
	body := []byte(`{"event":"charge.success"}`)
	mac := hmac.New(sha512.New, []byte("sk_test_x"))
	mac.Write(body)
	good := hex.EncodeToString(mac.Sum(nil))
	if !VerifyPaystackSignature("sk_test_x", body, good) {
		t.Fatal("correct signature rejected")
	}
	if VerifyPaystackSignature("sk_test_other", body, good) {
		t.Fatal("signature from another secret accepted")
	}
	if VerifyPaystackSignature("sk_test_x", []byte(`{"event":"charge.failed"}`), good) {
		t.Fatal("tampered body accepted")
	}
}
