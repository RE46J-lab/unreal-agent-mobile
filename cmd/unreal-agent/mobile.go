//go:build linux || darwin

package main

import (
	"context"
	"encoding/json/v2"
	"errors"
	"flag"
	"fmt"
	"io"
	"net"
	"net/http"
	"os"
	"path/filepath"
	"strconv"
	"time"
)

// mobileErrorReply is the shared error body of every route (4.3).
type mobileErrorReply struct {
	Error   string `json:"error"`
	Message string `json:"message"`
}

// mobileSessionsReply is the body of GET /sessions (6.1).
type mobileSessionsReply struct {
	Sessions []mobileSessionView `json:"sessions"`
}

// runMobile serves the mobile bridge on the loopback interface until ctx is
// canceled. It never reads standard input.
func runMobile(ctx context.Context, args []string, output io.Writer) error {
	flags := flag.NewFlagSet("unreal-agent mobile", flag.ContinueOnError)
	flags.SetOutput(output)
	port := flags.Int("port", 8787, "loopback port; 0 lets the OS choose")
	if err := flags.Parse(args); err != nil {
		return err
	}
	if flags.NArg() != 0 {
		return errors.New("usage: unreal-agent mobile [--port <n>]")
	}
	home, err := mobileHome(os.Getenv)
	if err != nil {
		return err
	}
	// The bridge is loopback only until authentication exists (4.1).
	listener, err := net.Listen("tcp", net.JoinHostPort("127.0.0.1", strconv.Itoa(*port)))
	if err != nil {
		return err
	}
	defer listener.Close()
	if _, err = fmt.Fprintln(output, "listening on http://"+listener.Addr().String()); err != nil {
		return err
	}
	server := &http.Server{Handler: newMobileHandler(home, output)}
	served := make(chan error, 1)
	go func() { served <- server.Serve(listener) }()
	select {
	case err = <-served:
		if errors.Is(err, http.ErrServerClosed) {
			return nil
		}
		return err
	case <-ctx.Done():
		// Ctrl+C and SIGTERM stop the bridge without an error.
		_ = server.Close()
		<-served
		return nil
	}
}

// mobileHome resolves the home directory whose kit the bridge reads (5.2).
func mobileHome(getenv func(string) string) (string, error) {
	home := getenv("HOME")
	if home == "" {
		resolved, err := os.UserHomeDir()
		if err != nil {
			return "", fmt.Errorf("mobile cannot determine the home directory: %w", err)
		}
		home = resolved
	}
	absolute, err := filepath.Abs(home)
	if err != nil {
		return "", fmt.Errorf("mobile cannot make home directory %s absolute: %w", home, err)
	}
	resolved, err := filepath.EvalSymlinks(absolute)
	if err != nil {
		return "", fmt.Errorf("mobile cannot resolve home directory %s: %w", absolute, err)
	}
	info, err := os.Stat(resolved)
	if err != nil {
		return "", fmt.Errorf("mobile cannot read home directory %s: %w", resolved, err)
	}
	if !info.IsDir() {
		return "", fmt.Errorf("mobile home directory %s is not a directory", resolved)
	}
	return resolved, nil
}

// newMobileHandler builds the HTTP routes for the bridge (4).
func newMobileHandler(home string, output io.Writer) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path != "/sessions" {
			mobileReply(w, output, http.StatusNotFound, mobileErrorReply{Error: "not_found", Message: "この経路はありません"})
			return
		}
		if r.Method != http.MethodGet {
			mobileReply(w, output, http.StatusMethodNotAllowed, mobileErrorReply{Error: "method_not_allowed", Message: "この経路では GET だけを使えます"})
			return
		}
		sessions, err := mobileListSessions(r.Context(), home)
		if err != nil {
			// Details stay on the output; the body carries no paths (4.3).
			fmt.Fprintf(output, "mobile: building the session list failed: %v\n", err)
			mobileReply(w, output, http.StatusInternalServerError, mobileErrorReply{Error: "ledger_failed", Message: "セッションの一覧を作れませんでした"})
			return
		}
		mobileReply(w, output, http.StatusOK, mobileSessionsReply{Sessions: mobileSessionViews(sessions)})
	})
}

// mobileSessionViews maps the ledger entries to their response shape (6.1).
func mobileSessionViews(sessions []mobileSession) []mobileSessionView {
	views := make([]mobileSessionView, 0, len(sessions))
	for _, item := range sessions {
		views = append(views, mobileSessionView{
			ID:        mobileSessionID(item.state, item.name),
			Name:      item.name,
			Workspace: item.workspace,
			Instance:  item.instance,
			UpdatedAt: item.updatedAt.UTC().Format(time.RFC3339),
		})
	}
	return views
}

// mobileReply writes one JSON response with the headers every route shares.
func mobileReply(w http.ResponseWriter, output io.Writer, status int, value any) {
	w.Header().Set("Content-Type", "application/json")
	w.Header().Set("Cache-Control", "no-store")
	encoded, err := json.Marshal(value)
	if err != nil {
		// json/v2 refuses a string that is not valid UTF-8, so a resolved
		// workspace path holding such bytes fails here. Keep the body JSON
		// and answer 500 ledger_failed, as for a ledger that could not build.
		fmt.Fprintf(output, "mobile: encoding the reply failed: %v\n", err)
		status, encoded = http.StatusInternalServerError, []byte(`{"error":"ledger_failed","message":"セッションの一覧を作れませんでした"}`)
	}
	w.WriteHeader(status)
	if _, err = w.Write(encoded); err != nil {
		fmt.Fprintf(output, "mobile: writing the reply failed: %v\n", err)
	}
}
