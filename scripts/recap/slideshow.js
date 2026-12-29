// Offline GIF89a export. Full pages change only eight times. Between pages only
// the progress strip changes, keeping both the file size and memory use bounded.
async function slideshow() {
  const W = 432,
    H = 828;
  const canvas = document.createElement("canvas");
  canvas.width = W;
  canvas.height = H;
  const ctx = canvas.getContext("2d", { willReadFrequently: true });
  const parts = [];
  const put = (...bytes) => parts.push(Uint8Array.from(bytes));
  const word = (n) => [n & 255, n >> 8];
  const text = (s) => parts.push(new TextEncoder().encode(s));
  text("GIF89a");
  put(...word(W), ...word(H), 247, 0, 0);
  const swatches = [
    "#faf7ee",
    "#191936",
    "#95f1d0",
    "#e6e0fa",
    "#674fa3",
    "#ffffff",
    "#ffdc38",
    "#ffb081",
    "#554f70",
    "#11122f",
    ...palette,
    ...colors,
    "#ffc040",
    "#ddd6f3",
    "#a69bd6",
    "#e1daf0",
  ];

  const table = swatches.map((c) =>
    [1, 3, 5].map((i) => parseInt(c.slice(i, i + 2), 16)),
  );
  for (let i = 0; i < 216; i++)
    table.push([
      Math.floor(i / 36) * 51,
      (Math.floor(i / 6) % 6) * 51,
      (i % 6) * 51,
    ]);
  while (table.length < 256) table.push([0, 0, 0]);
  put(...table.flat());
  put(33, 255, 11);
  text("NETSCAPE2.0");
  put(3, 1, 0, 0, 0);
  const indices = new Map();
  function frame(y, height, delay) {
    const data = ctx.getImageData(0, y, W, height).data;
    const bytes = [];
    let bits = 0,
      nbits = 0;
    function code(n) {
      bits |= n << nbits;
      nbits += 9;
      while (nbits >= 8) {
        bytes.push(bits & 255);
        bits >>>= 8;
        nbits -= 8;
      }
    }
    // Clear before the dictionary grows to ten bits.
    let dictionary = new Map(),
      prefix = -1;
    code(256);
    for (let j = 0; j < data.length; j += 4) {
      const r = data[j],
        g = data[j + 1],
        b = data[j + 2],
        rgb = r * 65536 + g * 256 + b;
      let index = indices.get(rgb);
      if (index === undefined) {
        index =
          swatches.length +
          Math.round(r / 51) * 36 +
          Math.round(g / 51) * 6 +
          Math.round(b / 51);
        let distance = Infinity;
        for (let k = -1; k < swatches.length; k++) {
          const candidate = k < 0 ? index : k,
            [x, y, z] = table[candidate];
          const d = (r - x) ** 2 + (g - y) ** 2 + (b - z) ** 2;
          if (d < distance) {
            index = candidate;
            distance = d;
          }
        }
        indices.set(rgb, index);
      }
      if (prefix < 0) {
        prefix = index;
        continue;
      }
      const pair = prefix * 256 + index;
      if (dictionary.has(pair)) {
        prefix = dictionary.get(pair);
        continue;
      }
      code(prefix);
      prefix = index;
      dictionary.set(pair, 258 + dictionary.size);
      if (dictionary.size === 250) {
        code(256);
        dictionary.clear();
      }
    }
    code(prefix);
    code(257);
    if (nbits) bytes.push(bits & 255);
    put(
      33,
      249,
      4,
      4,
      ...word(delay),
      0,
      0,
      44,
      0,
      0,
      ...word(y),
      ...word(W),
      ...word(height),
      0,
      8,
    );
    const compressed = Uint8Array.from(bytes);
    for (let i = 0; i < bytes.length; i += 255) {
      const block = compressed.subarray(i, i + 255);
      put(block.length);
      parts.push(block);
    }
    put(0);
  }
  const ink = "#191936",
    mint = "#95f1d0",
    cream = "#faf7ee",
    violet = "#674fa3";
  function rect(color, x, y, w, h) {
    ctx.fillStyle = color;
    ctx.fillRect(x, y, w, h);
  }
  function print(s, y, size, color = ink, x = 216, max = 398) {
    ctx.fillStyle = color;
    ctx.textAlign = "center";
    ctx.font = size + "px Pixel";
    ctx.fillText(s, x, y, max);
  }
  const title = (id) => $(id).textContent;
  const a = current;
  const slides = [
    async () => {
      print(title("period"), 184, 25, violet);
      print(document.querySelector("#night h1").textContent, 256, 51);

      print("prepared by codemon.io", 560, 27);
    },
    async () => {
      print("Busiest hour · " + pad(peak(a.totals)) + ":00", 54, 36);
      const best = peak(a.rows.map((r) => r.n));
      print("Busiest day · @short@ " + a.rows[best].d, 90, 32, violet);
      for (let h = 0; h < 24; h += 4) print(pad(h), 123, 16, ink, 42 + h * 14);
      a.rows.forEach((r, i) => {
        const y = 134 + i * 19;
        print(pad(r.d), y + 13, 16, ink, 18);
        r.cells.forEach((n, h) =>
          rect(
            palette[levels.filter((v) => n >= v).length - 1],
            36 + h * 14,
            y,
            13,
            17,
          ),
        );
        print(r.n, y + 13, 16, ink, 400, 44);
      });
      ctx.strokeStyle = violet;
      ctx.lineWidth = 2;
      ctx.strokeRect(4, 133 + best * 19, 424, 19);
      ctx.strokeRect(35 + 14 * peak(a.totals), 133, 15, a.rows.length * 19);
    },
    async () => {
      print("Work & rest", 108, 64, mint);
      Array.from($("records").children).forEach((row, i) => {
        const x = 112 + (i % 2) * 208,
          y = 207 + Math.floor(i / 2) * 156;
        Array.from(row.children).forEach((node, j) =>
          print(
            node.textContent,
            y + [0, 49, 80][j],
            [24, 44, 20][j],
            j === 1 ? mint : cream,
            x,
            198,
          ),
        );
      });
      print("Runs allow gaps up to 15 minutes.", 702, 22, cream);
    },
    async () => {
      print(title("crewTitle"), 114, 52, mint);
      print(num(a.n) + " interactions", 168, 32, cream);
      names.forEach((name, i) => {
        const n = a.events.filter((e) => e.a === i).length;
        print(name + " · " + num(n), 248 + i * 92, 27, cream);
        rect("#554f70", 42, 267 + i * 92, 348, 13);
        rect(colors[i], 42, 267 + i * 92, (348 * n) / Math.max(a.n, 1), 13);
      });
    },
    async () => {
      print(title("recordTitle"), 170, 36);
      print(title("recordN"), 276, 68, violet);
      const max = Math.max(...a.rows.map((r) => r.n), 1),
        w = 380 / a.rows.length;
      a.rows.forEach((r, i) =>
        rect(
          r.n === max ? violet : "#a69bd6",
          26 + i * w,
          554,
          w - 2,
          (-200 * r.n) / max,
        ),
      );
      print(title("recordText"), 620, 23);
    },
    async () => {
      print("@previousMonth@ vs. @month@", 140, 51);
      Array.from($("table").children).forEach((row, i) =>
        Array.from(row.children).forEach((n, j) =>
          print(
            n.textContent,
            247 + i * 74,
            24,
            i ? ink : violet,
            [88, 236, 360][j],
            j ? 112 : 152,
          ),
        ),
      );
      print("Totals reflect available records.", 698, 23);
    },
    async () => {
      print(title("awardTitle"), 154, 62);
      print(title("awardCount"), 209, 29, violet);
      for (const [i, b] of Array.from($("display").children).entries()) {
        const x = 80 + 136 * (i % 3),
          y = 284 + 196 * Math.floor(i / 3);
        const img = new Image();
        img.src =
          "data:image/svg+xml;charset=utf-8," +
          encodeURIComponent(
            new XMLSerializer().serializeToString(b.querySelector("svg")),
          );
        await img.decode();
        ctx.drawImage(img, x - 35, y, 70, 84);
        print(b.querySelector("b").textContent, y + 116, 24, ink, x, 127);
        print(b.querySelector("span").textContent, y + 144, 22, violet, x);
      }
    },
    async () => ctx.drawImage($("card"), 12, 124, 408, 510),
  ];

  const times = [70, 130, 130, 100, 80, 120, 100, 90];
  const total = sum(times);
  let tick = 0;
  for (const [i, slide] of slides.entries()) {
    const bg = [2, 3, 7].includes(i) ? ink : cream;
    rect(bg, 0, 0, W, H);
    await slide();
    for (let j = 0; j < times[i]; j++, tick++) {
      if (i === 0) {
        ctx.save();
        ctx.translate(8, 334 + Math.sin(j * 0.75));
        ctx.scale(416 / 1200, 132 / 380);
        drawCaravan(ctx, document.querySelector(".caravan"), j * 0.05);
        ctx.restore();
      }
      const tip = 60 + Math.round((216 * tick) / (total - 1));
      rect(bg, 0, 728, W, 100);
      rect("#554f70", 36, 752, 360, 46);
      rect("#11122f", 39, 755, 354, 40);
      rect("#554f70", 60, 770, 216, 12);
      rect(mint, 60, 770, tip - 60, 12);
      print("STAGE " + pad(i + 1) + " / 08", 781, 19, cream, 338);
      const phase = (tick % 20) / 20,
        top = 768 - Math.round(46 * phase * (1 - phase));
      ctx.save();
      ctx.shadowColor = "#ffb014";
      ctx.shadowBlur = 8 + 5 * Math.cos(phase * Math.PI * 4);
      [1, 3, 9, 7, 5, 7, 3].forEach((w, k) =>
        rect("#ffdc38", tip - w, top + k * 2, w * 2, 2),
      );
      ctx.restore();
      rect("#ffffff", tip - 1, top + 4, 2, 4);
      const from = !j ? 0 : i === 0 ? 332 : 728;
      frame(from, H - from, 5);
      if (tick % 20 === 0)
        await new Promise((resolve) => setTimeout(resolve, 0));
    }
  }
  put(59);
  return new Blob(parts, { type: "image/gif" });
}
