package db

import (
	"context"
	"log/slog"
	"sync"
	"time"
)

// Listener fans one Postgres LISTEN connection out to many in-process
// subscribers, keyed by notification payload. Coalesces bursts: a subscriber
// channel holds at most one pending wake-up.
type Listener struct {
	mu   sync.Mutex
	subs map[string]map[chan struct{}]struct{}
}

func NewListener() *Listener { return &Listener{subs: map[string]map[chan struct{}]struct{}{}} }

func (l *Listener) Subscribe(key string) (<-chan struct{}, func()) {
	ch := make(chan struct{}, 1)
	l.mu.Lock()
	if l.subs[key] == nil {
		l.subs[key] = map[chan struct{}]struct{}{}
	}
	l.subs[key][ch] = struct{}{}
	l.mu.Unlock()
	return ch, func() {
		l.mu.Lock()
		delete(l.subs[key], ch)
		l.mu.Unlock()
	}
}

func (l *Listener) publish(key string) {
	l.mu.Lock()
	defer l.mu.Unlock()
	for ch := range l.subs[key] {
		select {
		case ch <- struct{}{}:
		default:
		}
	}
}

// Run listens on channel until ctx ends, reconnecting with backoff.
// Uses the unscoped pool: payloads carry the tenant key, not patient data.
func (l *Listener) Run(ctx context.Context, p *Pool, channel string) {
	backoff := time.Second
	for ctx.Err() == nil {
		conn, err := p.Acquire(ctx)
		if err == nil {
			_, err = conn.Exec(ctx, "listen "+channel)
			for err == nil {
				n, werr := conn.Conn().WaitForNotification(ctx)
				if werr != nil {
					err = werr
					break
				}
				l.publish(n.Payload)
				backoff = time.Second
			}
			conn.Release()
		}
		if ctx.Err() != nil {
			return
		}
		slog.Warn("listener reconnecting", "channel", channel, "err", err, "backoff", backoff)
		time.Sleep(backoff)
		backoff = min(backoff*2, 30*time.Second)
	}
}
