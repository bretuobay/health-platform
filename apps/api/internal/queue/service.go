package queue

import (
	"context"
	"time"
)

type Store interface {
	NextSeq(ctx context.Context, sp ServicePoint, day time.Time) (int, error)
	Insert(ctx context.Context, t Token) (Token, error)
	Get(ctx context.Context, id TokenID) (Token, error)
	Update(ctx context.Context, t Token) error
	Today(ctx context.Context, sp ServicePoint, day time.Time) ([]Token, error)
	ConsultStats(ctx context.Context, sp ServicePoint, day time.Time) (median time.Duration, clinicians int, err error)
	Notify(ctx context.Context, sp ServicePoint) error // wakes live boards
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
