// Command api is the Nkwa Health modular-monolith HTTP server (Cloud Run).
package main

import (
	"context"
	"errors"
	"log/slog"
	"net/http"
	"os"
	"os/signal"
	"syscall"
	"time"
	_ "time/tzdata" // Africa/Accra without OS tzdata (distroless image)

	"github.com/go-chi/chi/v5"
	"github.com/go-chi/chi/v5/middleware"
	"github.com/go-chi/cors"

	"github.com/bretuobay/nkwa-health-platform/apps/api/internal/access"
	"github.com/bretuobay/nkwa-health-platform/apps/api/internal/billing"
	"github.com/bretuobay/nkwa-health-platform/apps/api/internal/claims"
	"github.com/bretuobay/nkwa-health-platform/apps/api/internal/encounter"
	"github.com/bretuobay/nkwa-health-platform/apps/api/internal/fhir"
	"github.com/bretuobay/nkwa-health-platform/apps/api/internal/ipd"
	"github.com/bretuobay/nkwa-health-platform/apps/api/internal/lab"
	"github.com/bretuobay/nkwa-health-platform/apps/api/internal/notify"
	"github.com/bretuobay/nkwa-health-platform/apps/api/internal/patient"
	"github.com/bretuobay/nkwa-health-platform/apps/api/internal/pharmacy"
	"github.com/bretuobay/nkwa-health-platform/apps/api/internal/platform/auth"
	"github.com/bretuobay/nkwa-health-platform/apps/api/internal/platform/db"
	"github.com/bretuobay/nkwa-health-platform/apps/api/internal/platform/outbox"
	"github.com/bretuobay/nkwa-health-platform/apps/api/internal/platform/security"
	"github.com/bretuobay/nkwa-health-platform/apps/api/internal/portal"
	"github.com/bretuobay/nkwa-health-platform/apps/api/internal/queue"
	"github.com/bretuobay/nkwa-health-platform/apps/api/internal/reports"
	"github.com/bretuobay/nkwa-health-platform/apps/api/internal/staff"
)

func main() {
	slog.SetDefault(slog.New(slog.NewJSONHandler(os.Stdout, nil))) // Cloud Logging parses JSON
	if err := run(); err != nil {
		slog.Error("fatal", "err", err)
		os.Exit(1)
	}
}

