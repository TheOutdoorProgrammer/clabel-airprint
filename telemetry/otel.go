package main

import (
	"context"
	"fmt"
	"net/http"
	"os"
	"sync"
	"sync/atomic"
	"time"

	"go.opentelemetry.io/otel"
	"go.opentelemetry.io/otel/attribute"
	"go.opentelemetry.io/otel/codes"
	"go.opentelemetry.io/otel/exporters/otlp/otlplog/otlploghttp"
	"go.opentelemetry.io/otel/exporters/otlp/otlptrace/otlptracehttp"
	"go.opentelemetry.io/otel/log"
	sdklog "go.opentelemetry.io/otel/sdk/log"
	"go.opentelemetry.io/otel/sdk/resource"
	sdktrace "go.opentelemetry.io/otel/sdk/trace"
	"go.opentelemetry.io/otel/trace"
)

const (
	scope         = "clabel-airprint/cups"
	operation     = "cups.raster.convert"
	exportTimeout = 750 * time.Millisecond
)

func observe(ctx context.Context, sendTraces, sendLogs, console bool) func(int) {
	serviceName := os.Getenv("OTEL_SERVICE_NAME")
	if serviceName == "" {
		serviceName = "clabel-airprint"
	}
	res := resource.NewSchemaless(attribute.String("service.name", serviceName))
	// Exporter errors can include arbitrary HTTP response text. CUPS needs
	// a bounded diagnostic rather than the original error.
	var exportFailed atomic.Bool
	reportError := func(error) {
		exportFailed.Store(true)
		fmt.Fprintln(os.Stderr, "WARNING: Clabel telemetry export failed")
	}
	otel.SetErrorHandler(otel.ErrorHandlerFunc(reportError))
	client := &http.Client{
		Timeout: exportTimeout,
		CheckRedirect: func(*http.Request, []*http.Request) error {
			return http.ErrUseLastResponse
		},
	}

	traceOptions := []sdktrace.TracerProviderOption{sdktrace.WithResource(res)}
	if sendTraces {
		exporter, err := otlptracehttp.New(ctx,
			otlptracehttp.WithHTTPClient(client),
			otlptracehttp.WithTimeout(exportTimeout),
			otlptracehttp.WithRetry(otlptracehttp.RetryConfig{Enabled: false}),
		)
		if err != nil {
			reportError(err)
		} else {
			traceOptions = append(traceOptions, sdktrace.WithSyncer(exporter))
		}
	}
	var logger log.Logger
	if sendLogs {
		exporter, err := otlploghttp.New(ctx,
			otlploghttp.WithHTTPClient(client),
			otlploghttp.WithTimeout(exportTimeout),
			otlploghttp.WithRetry(otlploghttp.RetryConfig{Enabled: false}),
		)
		if err != nil {
			reportError(err)
		} else {
			logs := sdklog.NewLoggerProvider(
				sdklog.WithResource(res),
				sdklog.WithProcessor(sdklog.NewSimpleProcessor(exporter)),
			)
			logger = logs.Logger(scope)
		}
	}

	traces := sdktrace.NewTracerProvider(traceOptions...)
	start := time.Now()
	ctx, span := traces.Tracer(scope).Start(ctx, operation, trace.WithTimestamp(start))
	return func(exitCode int) {
		end := time.Now()
		duration := end.Sub(start)
		severity := log.SeverityInfo
		outcome := "success"
		if exitCode != 0 {
			severity = log.SeverityError
			outcome = "failure"
			span.SetStatus(codes.Error, "raster filter failed")
		}
		cancelled := ctx.Err() != nil
		if cancelled {
			outcome = "cancelled"
		}
		event := consoleEvent{
			Outcome:    outcome,
			ExitCode:   exitCode,
			DurationMS: duration.Milliseconds(),
			TraceID:    span.SpanContext().TraceID().String(),
			SpanID:     span.SpanContext().SpanID().String(),
		}
		if console {
			sendConsoleEvent(consoleSocket, event)
		}
		if cancelled {
			return
		}
		span.SetAttributes(attribute.String("cups.filter.outcome", outcome),
			attribute.Int("process.exit.code", exitCode))
		var exports sync.WaitGroup
		exports.Go(func() { span.End(trace.WithTimestamp(end)) })
		if logger != nil {
			exports.Go(func() {
				var event log.Record
				event.SetTimestamp(end)
				event.SetBody(attribute.StringValue(operation))
				event.SetSeverity(severity)
				event.AddAttributes(
					attribute.String("cups.filter.outcome", outcome),
					attribute.Int("process.exit.code", exitCode),
					attribute.Float64("duration_ms", duration.Seconds()*1000),
				)
				logger.Emit(ctx, event)
			})
		}
		exports.Wait()
		if console && exportFailed.Load() {
			event.ExportFailed = true
			sendConsoleEvent(consoleSocket, event)
		}
	}
}
