// Draws the deck's figures from window.TAPE (data.js): the price tape on every slide, the opening chart,
// curator records, the move grid and the capital podiums. Static output, so the PDF export sees finished SVG.
(() => {
  const T = window.TAPE;
  const NS = "http://www.w3.org/2000/svg";
  const t0 = T.t0;
  const t1 = T.t0 + (T.price.length - 1) * T.step;
  const SLEEVES = ["Passive", "Steady", "Set and forget", "Reckless"];

  const el = (tag, attrs = {}, parent) => {
    const n = document.createElementNS(NS, tag);
    for (const [k, v] of Object.entries(attrs)) n.setAttribute(k, v);
    if (parent) parent.appendChild(n);
    return n;
  };
  const html = (tag, cls, text, parent) => {
    const n = document.createElement(tag);
    if (cls) n.className = cls;
    if (text !== undefined) n.textContent = text;
    if (parent) parent.appendChild(n);
    return n;
  };
  const priceAt = (ts) => {
    const f = Math.min(Math.max((ts - t0) / T.step, 0), T.price.length - 1);
    const i = Math.floor(f);
    const j = Math.min(i + 1, T.price.length - 1);
    return T.price[i] + (T.price[j] - T.price[i]) * (f - i);
  };
  const pct = (v, digits = 2) => (v > 0 ? "+" : v < 0 ? "−" : "") + Math.abs(v * 100).toFixed(digits) + "%";

  // A price path split at `at`: inked before it, pale after it.
  function pricePath(svg, w, h, lo, hi, at, strokes) {
    const X = (ts) => ((ts - t0) / (t1 - t0)) * w;
    const Y = (p) => h - ((p - lo) / (hi - lo)) * h;
    const pts = T.price.map((p, i) => [X(t0 + i * T.step), Y(p)]);
    const cut = [X(at), Y(priceAt(at))];
    const past = pts.filter((p) => p[0] < cut[0]).concat([cut]);
    const future = [cut].concat(pts.filter((p) => p[0] > cut[0]));
    const line = (list, stroke, width) =>
      el("polyline", {
        points: list.map((p) => p.map((v) => v.toFixed(1)).join(",")).join(" "),
        fill: "none", stroke, "stroke-width": width, "stroke-linejoin": "round", "stroke-linecap": "round",
      }, svg);
    if (future.length > 1) line(future, strokes.future, strokes.width);
    if (past.length > 1) line(past, strokes.past, strokes.width);
    return { X, Y, cut };
  }

  // The tape along the foot of a slide: the month so far, a pin at this slide's moment, its date and price.
  for (const box of document.querySelectorAll(".tape")) {
    const at = Number(box.dataset.at);
    const w = box.clientWidth, h = box.clientHeight;
    const svg = el("svg", { width: w, height: h, viewBox: `0 0 ${w} ${h}`, overflow: "visible" }, box);
    const lineTop = 40, lineH = h - lineTop - 6;
    const g = el("g", { transform: `translate(0 ${lineTop})` }, svg);
    const { cut } = pricePath(g, w, lineH, 1800, 2560, at, { past: "#131318", future: "#dcdce3", width: 3 });
    // The live pin is pink; a refusal or the demotion pins in red.
    const tone = box.dataset.tone === "neg" ? "#b3261e" : "#e0157a";
    el("circle", { cx: cut[0], cy: cut[1] + lineTop, r: 8, fill: tone, stroke: "#fff", "stroke-width": 4 }, svg);
    const label = html("div", "tape-label", undefined, box);
    label.style.color = tone;
    html("b", "", box.dataset.label, label);
    const lw = label.offsetWidth;
    label.style.left = `${Math.min(Math.max(cut[0] - lw / 2, 0), w - lw)}px`;
  }

  // The opening chart: the whole month at full width.
  for (const box of document.querySelectorAll(".bigtape")) {
    const w = box.clientWidth, h = box.clientHeight;
    const svg = el("svg", { width: w, height: h, viewBox: `0 0 ${w} ${h}`, overflow: "visible" }, box);
    const { X, Y } = pricePath(svg, w, h, 1800, 2550, t1, { past: "#131318", future: "#131318", width: 5 });
    for (const pin of box.parentElement.querySelectorAll("[data-pin]")) {
      const ts = Number(pin.dataset.pin);
      const x = X(ts), y = Y(priceAt(ts));
      const color = pin.dataset.tone === "neg" ? "#b3261e" : "#e0157a";
      const top = pin.offsetTop + pin.offsetHeight - box.offsetTop + 12;
      el("line", { x1: x, y1: y, x2: x, y2: top, stroke: color, "stroke-width": 4 }, svg);
      el("circle", { cx: x, cy: y, r: 11, fill: color, stroke: "#fff", "stroke-width": 4 }, svg);
    }
    el("circle", { cx: 0, cy: Y(T.price[0]), r: 11, fill: "#131318", stroke: "#fff", "stroke-width": 4 }, svg);
    el("circle", { cx: w, cy: Y(T.price[T.price.length - 1]), r: 13, fill: "#131318", stroke: "#fff", "stroke-width": 4 }, svg);
  }

  // Curator records against passive, drawn to the same time axis as the tape. Each curator keeps one colour on
  // every slide; Reckless turns red only from the settlement that demoted it.
  for (const box of document.querySelectorAll(".records")) {
    const until = Number(box.dataset.until);
    const w = box.clientWidth, h = box.clientHeight;
    const hi = 0.03, lo = -0.125;
    const X = (ts) => ((ts - t0) / (t1 - t0)) * w;
    const Y = (v) => ((hi - v) / (hi - lo)) * h;
    const svg = el("svg", { width: w, height: h, viewBox: `0 0 ${w} ${h}`, overflow: "visible" }, box);
    el("rect", { x: 0, y: Y(-0.1) - 2, width: w, height: 4, fill: "#f6d6d3" }, svg);
    el("rect", { x: 0, y: Y(0) - 3, width: w, height: 6, fill: "#e4e4ea" }, svg);
    const ax = (v, text, cls) => {
      const n = html("div", `axis ${cls || ""}`, text, box);
      n.style.top = `${Y(v)}px`;
    };
    ax(0, "Passive", "zero");
    ax(-0.1, "Demotion at −10%", "cut");
    const RED = "#b3261e";
    const series = [
      { i: 1, name: "Steady", color: "#131318" },
      { i: 2, name: "Set and forget", color: "#a80f5b" },
      { i: 3, name: "Reckless", color: "#5d5d6b" },
    ];
    const line = (list, stroke) =>
      el("polyline", {
        points: list.map((p) => `${p[0].toFixed(1)},${p[1].toFixed(1)}`).join(" "),
        fill: "none", stroke, "stroke-width": 4, "stroke-linejoin": "round",
      }, svg);
    const ends = [];
    for (const s of series) {
      const pts = [];
      let cut = -1; // index of the point where the curator was demoted (its weight went to zero)
      for (const e of T.epochs) {
        if (e[0] > until) break;
        const out = s.i === 3 && e[7] === 0;
        if (out && cut >= 0) continue; // a demoted record stays frozen; stop the line there
        if (out) cut = pts.length;
        pts.push([X(e[0]), Y(e[s.i]), e[s.i]]);
      }
      if (cut > 0) {
        line(pts.slice(0, cut), s.color);
        line(pts.slice(cut - 1), RED);
      } else {
        line(pts, s.color);
      }
      const last = pts[pts.length - 1];
      ends.push({ name: s.name, color: cut > 0 ? RED : s.color, x: last[0], y: last[1], v: last[2], out: cut > 0 });
    }
    // End dots: a point that lands on one already drawn becomes a ring around it, so both stay visible.
    const drawn = [];
    for (const e of ends) {
      if (drawn.some((d) => Math.hypot(d.x - e.x, d.y - e.y) < 12)) {
        el("circle", { cx: e.x, cy: e.y, r: 14, fill: "none", stroke: e.color, "stroke-width": 4 }, svg);
      } else {
        el("circle", { cx: e.x, cy: e.y, r: 8, fill: e.color, stroke: "#fff", "stroke-width": 3 }, svg);
      }
      drawn.push(e);
    }
    // End labels: kept off the passive band and at least 34px apart.
    const y0 = Y(0);
    let floor = -Infinity;
    for (const e of [...ends].sort((a, b) => a.y - b.y)) {
      let y = e.y;
      if (Math.abs(y - y0) < 22) y = y <= y0 ? y0 - 24 : y0 + 24;
      y = Math.max(y, floor + 34);
      floor = y;
      const n = html("div", "end", undefined, box);
      n.style.color = e.color;
      n.style.top = `${y}px`;
      n.style.left = `${e.x + 24}px`;
      html("b", "", e.name, n);
      html("span", "", ` ${pct(e.v)}${e.out ? ", demoted" : ""}`, n);
    }
  }

  // The test strip: the same month at six learning rates, each drawn small on one shared scale.
  const runs = T.sweep;
  const every = runs.flatMap((r) => r.vault.concat(r.passive));
  const top = Math.max(...every), bottom = Math.min(...every);
  for (const box of document.querySelectorAll(".mini")) {
    const run = runs.find((r) => r.eta === box.dataset.eta);
    const w = box.clientWidth, h = box.clientHeight;
    const X = (i) => (i / (run.vault.length - 1)) * w;
    const Y = (v) => ((top - v) / (top - bottom)) * h;
    const svg = el("svg", { width: w, height: h, viewBox: `0 0 ${w} ${h}`, overflow: "visible" }, box);
    const dark = box.dataset.dark === "1";
    const draw = (vals, stroke, width) =>
      el("polyline", {
        points: vals.map((v, i) => `${X(i).toFixed(1)},${Y(v).toFixed(1)}`).join(" "),
        fill: "none", stroke, "stroke-width": width, "stroke-linejoin": "round",
      }, svg);
    draw(run.passive, dark ? "rgba(255,255,255,0.6)" : "#5d5d6b", 2.5);
    draw(run.vault, dark ? "#ffffff" : "#131318", 4.5);
  }

  // The podium as it stood after a settlement, in miniature: block height is the share of the vault.
  for (const g of document.querySelectorAll(".glyph[data-epoch]")) {
    const e = T.epochs[Number(g.dataset.epoch)];
    for (const k of [1, 0, 2, 3]) {
      const i = html("i", e[4 + k] === 0 ? "out" : k === 0 ? "lead" : "", undefined, g);
      i.style.height = `${Math.max(e[4 + k] * 74, 4)}px`;
    }
  }

  // A count drawn as dots: data-n in all, the first data-on of them in ink.
  for (const box of document.querySelectorAll(".dots")) {
    const n = Number(box.dataset.n), on = Number(box.dataset.on);
    for (let i = 0; i < n; i++) html("i", i < on ? "on" : "", undefined, box);
  }

  // Every move of the month, in order: grey for Reckless, ink for Steady, a red ring for a refusal.
  for (const box of document.querySelectorAll(".moves")) {
    for (const [, sleeve, ok] of T.moves) {
      html("i", ok ? (sleeve === 1 ? "steady" : "reckless") : "refused", undefined, box);
    }
  }

  // Capital weights after a settlement, as the podium: block height is the share of the vault.
  for (const box of document.querySelectorAll(".podium")) {
    const e = T.epochs[Number(box.dataset.epoch)];
    const scale = Number(box.dataset.scale);
    const order = [1, 0, 2, 3];
    for (const k of order) {
      const wgt = e[4 + k];
      const col = html("div", `col s${k}${wgt === 0 ? " out" : ""}`, undefined, box);
      const label = html("div", "who", undefined, col);
      html("b", "", SLEEVES[k], label);
      html("span", "", wgt === 0 ? "Demoted" : (wgt * 100).toFixed(1) + "%", label);
      const block = html("div", "block", undefined, col);
      block.style.height = `${Math.max(wgt * scale, 10)}px`;
    }
  }

  // ------------------------------------------------------------ the 20-window study: points against a plain passive LP
  for (const box of document.querySelectorAll(".studychart")) {
    const ws = window.STUDY.windows;
    const [W, H, L, R, T, B] = [1124, 560, 74, 10, 16, 56];
    const rel = ws.map((w) => [w.vault, w.average, w.worst, w.best].map((v) => (v - w.passive) * 100));
    const top = Math.ceil(Math.max(0, ...rel.map((r) => r[3])) / 10) * 10;
    const bottom = Math.floor(Math.min(0, ...rel.map((r) => r[2])) / 10) * 10;
    const x = (i) => L + ((W - L - R) * (i + 0.5)) / ws.length;
    const y = (p) => T + ((H - T - B) * (top - p)) / (top - bottom);
    const month = new Intl.DateTimeFormat("en-GB", { month: "short", year: "2-digit", timeZone: "UTC" });
    let out = `<svg viewBox="0 0 ${W} ${H}" width="${W}" height="${H}" style="display:block;font-size:21px;fill:var(--ink2)">`;
    for (let p = top; p >= bottom; p -= 10) {
      out += `<line x1="${L}" x2="${W - R}" y1="${y(p)}" y2="${y(p)}" stroke="${p ? "#e4e4ea" : "#131318"}" stroke-width="${p ? 1 : 2.5}"/>`;
      out += `<text x="${L - 14}" y="${y(p) + 7}" text-anchor="end">${p === 0 ? "0" : (p > 0 ? "+" : "−") + Math.abs(p)}</text>`;
    }
    ws.forEach((w, i) => {
      const [v, a, lo, hi] = rel[i];
      out += `<line x1="${x(i)}" x2="${x(i)}" y1="${y(hi)}" y2="${y(lo)}" stroke="#c9c9d3" stroke-width="4"/>`;
      out += `<circle cx="${x(i)}" cy="${y(a)}" r="9" fill="#fff" stroke="#5d5d6b" stroke-width="4"/>`;
      out += `<circle cx="${x(i)}" cy="${y(v)}" r="11" fill="#e0157a" stroke="#fff" stroke-width="4"/>`;
      if (i % 3 === 0) out += `<text x="${x(i)}" y="${H - 12}" text-anchor="middle">${month.format(new Date(w.from * 1000))}</text>`;
    });
    box.innerHTML = out + "</svg>";
  }
  // ------------------------------------------------------------ one manager picked blind against the vault, month by month
  for (const box of document.querySelectorAll(".protect")) {
    const P = window.PROTECT;
    const [W, H, L, R, T, B] = [1124, 560, 20, 20, 20, 50];
    const rows = [
      { name: "One of our three managers, picked blind", dots: P.one.map(([g, reckless]) => [g, reckless ? "#c9c9d3" : "#131318"]), c: P.counts.one_of_three },
      { name: "The vault, live settings", dots: P.vault.map((g) => [g, "#e0157a"]), c: P.counts.vault },
      { name: "The vault, new managers start at 5%", dots: P.entry5.map((g) => [g, "#e0157a"]), c: P.counts.vault_entry5 },
    ];
    rows.splice(Number(box.dataset.rows || rows.length)); // data-rows="2": the blind pick and the live vault only
    const lo = Math.floor(Math.min(...P.one.map((d) => d[0])) / 10) * 10;
    const hi = Math.ceil(Math.max(...P.one.map((d) => d[0])) / 10) * 10;
    const x = (p) => L + ((W - L - R) * (p - lo)) / (hi - lo);
    const band = (H - T - B) / rows.length;
    let out = `<svg viewBox="0 0 ${W} ${H}" width="${W}" height="${H}" style="display:block;font-size:21px;fill:var(--ink2)">`;
    out += `<rect x="${x(lo)}" y="${T}" width="${x(-10) - x(lo)}" height="${H - T - B}" rx="18" fill="#f7f7f9"/>`;
    for (let p = lo; p <= hi; p += 10) {
      out += `<line x1="${x(p)}" x2="${x(p)}" y1="${T}" y2="${H - B}" stroke="${p ? "#e4e4ea" : "#131318"}" stroke-width="${p ? 1 : 2.5}"/>`;
      out += `<text x="${x(p)}" y="${H - 14}" text-anchor="middle">${p === 0 ? "0" : (p > 0 ? "+" : "−") + Math.abs(p)}</text>`;
    }
    rows.forEach((r, i) => {
      const y0 = T + band * i;
      out += `<text x="${x(lo) + 18}" y="${y0 + 34}" style="font-size:24px;font-weight:700;fill:var(--ink)">${r.name}</text>`;
      out += `<text x="${x(lo) + 18}" y="${y0 + 64}">${r.c.over_10} of ${r.c.n} months more than 10 points behind</text>`;
      r.dots.forEach(([g, fill], k) => {
        const y = y0 + band / 2 + 34 + (((k * 7) % 11) - 5) * 4.4; // a fixed spread, so dots don't hide each other
        out += `<circle cx="${x(g)}" cy="${y}" r="8" fill="${fill}" fill-opacity="0.82" stroke="#fff" stroke-width="2"/>`;
      });
    });
    box.innerHTML = out + "</svg>";
  }
  // <span data-study="vs_passive.mean" data-as="points">: a figure from window.STUDY by its path.
  const AS = { count: (v) => String(v), millions: (v) => (v / 1e6).toFixed(1), points: (v) => Math.abs(v * 100).toFixed(1),
    points2: (v) => Math.abs(v * 100).toFixed(2) };
  for (const node of document.querySelectorAll("[data-study]")) {
    const v = node.dataset.study.split(".").reduce((o, k) => o[k], node.dataset.from === "protect" ? window.PROTECT : window.STUDY);
    node.textContent = AS[node.dataset.as || "count"](v);
  }

  document.documentElement.dataset.drawn = "true";
})();