func run() error {
	ctx, stop := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
	defer stop()

	pool, err := db.Open(ctx, mustEnv("DATABASE_URL"))
	if err != nil {
		return err
	}
	defer pool.Close()

	verifier, err := newVerifier(ctx)
	if err != nil {
		return err
	}
	accra, err := time.LoadLocation("Africa/Accra")
	if err != nil {
		return err
	}
	// LISTEN needs a session-level connection; poolers (Neon -pooler, PgBouncer) drop it.
	listenPool, err := db.Open(ctx, env("DATABASE_LISTEN_URL", os.Getenv("DATABASE_URL")))
	if err != nil {
		return err
	}
	defer listenPool.Close()
	listener := db.NewListener()
	go listener.Run(ctx, listenPool, "queue_board")

	// PRD: MFA for all staff. On by default; AUTH_REQUIRE_MFA=false only for local tooling.
	auth.RequireMFA = env("AUTH_REQUIRE_MFA", "true") == "true"
	gate := &access.Service{Pool: pool, Now: time.Now}

	patients := patient.NewService(patient.PostgresUoW{Pool: pool}, time.Now)
	queues := queue.NewService(queue.PostgresUoW{Pool: pool}, time.Now, accra)
	encounters := encounter.NewService(encounter.PostgresUoW{Pool: pool}, time.Now)
	encounters.Gate = gate.Check
	bills := &billing.Service{Pool: pool, Provider: newPaymentProvider()}
	notifier := &notify.Notifier{Sender: newSMSSender()}
	labs := &lab.Service{Pool: pool, Now: time.Now}
	pharm := &pharmacy.Service{Pool: pool, Now: time.Now}
	claimSvc := &claims.Service{Pool: pool}
	inpatient := &ipd.Service{Pool: pool, Now: time.Now, Loc: accra, Gate: gate.Check}
	bedBoard := db.NewListener()
	go bedBoard.Run(ctx, listenPool, "bed_board")
	go inpatient.RunAccrual(ctx)

	// Outbox relay: encounter.order_placed → billing charge. Woken by NOTIFY, polls as fallback.
	outboxWake := db.NewListener()
	go outboxWake.Run(ctx, listenPool, "nkwa_outbox")
	wake, _ := outboxWake.Subscribe("")
	relay := &outbox.Relay{Pool: pool, Wake: wake, Interval: 5 * time.Second, Consumers: []outbox.Consumer{
		outbox.On(encounter.EventOrderPlaced, "billing.charge", billing.HandleOrderPlaced),
		outbox.On(encounter.EventOrderPlaced, "ipd.mar", inpatient.HandleOrderPlaced),
		outbox.On(ipd.EventBedNight, "billing.bed_night", billing.HandleBedNight),
		outbox.On(encounter.EventClosed, "queue.token_done", queue.HandleEncounterClosed),
		outbox.On(encounter.EventClosed, "claims.open", claims.HandleEncounterClosed),
		outbox.On(queue.EventTokenIssued, "notify.token_issued", notifier.TokenIssued),
		outbox.On(queue.EventTokenCalled, "notify.token_called", notifier.TokenCalled),
		outbox.On(billing.EventPaymentSucceeded, "notify.receipt", notifier.PaymentSucceeded),
		outbox.On(lab.EventCritical, "notify.critical_result", notifier.CriticalResult),
		outbox.On(lab.EventVerified, "notify.results_ready", notifier.ResultsVerified),
	}}
	go relay.Run(ctx)

	r := chi.NewRouter()
	r.Use(middleware.RequestID, middleware.RealIP, middleware.Recoverer, security.Headers,
		security.NewLimiter(600, 120).Middleware) // per user/IP: 10 req/s sustained, bursts of 120
	r.Use(cors.Handler(cors.Options{AllowedOrigins: []string{env("CORS_ORIGIN", "*")},
		AllowedHeaders: []string{"Authorization", "Content-Type", "X-Nkwa-Tenant"}, AllowedMethods: []string{"GET", "POST", "PATCH"}}))
	r.Get("/healthz", func(w http.ResponseWriter, _ *http.Request) { w.WriteHeader(http.StatusNoContent) })
	r.Route("/v1", func(r chi.Router) {
		r.Use(auth.Middleware(verifier, staff.Directory{Pool: pool}))
		r.Get("/me", staff.Me(staff.Directory{Pool: pool}))
		r.Route("/patients", func(r chi.Router) {
			patient.Routes(patients)(r)
			access.PatientRoutes(gate)(r)
		})
		r.Route("/access", access.Routes(gate))
		r.Route("/queue", queue.Routes(queues, listener))
		r.Route("/encounters", encounter.Routes(encounters))
		r.Route("/reference", encounter.ReferenceRoutes(encounters))
		r.Route("/billing", billing.Routes(bills))
		r.Route("/lab", lab.Routes(labs))
		r.Route("/pharmacy", pharmacy.Routes(pharm))
		r.Route("/claims", claims.Routes(claimSvc))
		r.Route("/ipd", ipd.Routes(inpatient, bedBoard))
		r.Route("/reports", reports.Routes(&reports.Service{Pool: pool, Now: time.Now}))
	})
	// Patient portal (patient app): phone sessions, own profiles only.
	r.Route("/portal/v1", func(r chi.Router) {
		r.Use(portal.Middleware(verifier, pool))
		r.Route("/", portal.Routes(&portal.Service{Pool: pool, Billing: bills, Queue: queues, Access: gate}))
	})
	// FHIR R4 (read-only), same staff auth; every response is audited as an export.
	r.Route("/fhir", func(r chi.Router) {
		r.Use(auth.Middleware(verifier, staff.Directory{Pool: pool}), auth.RequireRecentMFA(access.StepUp))
		r.Route("/", (&fhir.Server{Pool: pool, BaseURL: env("FHIR_BASE_URL", "http://localhost:8081/fhir")}).Routes())
	})
	if secret := os.Getenv("PAYSTACK_SECRET_KEY"); secret != "" {
		r.Post("/webhooks/paystack", billing.PaystackWebhook(bills, secret))
	}
	if os.Getenv("HUBTEL_API_ID") != "" {
		r.Post("/webhooks/hubtel", billing.HubtelWebhook(bills))
	}

	srv := &http.Server{Addr: ":" + env("PORT", "8080"), Handler: r, ReadHeaderTimeout: 5 * time.Second}
	go func() {
		<-ctx.Done()
		shutdown, cancel := context.WithTimeout(context.Background(), 10*time.Second)
		defer cancel()
		_ = srv.Shutdown(shutdown)
	}()
	slog.Info("listening", "addr", srv.Addr)
	if err := srv.ListenAndServe(); !errors.Is(err, http.ErrServerClosed) {
		return err
	}
	return nil
}

