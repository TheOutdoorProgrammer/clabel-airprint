// Safari invokes this object in the page's existing session.
var ExtensionPreprocessingJS = {
    run: function(arguments) {
        extractLabelContent(window, document).then(
            result => arguments.completionFunction({ payload: JSON.stringify(result) }),
            () => arguments.completionFunction({ payload: JSON.stringify({ version: 1, status: "invalidPreview" }) })
        );
    }
};

async function extractLabelContent(page, document) {
    const source = new URL(page.location.href);
    const result = (status, content = {}) => ({ version: 1, status, ...content });
    if (!["https:", "http:"].includes(source.protocol)) return result("unsupported");

    const uuid = "[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}";
    const assetID = "[0-9]{3}--?[0-9]{3,16}";
    const labelPath = new RegExp(`^/api/v1/labelmaker/(?:(?:entity|item|location)/${uuid}|asset/${assetID})/?$`, "i");
    const detailPath = new RegExp(`^/(?:(?:item|location)/${uuid}|(?:a|assets)/${assetID})/?$`, "i");
    const sameOrigin = (url) => url.origin === source.origin && !url.username && !url.password;
    const isLabel = (url) => {
        const print = url.searchParams.getAll("print");
        return sameOrigin(url) && labelPath.test(url.pathname) &&
            (print.length === 0 || (print.length === 1 && print[0] === "false"));
    };
    const imageURL = (image) => new URL(image.currentSrc || image.src, source);

    if (source.pathname.replace(/\/$/, "") === "/reports/label-generator" &&
        document.getElementById("input-assetRange")) {
        const assetPath = new RegExp(`^/a/${assetID}$`);
        const entries = [];
        const seenCards = new Set();
        for (const image of document.querySelectorAll("section img[src]")) {
            const url = imageURL(image);
            if (!sameOrigin(url) || url.pathname !== "/api/v1/qrcode") continue;
            const card = image.parentElement?.parentElement;
            const column = card?.children[1];
            if (!card || !column?.firstElementChild?.classList.contains("font-bold")) continue;
            if (seenCards.has(card)) return result("invalidPreview");
            seenCards.add(card);
            entries.push({ card, column, url });
        }

        if (entries.length === 0) return result("openPreview");
        const selection = page.getSelection();
        const selected = selection && !selection.isCollapsed && selection.rangeCount > 0;
        const entriesToPrint = selected ? entries.filter(({ card }) => {
            for (let index = 0; index < selection.rangeCount; index++) {
                if (selection.getRangeAt(index).intersectsNode(card)) return true;
            }
            return false;
        }) : entries;
        if (entriesToPrint.length === 0) return result("noSelection");
        if (entriesToPrint.length > 100) return result("tooManyLabels");

        const cards = [];
        for (const { card, column, url } of entriesToPrint) {
            const encoded = url.searchParams.getAll("data");
            if (encoded.length !== 1) return result("invalidPreview");
            // Homebox passes encodeURIComponent(data) to URLSearchParams.
            const target = new URL(decodeURIComponent(encoded[0]));
            if (!sameOrigin(target) || target.search || target.hash ||
                !assetPath.test(target.pathname)) return result("invalidPreview");
            const lines = Array.from(column.children, element => ({
                text: (element.textContent ?? "").trim(),
                italic: element.classList.contains("italic")
            })).filter(line => line.text);
            if (lines.length < 1 || lines.length > 4 ||
                !new RegExp(`^${assetID}$`).test(lines[0].text) ||
                lines[0].text.replaceAll("-", "") !== target.pathname.slice(3).replaceAll("-", "") ||
                lines.some(line => line.text.length > 300)) return result("invalidPreview");
            cards.push({ qrTarget: target.href, lines, bordered: card.classList.contains("border-black") });
        }
        return result("cards", { origin: source.origin, cards });
    }

    let image;
    if (isLabel(source)) {
        image = Array.from(document.images).find(candidate => imageURL(candidate).href === source.href);
        if (!image) return result("invalidPreview");
    } else if (detailPath.test(source.pathname)) {
        const previews = Array.from(document.querySelectorAll('[role="dialog"] img[src], dialog[open] img[src]'))
            .filter(candidate => candidate.getClientRects().length > 0 && isLabel(imageURL(candidate)));
        if (previews.length !== 1) return result(previews.length === 0 ? "openPreview" : "invalidPreview");
        image = previews[0];
    } else {
        return result("unsupported");
    }

    // Read only the same-origin label pixels Safari has already received.
    if (!image.complete || !image.naturalWidth || !image.naturalHeight) return result("invalidPreview");
    if (image.naturalWidth > 4096 || image.naturalHeight > 4096) return result("invalidPreview");
    const canvas = document.createElement("canvas");
    canvas.width = image.naturalWidth;
    canvas.height = image.naturalHeight;
    canvas.getContext("2d").drawImage(image, 0, 0);
    const png = canvas.toDataURL("image/png").split(",")[1];
    if (!png || png.length > 6_000_000) return result("invalidPreview");
    return result("image", { png });
}
