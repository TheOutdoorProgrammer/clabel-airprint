# Synthetic Homebox label fixtures

Homebox 0.27.1 uses a PNG from its `labelmaker` API for single item, location and asset previews. The fixture server mimics the open dialog on the item page. Its batch route mimics the Label Generator grid, where each populated card contains a QR image and separate text fields. The artwork and inventory values here are synthetic. [Single label source](https://github.com/sysadminsmedia/homebox/blob/v0.27.1/frontend/components/global/LabelMaker.vue) · [Batch label source](https://github.com/sysadminsmedia/homebox/blob/v0.27.1/frontend/pages/reports/label-generator.vue)

Run `node ios/ShareResources/Fixtures/serve.mjs` from the repository root and open `http://127.0.0.1:8096/` in Simulator Safari to exercise the share sheet. The root links to an open single-label dialog, the generated batch view, and an item without a preview.

Run the extraction checks with `node --test ios/ShareResources/Fixtures/preview.test.mjs`. To verify native rendering on a booted Apple Silicon iOS simulator, set `SIMULATOR_UDID` to its device ID and run the commands below. The check validates each stock's PDF dimensions and decodes a rendered QR at 203 dpi.

```sh
sdk=$(xcrun --sdk iphonesimulator --show-sdk-path)
fixture_build=$(mktemp -d)
xcrun swiftc -swift-version 6 -sdk "$sdk" -target arm64-apple-ios17.0-simulator \
    ios/Shared/*.swift ios/ShareResources/Fixtures/*.swift \
    -o "$fixture_build/LabelRenderCheck"
xcrun simctl spawn "$SIMULATOR_UDID" "$fixture_build/LabelRenderCheck"
```

Pass `--text-previews` and an existing output directory after the executable to save the typed labels as PDFs and 203 dpi PNGs.
