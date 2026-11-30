# clabel-airprint

The [Print Label iOS companion](ios/README.md) prints typed text and Homebox labels through the native AirPrint dialog.

Print to a USB-connected Clabel CT221B from the iPhone or iPad print menu.
CUPS converts the job to CUPS Raster, the Clabel filter converts the raster to printer commands, and Avahi announces the queue on the LAN.

## Build and run

Use an x86-64 Linux host with the printer attached.
The build downloads Clabel's Linux v1.12 archive, verifies its SHA-256, and extracts the CT221B PPD and raster filter.
The installer is never executed.
Build an image for your own use and keep it in a private registry if you need to deploy it elsewhere.

```sh
docker build --platform linux/amd64 -t clabel-airprint .
docker run --rm --init --name clabel-airprint --network host \
  --device-cgroup-rule='c 189:* rw' \
  --mount type=bind,source=/dev/bus/usb,target=/dev/bus/usb \
  -e CLABEL_IPP_ALLOW=192.168.1.0/24 \
  -e CLABEL_MDNS_INTERFACE=eth0 \
  clabel-airprint
```

Change the example subnet and interface to match your LAN.
`CLABEL_IPP_ALLOW` is required and accepts space-separated IPv4 and IPv6 CIDRs.
`CLABEL_MDNS_INTERFACE` optionally limits Avahi to one interface.
The queue starts with the vendor's 40 × 30 mm gap labels.
To change the default, add `-e CLABEL_MEDIA=w142h85` to `docker run` for 50 × 30 mm stock, or choose another PPD `PageSize` value below.
With the queue already running, `lp -d clabel-ct221b -o PageSize=w142h226 label.pdf` selects 50 × 80 mm for a single job.

| Label size | CUPS `PageSize` or `CLABEL_MEDIA` |
| --- | --- |
| 40 × 30 mm (default) | `w113h85` |
| 50 × 30 mm | `w142h85` |
| 50 × 80 mm | `w142h226` |

The PPD also lists `w142h227` as 50 × 80 mm, one point taller than `w142h226`.

The container needs read access to USB sysfs and access to character devices under `/dev/bus/usb`.
The device rule allows access to nodes created after reconnecting the printer.
Only attach trusted USB devices to a dedicated host.
The bridge expects one CT221B (`28e9:0290`).
It registers the `clabel-ct221b` queue automatically once CUPS finds that model.

Allow TCP 631 only from the devices or subnets that should print.
DNS-SD needs UDP 5353 multicast between the printer host and the phone, or an mDNS reflector if they are on separate VLANs.
The example uses Linux host networking so local multicast can reach the container.
Check for an existing CUPS listener on port 631 or an existing Avahi daemon before starting the container on a shared host.

## Check discovery

Open a document sized for your labels and choose **Print** in the iOS share sheet.
Select **Clabel CT221B**.
Use one copy to check the paper size, margins, and orientation before sending a batch.

From another machine on the LAN, browse `_ipp._tcp` using `dns-sd -B _ipp._tcp local.` on macOS or `avahi-browse -rt _ipp._tcp` on Linux.
To check the queue over IPP, use `ipptool -tv ipp://<host>:631/printers/clabel-ct221b get-printer-attributes.test`.
Inside the container, `lpstat -p clabel-ct221b` reports the queue state.

## Privacy

The CUPS web interface is disabled.
Administrative IPP operations require local system authentication.
CUPS discards job files and job history after completion.
It keeps active job data in its spool, so use ephemeral storage for the spool.
CUPS access and page output is discarded.
The bridge turns selected CUPS diagnostics into fixed JSON events on container stdout.
The events report printer availability, job processing and completion, and filter or backend failures without printing job names, client addresses, USB serial numbers, or print content.
Read them with `docker logs clabel-airprint` or `kubectl logs <pod>` in the namespace that runs the bridge.

## License

The files in this repository use the MIT license.
The Clabel PPD and raster filter come from the manufacturer's download and retain their original terms.
The repository contains the recipe to build the image.
