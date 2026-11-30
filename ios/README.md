# Print Label for iOS

Print a Homebox inventory label from Safari using the native AirPrint dialog.

Open the item’s label in Homebox and tap **Share → Print Label**.
Choose the stock loaded in your printer, check the preview, and tap **Choose Printer**.
The default is 40 × 30 mm.
The extension also supports 50 × 30 mm and 50 × 80 mm.
**Fit to label** trims blank margins from Homebox preview images and shared label images.
It starts on, and the extension remembers your choice on this device.
Turn it off to preserve the image’s original margins.
Turn on **Rearrange** to move the QR code above the text on supported labels.
This setting starts off and is remembered separately from **Fit to label**.
On rearranged Homebox report labels, **Fit to label** can also enlarge the stacked QR code and text.
PDF pages and images where the QR code and text cannot be separated keep their original layout.
Confirm the selected paper in Print Options if the printer lists multiple sizes.
If the action is missing, swipe across the apps in the share sheet and open **More**.

Safari supplies the label from the open page, and the extension can also accept a shared label image or PDF.
Rendering and preview happen on the device.
Print Options receives a PDF sized for the selected stock, with one label per page and no Safari page headers or footers.

## Build

Install Xcode and XcodeGen, then run from this directory.

```sh
xcodegen generate
xcodebuild -project LabelPrint.xcodeproj -scheme LabelPrint \
  -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO build
```

The `LabelPrint` scheme embeds `LabelPrintShare`.
Select a signing team in Xcode when running on a physical device.

## Safari integration test

In one terminal, use Node.js to serve the synthetic Homebox fixture from this directory.

```sh
node ShareResources/Fixtures/serve.mjs
```

Run the integration test against a booted iPhone simulator.
The tests open local Safari fixtures, check all four combinations of fit and rearrangement, verify that preferences persist, and confirm that an ambiguous image keeps its original layout.
They also verify the stock picker and cancel Print Options before submitting a job.

```sh
xcodebuild -project LabelPrint.xcodeproj -scheme LabelPrint \
  -destination 'platform=iOS Simulator,name=iPhone 17' \
  -parallel-testing-enabled NO CODE_SIGNING_ALLOWED=NO test
```
