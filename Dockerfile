# syntax=docker/dockerfile:1
FROM --platform=$BUILDPLATFORM golang:1.26-bookworm@sha256:ea47ee45f1284d60f9cc09cb2c3bb4f508c256b640bd8bb30342ff13d1adcb52 AS telemetry
ARG TARGETOS
ARG TARGETARCH
WORKDIR /src
COPY telemetry/go.mod telemetry/go.sum ./
RUN go mod download
COPY telemetry/ ./
RUN go test ./... \
    && CGO_ENABLED=0 GOOS="$TARGETOS" GOARCH="$TARGETARCH" go build -trimpath -o /out/rastertolabel .

FROM --platform=$BUILDPLATFORM debian:bookworm-slim@sha256:e67eeead736ff7bbe258ef088bff683635c561b1fcfefad0806c1df4ab49ce0e AS driver
# hadolint ignore=DL3008
RUN apt-get update \
    && apt-get install -y --no-install-recommends ca-certificates curl \
    && rm -rf /var/lib/apt/lists/*
WORKDIR /driver
RUN curl --fail --silent --show-error --location --retry 3 \
        'https://filechitengapp.ctaiot.com/chiteng_resource/software/Clabel%20Printer-Linux-Driver-Latest-Ver112.run' \
        --output driver.run \
    && echo '6153fb6a90136f53a01132eb652eeb32e53c5c0f9ccffde4533f27e7afdff30e  driver.run' > driver.sha256 \
    && sha256sum --check driver.sha256 \
    && tail -n +29 driver.run > driver.tar.gz \
    && tar -xzf driver.tar.gz --strip-components 1 \
        ClabelPrinter_Linux_Driver/ClabelCT221B.ppd \
        ClabelPrinter_Linux_Driver/ClabelPrinter/Filter/rastertolabel

FROM debian:bookworm-slim@sha256:e67eeead736ff7bbe258ef088bff683635c561b1fcfefad0806c1df4ab49ce0e
ARG TARGETARCH
# hadolint ignore=DL3008
RUN test "$TARGETARCH" = amd64 \
    && apt-get update \
    && apt-get install -y --no-install-recommends \
        avahi-daemon ca-certificates cups cups-filters cups-ipp-utils dbus libcupsimage2 \
    && rm -rf /var/lib/apt/lists/*
COPY --from=driver --chmod=0644 /driver/ClabelCT221B.ppd /usr/share/ppd/ClabelCT221B.ppd
COPY --from=driver --chmod=0755 /driver/ClabelPrinter/Filter/rastertolabel /usr/lib/cups/filter/ClabelPrinter/Filter/rastertolabel.vendor
COPY --from=telemetry --chmod=0755 /out/rastertolabel /usr/lib/cups/filter/ClabelPrinter/Filter/rastertolabel
COPY cupsd.conf /usr/local/share/clabel/cupsd.conf
COPY cups-files.conf /etc/cups/cups-files.conf
COPY --chmod=0755 entrypoint.sh /usr/local/bin/clabel-airprint
RUN CLABEL_IPP_ALLOW="192.0.2.0/24 2001:db8::/64" clabel-airprint check-config
EXPOSE 631/tcp 5353/udp
ENTRYPOINT ["/usr/local/bin/clabel-airprint"]
