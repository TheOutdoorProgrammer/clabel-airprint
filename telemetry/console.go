package main

import (
	"encoding/json"
	"io"
	"net"
	"os"
	"path/filepath"
	"time"

	"go.opentelemetry.io/otel/trace"
)

const (
	consoleSocket  = "/run/clabel-telemetry/console.sock"
	consoleTimeout = 25 * time.Millisecond
)

type consoleEvent struct {
	Outcome      string `json:"outcome"`
	ExitCode     int    `json:"exit_code"`
	DurationMS   int64  `json:"duration_ms"`
	TraceID      string `json:"trace_id"`
	SpanID       string `json:"span_id"`
	ExportFailed bool   `json:"export_failed,omitempty"`
}

func sendConsoleEvent(socket string, event consoleEvent) {
	deadline := time.Now().Add(consoleTimeout)
	conn, err := (&net.Dialer{Deadline: deadline}).Dial("unixgram", socket)
	if err != nil {
		return
	}
	defer func() { _ = conn.Close() }()
	if err := conn.SetWriteDeadline(deadline); err == nil {
		_ = json.NewEncoder(conn).Encode(event)
	}
}

func relayLogs(socket string, output io.Writer) error {
	if err := os.MkdirAll(filepath.Dir(socket), 0755); err != nil {
		return err
	}
	// The container runtime can restart the relay with a stale socket inode.
	if info, err := os.Lstat(socket); err == nil && info.Mode()&os.ModeSocket != 0 {
		if err := os.Remove(socket); err != nil {
			return err
		}
	}
	conn, err := net.ListenUnixgram("unixgram", &net.UnixAddr{Name: socket, Net: "unixgram"})
	if err != nil {
		return err
	}
	defer func() {
		_ = conn.Close()
		_ = os.Remove(socket)
	}()
	// CUPS runs the vendor filter under an unprivileged account.
	if err := os.Chmod(socket, 0622); err != nil {
		return err
	}
	encoder := json.NewEncoder(output)
	var buffer [1024]byte
	for {
		n, _, err := conn.ReadFromUnix(buffer[:])
		if err != nil {
			return err
		}
		if n == len(buffer) {
			continue
		}
		if err := relayEvent(buffer[:n], encoder); err != nil {
			return err
		}
	}
}

func relayEvent(data []byte, output *json.Encoder) error {
	var event consoleEvent
	if err := json.Unmarshal(data, &event); err != nil ||
		event.ExitCode < 0 || event.ExitCode > 255 || event.DurationMS < 0 {
		return nil
	}
	traceID, err := trace.TraceIDFromHex(event.TraceID)
	if err != nil {
		return nil
	}
	spanID, err := trace.SpanIDFromHex(event.SpanID)
	if err != nil {
		return nil
	}
	level := "info"
	switch event.Outcome {
	case "success", "cancelled":
	case "failure":
		level = "error"
	default:
		return nil
	}
	message := operation
	if event.ExportFailed {
		message = "cups.telemetry.export_failed"
		level = "warn"
	}
	return output.Encode(struct {
		Timestamp  time.Time `json:"timestamp"`
		Level      string    `json:"level"`
		Message    string    `json:"message"`
		Outcome    string    `json:"outcome"`
		ExitCode   int       `json:"exit_code"`
		DurationMS int64     `json:"duration_ms"`
		TraceID    string    `json:"trace_id"`
		SpanID     string    `json:"span_id"`
	}{
		Timestamp:  time.Now().UTC(),
		Level:      level,
		Message:    message,
		Outcome:    event.Outcome,
		ExitCode:   event.ExitCode,
		DurationMS: event.DurationMS,
		TraceID:    traceID.String(),
		SpanID:     spanID.String(),
	})
}
