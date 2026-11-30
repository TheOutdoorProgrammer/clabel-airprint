package main

import (
	"bytes"
	"encoding/json"
	"net"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

func TestConsoleSocket(t *testing.T) {
	socket := filepath.Join(t.TempDir(), "s")
	conn, err := net.ListenUnixgram("unixgram", &net.UnixAddr{Name: socket, Net: "unixgram"})
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = conn.Close() })
	if err := conn.SetReadDeadline(time.Now().Add(time.Second)); err != nil {
		t.Fatal(err)
	}
	event := consoleEvent{
		Outcome: "success",
		TraceID: "01020304050607080910111213141516",
		SpanID:  "0102030405060708",
	}
	sendConsoleEvent(socket, event)
	var data [1024]byte
	n, _, err := conn.ReadFromUnix(data[:])
	if err != nil {
		t.Fatal(err)
	}
	var output bytes.Buffer
	if err := relayEvent(data[:n], json.NewEncoder(&output)); err != nil {
		t.Fatal(err)
	}
	if !bytes.Contains(output.Bytes(), []byte(`"outcome":"success"`)) {
		t.Fatalf("expected conversion event, got %s", output.Bytes())
	}
}

func TestRelayEventUsesOnlyStructuredFields(t *testing.T) {
	var output bytes.Buffer
	encoder := json.NewEncoder(&output)
	event := `{"outcome":"failure","exit_code":19,"duration_ms":8,"trace_id":"01020304050607080910111213141516","span_id":"0102030405060708","title":"private job title"}`
	if err := relayEvent([]byte(event), encoder); err != nil {
		t.Fatal(err)
	}
	if err := relayEvent([]byte(strings.Replace(event, "failure", "private outcome", 1)), encoder); err != nil {
		t.Fatal(err)
	}
	if err := relayEvent([]byte(strings.Replace(event, "0102030405060708", "private trace ID", 1)), encoder); err != nil {
		t.Fatal(err)
	}
	if output.Len() == 0 || bytes.Count(output.Bytes(), []byte("\n")) != 1 ||
		bytes.Contains(output.Bytes(), []byte("private")) {
		t.Fatalf("expected one allowlisted record, got %s", output.Bytes())
	}
	var record map[string]any
	if err := json.Unmarshal(output.Bytes(), &record); err != nil {
		t.Fatal(err)
	}
	if record["message"] != operation || record["level"] != "error" ||
		record["trace_id"] != "01020304050607080910111213141516" {
		t.Fatal("missing conversion result or correlation")
	}
}
