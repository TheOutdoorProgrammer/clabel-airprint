import http from "node:http";

const item = "/item/00112233-4455-6677-8899-aabbccddeeff";
const label = "/api/v1/labelmaker/asset/000-042?print=false";
// Core Image QR fixture for https://example.invalid/a/000--042.
const qrModules = `
0000000000000000000000000000000
0111111101111000110111011111110
0100000101000101101100010000010
0101110100100011100010010111010
0101110101100000011110010111010
0101110100100110000010010111010
0100000100110101001110010000010
0111111101010101010101011111110
0000000001110111001100000000000
0101101110100111011100010010110
0110100001101000110111011100010
0010110111010101101000000001100
0000010001110011100110011100010
0001100111101000001100000011000
0001001001111010001010010001110
0110110100101101010010101001110
0011101001100110110111100100100
0111011100101100001100101110100
0011010010010110011001001011100
0101110101000000101000000101000
0001100000001000100110101101000
0011000110110010010001111111000
0000000001001011101101000111110
0111111101011110000111010110100
0100000101011000010101000110110
0101110100110001010101111101110
0101110101100111111011000110100
0101110101100111000011001001010
0100000100001100110101011110100
0111111101101110111011010000100
0000000000000000000000000000000`.trim().split("\n");
const qrPath = qrModules.flatMap((row, y) => Array.from(row,
    (module, x) => module === "1" ? `M${x},${y}h1v1h-1z` : "")).join("");
const validQR = `<path d="${qrPath}" transform="translate(22 90) scale(4)" shape-rendering="crispEdges"/>`;
const ambiguousQR = `<rect x="22" y="92" width="112" height="112" fill="none" stroke="black" stroke-width="8"/>
    <path d="M55 125h46v46H55z" fill="black"/>`;
const labelMarkup = (qr) => `<svg xmlns="http://www.w3.org/2000/svg" width="400" height="300" viewBox="0 0 400 300">
    <rect width="400" height="300" fill="white"/>
    ${qr}
    <text x="190" y="130" font-size="30" font-family="sans-serif" font-weight="bold">000-042</text>
    <text x="190" y="165" font-size="23" font-family="sans-serif">Sample box</text>
    <text x="190" y="198" font-size="20" font-family="sans-serif">Supply shelf</text>
</svg>`;
const page = (body) => `<!doctype html><html lang="en"><meta charset="utf-8">
    <meta name="viewport" content="width=device-width, initial-scale=1">
    <title>Synthetic label preview</title>
    <style>body { font: 20px system-ui; } img { max-width: 100%; } section > div { display:flex; }
    .font-bold { font-weight: bold; } .italic { font-style: italic; }
    .border-black { border: 2px solid black; }</style>
    <body>${body}</body></html>`;

const server = http.createServer((request, response) => {
    const origin = `http://${request.headers.host}`;
    const address = new URL(request.url, origin);
    if (address.pathname.startsWith("/api/v1/")) {
        response.writeHead(200, { "Content-Type": "image/svg+xml" });
        response.end(labelMarkup(address.searchParams.has("ambiguous") ? ambiguousQR : validQR));
        return;
    }
    response.writeHead(200, { "Content-Type": "text/html; charset=utf-8" });
    switch (address.pathname) {
        case item: {
            const image = address.searchParams.has("ambiguous") ? `${label}&ambiguous` : label;
            response.end(page(address.searchParams.has("closed")
                ? "<h1>Sample inventory</h1>"
                : `<h1>Sample inventory</h1><div role="dialog" aria-label="Print Label"><img src="${image}"></div>`));
            break;
        }
        case "/reports/label-generator": {
            const ids = ["000-042", "000-043"];
            const cards = ids.map((id, index) => {
                const target = `${origin}/a/${id.replace("-", "--")}`;
                const query = new URLSearchParams({ data: encodeURIComponent(target) });
                return `<div class="border-black"><div><img width="80" src="/api/v1/qrcode?${query}"></div>
                    <div><div class="font-bold">${id}</div><div class="italic">HomeBox</div>
                    <div>Sample box ${index + 1}</div><div>Supply shelf</div></div></div>`;
            });
            response.end(page(`<input id="input-assetRange" value="42"><section><div>${cards.join("")}</div></section>`));
            break;
        }
        default:
            response.end(page(`<a href="${item}">Label preview</a>
                <a href="/reports/label-generator">Batch preview</a>
                <a href="${item}?closed">Item without preview</a>`));
    }
});

const port = Number(process.argv[2] ?? 8096);
server.listen(port, "127.0.0.1", () => {
    process.stdout.write(`Synthetic label fixtures at http://127.0.0.1:${port}/\n`);
});
