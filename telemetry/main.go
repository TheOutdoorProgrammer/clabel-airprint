package main

import (
	"context"
	"errors"
	"fmt"
	"os"
	"os/exec"
	"os/signal"
	"syscall"

	"golang.org/x/sys/unix"
)

func main() {
	if len(os.Args) == 2 && os.Args[1] == "--relay-logs" {
		if err := relayLogs(consoleSocket, os.Stdout); err != nil {
			fmt.Fprintln(os.Stderr, "ERROR: Clabel log relay stopped")
			os.Exit(1)
		}
		return
	}
	os.Exit(run())
}

func run() int {
	executable, err := os.Executable()
	if err != nil {
		fmt.Fprintln(os.Stderr, "ERROR: Cannot locate Clabel raster filter")
		return 1
	}
	vendor := executable + ".vendor"
	traces := os.Getenv("OTEL_EXPORTER_OTLP_ENDPOINT") != "" ||
		os.Getenv("OTEL_EXPORTER_OTLP_TRACES_ENDPOINT") != ""
	logs := os.Getenv("OTEL_EXPORTER_OTLP_ENDPOINT") != "" ||
		os.Getenv("OTEL_EXPORTER_OTLP_LOGS_ENDPOINT") != ""
	relay, err := os.Stat(consoleSocket)
	console := err == nil && relay.Mode()&os.ModeSocket != 0
	if !traces && !logs && !console {
		// Without any consumers, give the vendor filter CUPS's process directly.
		_ = syscall.Exec(vendor, os.Args, os.Environ())
		fmt.Fprintln(os.Stderr, "ERROR: Cannot start Clabel raster filter")
		return 1
	}

	ctx, stop := signal.NotifyContext(context.Background(), syscall.SIGTERM, syscall.SIGINT)
	defer stop()
	record := observe(ctx, traces, logs, console)
	code := convert(ctx, vendor, os.Args)
	record(code)
	return code
}

func convert(ctx context.Context, vendor string, args []string) int {
	cmd := exec.CommandContext(ctx, vendor)
	// CUPS may supply the queue name as argv[0]. The raster stream travels
	// on stdin/stdout and stderr carries CUPS status messages.
	cmd.Args = args
	cmd.Stdin = os.Stdin
	cmd.Stdout = os.Stdout
	cmd.Stderr = os.Stderr
	// Preserve CUPS's back-channel and side-channel descriptors at 3 and 4.
	// A nil entry keeps its original slot when only one channel is open.
	cmd.ExtraFiles = make([]*os.File, 2)
	for index := range cmd.ExtraFiles {
		fd := index + 3
		flags, err := unix.FcntlInt(uintptr(fd), unix.F_GETFD, 0)
		if err == nil && flags&unix.FD_CLOEXEC == 0 {
			cmd.ExtraFiles[index] = os.NewFile(uintptr(fd), "CUPS channel")
		}
	}
	cmd.Cancel = func() error {
		return cmd.Process.Signal(syscall.SIGTERM)
	}
	err := cmd.Start()
	if err == nil {
		// Let downstream processes see EOF when the vendor filter exits.
		_ = os.Stdout.Close()
		_ = os.Stdin.Close()
		for _, channel := range cmd.ExtraFiles {
			if channel != nil {
				_ = channel.Close()
			}
		}
		err = cmd.Wait()
	}
	if err == nil {
		return 0
	}
	var exitError *exec.ExitError
	if errors.As(err, &exitError) {
		status := exitError.Sys().(syscall.WaitStatus)
		if status.Signaled() {
			return 128 + int(status.Signal())
		}
		return exitError.ExitCode()
	}
	if ctx.Err() != nil {
		return 128 + int(syscall.SIGTERM)
	}
	fmt.Fprintln(os.Stderr, "ERROR: Cannot start Clabel raster filter")
	return 1
}
