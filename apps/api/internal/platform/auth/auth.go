// Package auth verifies bearer tokens and resolves them to a tenant.Principal.
// The identity provider (Neon Auth today, eco accounts later) only proves who
// the user is; staff permissions are owned by Nkwa and resolved via StaffDirectory.
package auth

import (
	"context"
	"errors"
	"fmt"
	"net/http"
	"strings"
	"time"

	"github.com/MicahParks/keyfunc/v3"
	"github.com/golang-jwt/jwt/v5"

	"github.com/bretuobay/nkwa-health-platform/apps/api/internal/platform/httpx"
	"github.com/bretuobay/nkwa-health-platform/apps/api/internal/platform/tenant"
)

// Identity is what the IdP vouches for.
type Identity struct {
	Subject  string
	MFA      bool      // authenticated with two factors (amr contains otp/totp/webauthn/hwk/mfa)
	AuthTime time.Time // when the user last authenticated
}

// mfaMethods are RFC 8176 "amr" values that represent a second factor.
var mfaMethods = map[string]bool{"mfa": true, "otp": true, "totp": true, "webauthn": true, "hwk": true, "swk": true, "fpt": true}

type Verifier interface {
	Verify(ctx context.Context, token string) (Identity, error)
}

// StaffDirectory maps an IdP subject to a staff member's tenant and permissions.
type StaffDirectory interface {
	Resolve(ctx context.Context, subject string) (tenant.Principal, error)
}

var ErrUnauthenticated = errors.New("auth: unauthenticated")

// JWKSVerifier validates RS/ES/EdDSA JWTs against a remote JWKS (Neon Auth, eco accounts).
type JWKSVerifier struct {
	kf       keyfunc.Keyfunc
	issuer   string
	audience string
}

func NewJWKSVerifier(ctx context.Context, jwksURL, issuer, audience string) (*JWKSVerifier, error) {
	kf, err := keyfunc.NewDefaultCtx(ctx, []string{jwksURL})
	if err != nil {
		return nil, fmt.Errorf("auth: load jwks: %w", err)
	}
	return &JWKSVerifier{kf: kf, issuer: issuer, audience: audience}, nil
}

func (v *JWKSVerifier) Verify(_ context.Context, raw string) (Identity, error) {
	opts := []jwt.ParserOption{jwt.WithIssuer(v.issuer), jwt.WithExpirationRequired()}
	if v.audience != "" {
		opts = append(opts, jwt.WithAudience(v.audience))
	}
	tok, err := jwt.Parse(raw, v.kf.Keyfunc, opts...)
	if err != nil || !tok.Valid {
		return Identity{}, ErrUnauthenticated
	}
	sub, err := tok.Claims.GetSubject()
	if err != nil || sub == "" {
		return Identity{}, ErrUnauthenticated
	}
	id := Identity{Subject: sub}
	if claims, ok := tok.Claims.(jwt.MapClaims); ok {
		if amr, ok := claims["amr"].([]any); ok {
			for _, m := range amr {
				if s, ok := m.(string); ok && mfaMethods[s] {
					id.MFA = true
				}
			}
		}
		if at, ok := claims["auth_time"].(float64); ok {
			id.AuthTime = time.Unix(int64(at), 0)
		} else if iat, err := claims.GetIssuedAt(); err == nil && iat != nil {
			id.AuthTime = iat.Time
		}
	}
	return id, nil
}

// RequireMFA, when true, rejects staff sessions without a second factor
// (PRD: MFA for all staff). Set from AUTH_REQUIRE_MFA.
var RequireMFA = false

// Middleware authenticates the request and stores the Principal in context.
func Middleware(v Verifier, dir StaffDirectory) func(http.Handler) http.Handler {
	return func(next http.Handler) http.Handler {
		return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
			raw, ok := strings.CutPrefix(r.Header.Get("Authorization"), "Bearer ")
			if !ok {
				httpx.Error(w, http.StatusUnauthorized, "missing bearer token")
				return
			}
			id, err := v.Verify(r.Context(), raw)
			if err != nil {
				httpx.Error(w, http.StatusUnauthorized, "invalid token")
				return
			}
			if RequireMFA && !id.MFA {
				w.Header().Set("WWW-Authenticate", `Bearer error="insufficient_user_authentication", error_description="two-factor sign-in required"`)
				httpx.Error(w, http.StatusUnauthorized, "two-factor sign-in required")
				return
			}
			p, err := dir.Resolve(r.Context(), id.Subject)
			if err != nil {
				httpx.Error(w, http.StatusForbidden, "not a staff member of any facility")
				return
			}
			p.MFA, p.AuthTime = id.MFA, id.AuthTime
			next.ServeHTTP(w, r.WithContext(tenant.With(r.Context(), p)))
		})
	}
}

// Require rejects principals lacking perm.
func Require(perm tenant.Permission) func(http.Handler) http.Handler {
	return func(next http.Handler) http.Handler {
		return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
			p, err := tenant.From(r.Context())
			if err != nil || !p.Can(perm) {
				httpx.Error(w, http.StatusForbidden, "missing permission "+string(perm))
				return
			}
			next.ServeHTTP(w, r)
		})
	}
}

// RequireRecentMFA guards sensitive actions (exports, break-the-glass): the
// user must have authenticated with two factors within maxAge. Clients react
// to 401 + insufficient_user_authentication by prompting a re-authentication.
func RequireRecentMFA(maxAge time.Duration) func(http.Handler) http.Handler {
	return func(next http.Handler) http.Handler {
		return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
			p, err := tenant.From(r.Context())
			if err != nil || !p.MFA || time.Since(p.AuthTime) > maxAge {
				w.Header().Set("WWW-Authenticate", `Bearer error="insufficient_user_authentication", max_age="`+
					fmt.Sprint(int(maxAge.Seconds()))+`"`)
				httpx.Error(w, http.StatusUnauthorized, "please confirm it's you: sign in again with your second factor")
				return
			}
			next.ServeHTTP(w, r)
		})
	}
}
