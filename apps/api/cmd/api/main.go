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

	"github.com/go-chi/chi/v5"
	"github.com/go-chi/chi/v5/middleware"
	"github.com/go-chi/cors"

	"github.com/bretuobay/nkwa-health-platform/apps/api/internal/patient"
	"github.com/bretuobay/nkwa-health-platform/apps/api/internal/platform/auth"
	"github.com/bretuobay/nkwa-health-platform/apps/api/internal/platform/db"
	"github.com/bretuobay/nkwa-health-platform/apps/api/internal/queue"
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

	patients := patient.NewService(patient.PostgresUoW{Pool: pool}, time.Now)
	queues := queue.NewService(queue.PostgresUoW{Pool: pool}, time.Now, accra)

	r := chi.NewRouter()
	r.Use(middleware.RequestID, middleware.RealIP, middleware.Recoverer)
	r.Use(cors.Handler(cors.Options{AllowedOrigins: []string{env("CORS_ORIGIN", "*")},
		AllowedHeaders: []string{"Authorization", "Content-Type"}, AllowedMethods: []string{"GET", "POST", "PATCH"}}))
	r.Get("/healthz", func(w http.ResponseWriter, _ *http.Request) { w.WriteHeader(http.StatusNoContent) })
	r.Route("/v1", func(r chi.Router) {
		r.Use(auth.Middleware(verifier, staff.Directory{Pool: pool}))
		r.Route("/patients", patient.Routes(patients))
		r.Route("/queue", queue.Routes(queues, listener))
	})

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
