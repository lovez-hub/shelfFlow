package main

import (
	"context"
	"net"
	"net/http"
	"testing"
	"time"
)

func TestServe(t *testing.T) {
	ctx, cancel := context.WithCancel(t.Context())
	defer cancel()
	bound := make(chan struct{}, 2)
	stopped := make(chan struct{}, 2)
	servers := []*http.Server{server("127.0.0.1:0", http.NotFoundHandler()), server("127.0.0.1:0", http.NotFoundHandler())}
	for _, srv := range servers {
		srv.BaseContext = func(net.Listener) context.Context {
			bound <- struct{}{}
			return t.Context()
		}
		srv.RegisterOnShutdown(func() { stopped <- struct{}{} })
	}
	done := make(chan error, 1)
	go func() { done <- serve(ctx, servers...) }()
	for range servers {
		select {
		case <-bound:
		case <-time.After(3 * time.Second):
			t.Fatal("listeners failed to start")
		}
	}
	cancel()
	select {
	case err := <-done:
		if err != nil {
			t.Fatal(err)
		}
	case <-time.After(3 * time.Second):
		t.Fatal("listeners failed to shut down")
	}
	for range servers {
		select {
		case <-stopped:
		case <-time.After(time.Second):
			t.Fatal("missed shutdown")
		}
	}
}

func TestInvalidListener(t *testing.T) {
	if err := serve(t.Context(), server("127.0.0.1:0", nil), server("127.0.0.1:99999", nil)); err == nil {
		t.Fatal("ignored invalid listener")
	}
}
