package queue

import (
	"cmp"
	"context"
	"encoding/json"
	"time"

	"github.com/jackc/pgx/v5"

	"github.com/bretuobay/nkwa-health-platform/apps/api/internal/platform/outbox"
)

type Store interface {
	NextSeq(ctx context.Context, sp ServicePoint, day time.Time) (int, error)
	Insert(ctx context.Context, t Token) (Token, error)
	Get(ctx context.Context, id TokenID) (Token, error)
	Update(ctx context.Context, t Token) error
	Today(ctx context.Context, sp ServicePoint, day time.Time) ([]Token, error)
	ConsultStats(ctx context.Context, sp ServicePoint, day time.Time) (median time.Duration, clinicians int, err error)
	Notify(ctx context.Context, sp ServicePoint) error // wakes live boards
	Emit(ctx context.Context, typ string, payload any) error
}

// Events for other contexts (notifications sends the SMS).
const (
	EventTokenIssued = "queue.token_issued"
	EventTokenCalled = "queue.token_called"
)

type TokenEvent struct {
	TokenID      string       `json:"tokenId"`
	PatientID    string       `json:"patientId"`
	Number       string       `json:"number"`
	ServicePoint ServicePoint `json:"servicePoint"`
	Room         string       `json:"room,omitempty"`
	Position     int          `json:"position,omitempty"`
	ETAMinutes   int          `json:"etaMinutes,omitempty"`
}

type UnitOfWork interface {
	InTx(ctx context.Context, fn func(Store) error) error
}

type Service struct {
	uow UnitOfWork
	now func() time.Time
	loc *time.Location // facility local time decides "today" (Africa/Accra = UTC+0)
}

func NewService(uow UnitOfWork, now func() time.Time, loc *time.Location) *Service {
	return &Service{uow: uow, now: now, loc: loc}
}

func (s *Service) day() time.Time {
	n := s.now().In(s.loc)
	return time.Date(n.Year(), n.Month(), n.Day(), 0, 0, 0, 0, s.loc)
}

type IssueCmd struct {
	PatientID, PatientName string
	ServicePoint           ServicePoint
	Priority               Priority
}

func (s *Service) Issue(ctx context.Context, c IssueCmd) (Token, error) {
	var out Token
	err := s.uow.InTx(ctx, func(st Store) error {
		seq, err := st.NextSeq(ctx, c.ServicePoint, s.day())
		if err != nil {
			return err
		}
		if out, err = st.Insert(ctx, Token{Number: FormatNumber(seq), PatientID: c.PatientID,
			PatientName: c.PatientName, ServicePoint: c.ServicePoint, Priority: c.Priority,
			Status: StatusWaiting, IssuedAt: s.now()}); err != nil {
			return err
		}
		// Position/ETA for the SMS, from the same board the waiting hall sees.
		ts, err := st.Today(ctx, c.ServicePoint, s.day())
		if err != nil {
			return err
		}
		median, clinicians, err := st.ConsultStats(ctx, c.ServicePoint, s.day())
		if err != nil {
			return err
		}
		ev := TokenEvent{TokenID: string(out.ID), PatientID: out.PatientID, Number: out.Number, ServicePoint: c.ServicePoint}
		for _, e := range BuildBoard(c.ServicePoint, ts, cmp.Or(median, 10*time.Minute), clinicians).Waiting {
			if e.Token.ID == out.ID {
				ev.Position, ev.ETAMinutes = e.Position, int(e.ETA.Minutes())
			}
		}
		if err := st.Emit(ctx, EventTokenIssued, ev); err != nil {
			return err
		}
		return st.Notify(ctx, c.ServicePoint)
	})
	return out, err
}

func (s *Service) Transition(ctx context.Context, id TokenID, next Status, room string) (Token, error) {
	var out Token
	err := s.uow.InTx(ctx, func(st Store) error {
		t, err := st.Get(ctx, id)
		if err != nil {
			return err
		}
		if out, err = t.To(next, s.now()); err != nil {
			return err
		}
		if room != "" {
			out.Room = room
		}
		if err := st.Update(ctx, out); err != nil {
			return err
		}
		if next == StatusCalled {
			if err := st.Emit(ctx, EventTokenCalled, TokenEvent{TokenID: string(out.ID), PatientID: out.PatientID,
				Number: out.Number, ServicePoint: out.ServicePoint, Room: out.Room}); err != nil {
				return err
			}
		}
		return st.Notify(ctx, out.ServicePoint)
	})
	return out, err
}

func (s *Service) Board(ctx context.Context, sp ServicePoint) (Board, error) {
	var b Board
	err := s.uow.InTx(ctx, func(st Store) error {
		ts, err := st.Today(ctx, sp, s.day())
		if err != nil {
			return err
		}
		median, clinicians, err := st.ConsultStats(ctx, sp, s.day())
		if err != nil {
			return err
		}
		if median == 0 {
			median = 10 * time.Minute // cold start default
		}
		b = BuildBoard(sp, ts, median, clinicians)
		return nil
	})
	return b, err
}

// HandleEncounterClosed marks the encounter's token done. Idempotent: only an
// in-consult token moves, so redelivery is a no-op.
func HandleEncounterClosed(ctx context.Context, tx pgx.Tx, e outbox.Event) error {
	var ev struct {
		TokenID string `json:"tokenId"`
	}
	if err := json.Unmarshal(e.Payload, &ev); err != nil || ev.TokenID == "" {
		return err // no token (e.g. admitted from ER): nothing to do
	}
	_, err := tx.Exec(ctx, `update queue_tokens set status = 'done', finished_at = now()
		where id = $1 and status in ('called', 'in_consult')`, ev.TokenID)
	if err != nil {
		return err
	}
	var key string
	if err := tx.QueryRow(ctx, `select tenant_id || '/' || facility_id || '/' || service_point from queue_tokens where id = $1`,
		ev.TokenID).Scan(&key); err != nil {
		return err
	}
	_, err = tx.Exec(ctx, `select pg_notify('queue_board', $1)`, key)
	return err
}
