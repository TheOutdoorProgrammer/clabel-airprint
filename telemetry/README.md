# Raster filter telemetry

Set `OTEL_EXPORTER_OTLP_ENDPOINT` to an OTLP HTTP/protobuf collector base URL to enable trace and log export. `OTEL_EXPORTER_OTLP_TRACES_ENDPOINT` and `OTEL_EXPORTER_OTLP_LOGS_ENDPOINT` can each enable or override a signal using its full URL. The service name defaults to `clabel-airprint` and can be set with `OTEL_SERVICE_NAME`.

The wrapper records a `cups.raster.convert` span and a correlated log containing the filter's duration, outcome and exit code. It measures the vendor raster filter. Use CUPS to check queue and USB backend status. Each filter invocation starts a root span because the CUPS filter interface has no IPP trace context or baggage.

The span and log use only the configured service name, the fixed operation name, the conversion result, timing and generated trace identifiers. Keep raw CUPS log forwarding disabled where a cluster log collector reads pod logs.

The image runs a local relay that writes JSON conversion events to container stdout, including when OTLP is unavailable or disabled. The wrapper sends the event over a Unix socket before attempting remote export. The relay accepts only the fixed event fields and preserves the correlation IDs. It also writes a fixed diagnostic event if an OTLP export fails.

Each OTLP export has a 750 ms timeout and a single attempt. The conversion exit code is preserved on exporter failure. Cancelled filters produce a stdout event and skip remote export. If the stdout relay and remote endpoints are both absent, the wrapper hands the process directly to the vendor filter.

Run `go test ./...` from this directory to verify that the wrapper emits correlated OTLP protobuf signals to a local test receiver.
