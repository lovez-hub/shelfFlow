package main

import (
	"context"
	"errors"
	"log/slog"
	"net"
	"net/http"
	"os"
	"os/signal"
	"syscall"
	"time"

	"shelfflow.local/core/internal/authoring"
	"shelfflow.local/core/internal/httpapi"
	"shelfflow.local/core/internal/monitor"
	"shelfflow.local/core/internal/postgres"
)

func main() {
	slog.SetDefault(slog.New(slog.NewJSONHandler(os.Stdout, nil)))
	if err := run(); err != nil {
		slog.Error("startup or shutdown failed", "stage", err.Error())
		os.Exit(1)
	}
}

func run() error {
	ctx, cancel := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
	defer cancel()
	dsn, upstream, token := os.Getenv("DATABASE_URL"), os.Getenv("AUTHORING_URL"), os.Getenv("SERVICE_TOKEN")
	if dsn == "" || upstream == "" || token == "" {
		return errors.New("missing DATABASE_URL, AUTHORING_URL or SERVICE_TOKEN")
	}
	db, err := postgres.Open(ctx, dsn)
	if err != nil {
		return errors.New("database configuration")
	}
	defer db.Close()
	if password := os.Getenv("DEMO_PASSWORD"); password != "" {
		seedCtx, stop := context.WithTimeout(ctx, 15*time.Second)
		err = postgres.Seed(seedCtx, db, password)
		stop()
		if err != nil {
			return errors.New("demo seed")
		}
	}
	drafts := authoring.New(upstream, token)
	var observe httpapi.Observer
	var servers []*http.Server
	if addr := os.Getenv("METRICS_ADDR"); addr != "" {
		metrics := monitor.New(db.Ping, drafts.Ready)
		observe = metrics.Observe
		servers = append(servers, server(addr, metrics.Handler()))
	}
	servers = append(servers, server(":8080", httpapi.NewObserved(db, drafts, token, observe)))
	return serve(ctx, servers...)
}

func server(addr string, handler http.Handler) *http.Server {
	return &http.Server{
		Addr: addr, Handler: handler,
		ReadHeaderTimeout: 2 * time.Second, ReadTimeout: 5 * time.Second, WriteTimeout: 6 * time.Second, IdleTimeout: 60 * time.Second,
		MaxHeaderBytes: 16 << 10,
	}
}

func serve(ctx context.Context, servers ...*http.Server) error {
	// Bind all requested ports before accepting a request on either listener.
	var config net.ListenConfig
	var listeners []net.Listener
	for _, srv := range servers {
		listener, err := config.Listen(ctx, "tcp", srv.Addr)
		if err != nil {
			for _, open := range listeners {
				_ = open.Close()
			}
			return errors.New("http listener")
		}
		listeners = append(listeners, listener)
	}
	done := make(chan error, len(servers))
	for i, srv := range servers {
		go func() { done <- srv.Serve(listeners[i]) }()
	}
	var result error
	select {
	case <-ctx.Done():
	case err := <-done:
		if !errors.Is(err, http.ErrServerClosed) {
			result = errors.New("http listener")
		}
	}
	shutdown, cancel := context.WithTimeout(context.WithoutCancel(ctx), 8*time.Second)
	defer cancel()
	for _, srv := range servers {
		if err := srv.Shutdown(shutdown); err != nil {
			_ = srv.Close()
			result = errors.New("http shutdown")
		}
	}
	return result
}
