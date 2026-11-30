import http from "node:http";

const item = "/item/00112233-4455-6677-8899-aabbccddeeff";
const label = "/api/v1/labelmaker/asset/000-042?print=false";
const labelMarkup = `<svg xmlns="http://www.w3.org/2000/svg" width="400" height="300" viewBox="0 0 400 300">
    <rect width="400" height="300" fill="white"/>
    <rect x="22" y="92" width="112" height="112" fill="none" stroke="black" stroke-width="8"/>
    <path d="M55 125h46v46H55z" fill="black"/>
    <text x="160" y="130" font-size="30" font-family="sans-serif" font-weight="bold">000-042</text>
    <text x="160" y="165" font-size="23" font-family="sans-serif">Sample box</text>
    <text x="160" y="198" font-size="20" font-family="sans-serif">Supply shelf</text>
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
        response.end(labelMarkup);
        return;
    }
    response.writeHead(200, { "Content-Type": "text/html; charset=utf-8" });
    switch (address.pathname) {
        case item:
            response.end(page(address.searchParams.has("closed")
                ? "<h1>Sample inventory</h1>"
                : `<h1>Sample inventory</h1><div role="dialog" aria-label="Print Label"><img src="${label}"></div>`));
            break;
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