func newVerifier(ctx context.Context) (auth.Verifier, error) {
	if env("AUTH_MODE", "jwks") == "dev" {
		slog.Warn("AUTH_MODE=dev: accepting dev:<subject> tokens; never use in production")
		return staff.DevVerifier{}, nil
	}
	return auth.NewJWKSVerifier(ctx, mustEnv("AUTH_JWKS_URL"), mustEnv("AUTH_ISSUER"), os.Getenv("AUTH_AUDIENCE"))
}

// newPaymentProvider picks the provider: PAYMENTS_PROVIDER=paystack|hubtel,
// defaulting to whichever has keys (Paystack first), else the sandbox.
func newPaymentProvider() billing.Provider {
	paystackKey, hubtelID := os.Getenv("PAYSTACK_SECRET_KEY"), os.Getenv("HUBTEL_API_ID")
	choice := os.Getenv("PAYMENTS_PROVIDER")
	if choice == "" && paystackKey != "" {
		choice = "paystack"
	} else if choice == "" && hubtelID != "" {
		choice = "hubtel"
	}
	switch choice {
	case "paystack":
		return &billing.Paystack{SecretKey: mustEnv("PAYSTACK_SECRET_KEY"), BaseURL: env("PAYSTACK_BASE_URL", "https://api.paystack.co")}
	case "hubtel":
		return &billing.Hubtel{APIID: mustEnv("HUBTEL_API_ID"), APIKey: mustEnv("HUBTEL_API_KEY"),
			POSSalesID: mustEnv("HUBTEL_POS_SALES_ID"), CallbackURL: mustEnv("HUBTEL_CALLBACK_URL"),
			BaseURL: env("HUBTEL_BASE_URL", "https://rmp.hubtel.com")}
	}
	slog.Warn("no payment provider keys: payments use the sandbox provider (auto-approve)")
	return billing.Sandbox{}
}

func newSMSSender() notify.Sender {
	if id := os.Getenv("HUBTEL_SMS_CLIENT_ID"); id != "" {
		return &notify.HubtelSMS{ClientID: id, ClientSecret: mustEnv("HUBTEL_SMS_CLIENT_SECRET"),
			SenderID: env("SMS_SENDER_ID", "NkwaHealth")}
	}
	slog.Warn("HUBTEL_SMS_CLIENT_ID unset: SMS are logged, not sent")
	return notify.LogSender{}
}

func env(k, def string) string {
	if v := os.Getenv(k); v != "" {
		return v
	}
	return def
}

func mustEnv(k string) string {
	v := os.Getenv(k)
	if v == "" {
		slog.Error("missing required env", "key", k)
		os.Exit(1)
	}
	return v
}
