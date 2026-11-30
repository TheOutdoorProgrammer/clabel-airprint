package main

import (
	"bytes"
	"context"
	"io"
	"net/http"
	"net/http/httptest"
	"testing"

	logs "go.opentelemetry.io/proto/otlp/collector/logs/v1"
	traces "go.opentelemetry.io/proto/otlp/collector/trace/v1"
	logpb "go.opentelemetry.io/proto/otlp/logs/v1"
	tracepb "go.opentelemetry.io/proto/otlp/trace/v1"
	"google.golang.org/protobuf/proto"
)

func TestFailedConversionExportsCorrelatedSignals(t *testing.T) {
	requests := make(chan request, 2)
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.Method != http.MethodPost || r.Header.Get("Content-Type") != "application/x-protobuf" {
			t.Error("expected POST application/x-protobuf")
		}
		body, err := io.ReadAll(r.Body)
		if err != nil {
			t.Error(err)
		}
		requests <- request{r.URL.Path, body}
		w.Header().Set("Content-Type", "application/x-protobuf")
	}))
	defer server.Close()
	t.Setenv("OTEL_EXPORTER_OTLP_ENDPOINT", server.URL+"/collector")
	t.Setenv("OTEL_EXPORTER_OTLP_TRACES_ENDPOINT", "")
	t.Setenv("OTEL_EXPORTER_OTLP_LOGS_ENDPOINT", "")
	t.Setenv("OTEL_SERVICE_NAME", "")

	observe(context.Background(), true, true, false)(19)
	if len(requests) != 2 {
		t.Fatalf("got %d requests, want 2", len(requests))
	}
	close(requests)
	var span *tracepb.Span
	var event *logpb.LogRecord
	for req := range requests {
		switch req.path {
		case "/collector/v1/traces":
			var payload traces.ExportTraceServiceRequest
			if err := proto.Unmarshal(req.body, &payload); err != nil {
				t.Fatal(err)
			}
			span = payload.ResourceSpans[0].ScopeSpans[0].Spans[0]
		case "/collector/v1/logs":
			var payload logs.ExportLogsServiceRequest
			if err := proto.Unmarshal(req.body, &payload); err != nil {
				t.Fatal(err)
			}
			event = payload.ResourceLogs[0].ScopeLogs[0].LogRecords[0]
		default:
			t.Fatalf("unexpected request path %q", req.path)
		}
	}
	if span == nil || span.Name != operation || span.GetStatus().GetCode() != tracepb.Status_STATUS_CODE_ERROR {
		t.Fatal("expected error span for raster conversion")
	}
	if event == nil || event.GetBody().GetStringValue() != operation || event.SeverityNumber != logpb.SeverityNumber_SEVERITY_NUMBER_ERROR {
		t.Fatal("expected error log for raster conversion")
	}
	if len(span.TraceId) != 16 || len(span.SpanId) != 8 ||
		!bytes.Equal(event.TraceId, span.TraceId) || !bytes.Equal(event.SpanId, span.SpanId) {
		t.Fatal("trace and log should share trace and span IDs")
	}
	for _, attr := range event.Attributes {
		if attr.Key == "process.exit.code" && attr.GetValue().GetIntValue() == 19 {
			return
		}
	}
	t.Fatal("log does not contain the vendor exit code")
}

type request struct {
	path string
	body []byte
}
