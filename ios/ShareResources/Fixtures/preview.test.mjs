import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";
import { runInNewContext } from "node:vm";

const source = readFileSync(new URL("../SafariPreprocessor.js", import.meta.url), "utf8");
const origin = "https://inventory.example.test";
const reports = `${origin}/reports/label-generator`;
const detail = `${origin}/item/00112233-4455-6677-8899-aabbccddeeff`;

function card(id, options = {}) {
    const { base = origin, name = "Sample box" } = options;
    const target = `${base}/a/${id.replace("-", "--")}`;
    const classes = (...values) => ({ contains: value => values.includes(value) });
    const lines = [
        { textContent: id, classList: classes("font-bold") },
        { textContent: "HomeBox", classList: classes("italic") },
        { textContent: name, classList: classes() }
    ];
    const output = { children: [{}, { firstElementChild: lines[0], children: lines }], classList: classes("border-black") };
    return {
        currentSrc: `${origin}/api/v1/qrcode?${new URLSearchParams({ data: encodeURIComponent(target) })}`,
        parentElement: { parentElement: output }
    };
}

async function extract(address, { images = [], preview = true, selected = null } = {}) {
    const selection = selected && {
        isCollapsed: false,
        rangeCount: 1,
        getRangeAt: () => ({ intersectsNode: node => selected.includes(node) })
    };
    const document = {
        getElementById: () => preview,
        querySelectorAll: () => images,
        images,
        createElement: () => ({
            getContext: () => ({ drawImage: () => {} }),
            toDataURL: () => "data:image/png;base64,c3ludGhldGlj"
        })
    };
    const window = { location: { href: address }, getSelection: () => selection };
    const context = { URL, window, document };
    runInNewContext(source, context);
    return await new Promise(resolve => {
        context.ExtensionPreprocessingJS.run({ completionFunction: result => resolve(JSON.parse(result.payload)) });
    });
}

test("single preview reads existing label pixels without opening a print URL", async () => {
    const image = {
        currentSrc: `${origin}/api/v1/labelmaker/asset/000-042?print=false`,
        complete: true,
        naturalWidth: 400,
        naturalHeight: 300,
        getClientRects: () => [true]
    };
    assert.deepEqual(await extract(detail, { images: [image] }), {
        version: 1, status: "image", png: "c3ludGhldGlj"
    });
    assert.equal((await extract(image.currentSrc, { images: [image] })).status, "image");
    image.currentSrc = `${origin}/api/v1/labelmaker/asset/000-042?print=false&print=true`;
    assert.equal((await extract(detail, { images: [image] })).status, "openPreview");
});

test("bulk preview preserves render order, named lines and exact QR target", async () => {
    const images = [card("000-042"), card("000-043", { name: "Storage bin" })];
    const batch = await extract(reports, { images });
    assert.equal(batch.status, "cards");
    assert.deepEqual(batch.cards.map(label => label.lines[0].text), ["000-042", "000-043"]);
    const second = await extract(reports, { images, selected: [images[1].parentElement.parentElement] });
    assert.deepEqual(second.cards, [{
        qrTarget: `${origin}/a/000--043`,
        bordered: true,
        lines: [
            { text: "000-043", italic: false },
            { text: "HomeBox", italic: true },
            { text: "Storage bin", italic: false }
        ]
    }]);
    assert.equal((await extract(reports, { images, selected: [] })).status, "noSelection");
});

test("generic pages, closed dialogs and untrusted label targets do not produce payloads", async () => {
    assert.equal((await extract(`${origin}/login`)).status, "unsupported");
    assert.equal((await extract(`${origin}/items`)).status, "unsupported");
    assert.equal((await extract(detail)).status, "openPreview");
    assert.equal((await extract(reports, { images: [card("000-042")], preview: false })).status, "unsupported");
    assert.equal((await extract(reports, {
        images: [card("000-042", { base: "https://other.example.test" })]
    })).status, "invalidPreview");
    assert.equal((await extract(reports, { images: Array.from({ length: 101 }, () => card("000-042")) })).status,
        "tooManyLabels");
});
