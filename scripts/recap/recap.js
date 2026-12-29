const $ = (id) => document.getElementById(id),
  pad = (n) => String(n).padStart(2, "0"),
  num = (n) => n.toLocaleString("en-US"),
  dur = (n) => Math.floor(n / 60) + "h " + pad(n % 60) + "m",
  sum = (a) => a.reduce((x, y) => x + y, 0),
  peak = (a) => a.indexOf(Math.max(...a));
function rng(seed) {
  return () =>
    (seed = (Math.imul(1664525, seed) + 1013904223) >>> 0) / 4294967296;
}
function sky(c, w, h) {
  const r = rng(178),
    g = c.createLinearGradient(0, 0, 0, h);
  g.addColorStop(0, "#11122f");
  g.addColorStop(0.55, "#282257");
  g.addColorStop(0.85, "#795999");
  g.addColorStop(1, "#f6a58c");
  c.fillStyle = g;
  c.fillRect(0, 0, w, h);
  for (let i = 0; i < w * 0.56; i++) {
    let x = ~~(r() * w),
      y = ~~(r() * h * 0.8);
    c.fillStyle = i % 8 ? "#dfdaff70" : "#fff6c0";
    if (i % 15 === 0) {
      c.fillRect(x - 1, y, 3, 1);
      c.fillRect(x, y - 1, 1, 3);
    } else c.fillRect(x, y, 1, 1);
  }
  const mx = ~~(w * (w < 255 ? 0.22 : 0.86)),
    my = ~~(h * (w < 255 ? 0.78 : 0.29));
  for (let x = -13; x <= 13; x++)
    for (let y = -13; y <= 13; y++)
      if (x * x + y * y < 156 && (x - 5) ** 2 + (y + 5) ** 2 > 125) {
        c.fillStyle = "#ffecb5";
        c.fillRect(mx + x, my + y, 1, 1);
      }
  for (let layer = 0; layer < 3; layer++) {
    let x = 0;
    while (x < w) {
      let bw = 8 + ~~(r() * 23),
        top =
          h -
          ~~(
            (0.05 + r() * 0.16) *
            h *
            (1 - layer * 0.26) *
            (x < w * 0.52 ? 0.62 : 1)
          );
      c.fillStyle = ["#534275", "#302858", "#11122f"][layer];
      c.fillRect(x, top, bw, h - top);
      if (r() > 0.55) c.fillRect(x + 3, top - 4, 4, 4);
      if (r() > 0.8) c.fillRect(x + 4, top - 10, 1, 10);
      for (let y = top + 3; y < h - 4; y += 5)
        for (let j = x + 2; j < x + bw - 2; j += 4) {
          if (r() > 0.4) continue;
          c.fillStyle = r() > 0.7 ? "#ffce91" : "#9284ce88";
          c.fillRect(j, y, 2, 2);
        }
      x += bw;
    }
  }
  c.fillStyle = "#11122f";
  c.fillRect(0, h - 6, w, 6);
}
const names = [
    "Codex · Local",
    "Codex · Mac mini",
    "Codex Cloud",
    "Antigravity",
    "Claude Code",
  ],
  colors = ["#88f6cf", "#b7a5ff", "#ffbb91", "#93cffc", "#ffdc38"];
const { days, previous, firstWeekday, unavailable } = JSON.parse(
  document.getElementById("input").textContent,
);
const palette = [
    "#eae8e3",
    "#c9f1e3",
    "#89dfc9",
    "#44bca9",
    "#067f80",
    "#10546c",
    "#171c43",
  ],
  levels = [0, 1, 5, 10, 15, 20, 30];
let lo = 1,
  hi = days.length,
  current;
function period(l, h) {
  return l === 1 && h === Number("@monthDays@")
    ? "@month@ @year@"
    : "@short@ " + l + (h === l ? "" : "–" + h) + ", @year@";
}
function aggregate(l, h, source = days) {
  let last = -Infinity,
    streak = 0,
    longest = 0;
  const rows = source.slice(l - 1, h).map(({ d, events }) => {
    let cells = Array(24).fill(0),
      time = 0,
      ev = events;
    for (let e of ev) {
      cells[Math.floor(e.m / 60)]++;
      let t = d * 1440 + e.m;
      time += t - last <= 15 ? t - last : 1;
      last = t;
    }
    streak = ev.length ? streak + 1 : 0;
    longest = Math.max(longest, streak);
    return { d, cells, time, n: ev.length, ev, wd: (firstWeekday + d - 1) % 7 };
  });
  const events = rows.flatMap((r) => r.ev),
    n = events.length,
    times = rows.map((r) => r.time),
    totals = rows[0].cells.map((_, i) => sum(rows.map((r) => r.cells[i]))),
    active = rows.filter((r) => r.n).length;
  return {
    rows,
    n,
    events,
    active,
    longest,
    totals,
    time: sum(times),
    late: n ? Math.round((100 * sum(totals.slice(20))) / n) : 0,
  };
}
const wideShort = matchMedia("(max-height:520px) and (min-width:520px)");
wideShort.addEventListener("change", rhythm);
function box(v) {
  let i = levels.filter((x) => x <= v).length - 1;
  return (
    "background:" + palette[i] + ";color:" + (v >= 15 ? "white" : "#102f43")
  );
}
function rhythm() {
  const a = current;
  const hour = peak(a.totals),
    best = a.rows[peak(a.rows.map((r) => r.n))];
  $("rTitle").innerHTML = a.n
    ? "<span>Busiest hour<b>" +
      pad(hour) +
      ":00</b></span><span>Busiest day<b>@short@ " +
      best.d +
      "</b></span>"
    : "No activity";
  function matrix(rows) {
    const day = rows.indexOf(best);
    const labels = a.totals
      .map(
        (_, i) =>
          '<span class="' +
          (a.n && i === hour
            ? "hot"
            : i % 4 === 0 && (!a.n || Math.abs(i - hour) > 1)
              ? "tick"
              : "minor") +
          '">' +
          pad(i) +
          "</span>",
      )
      .join("");
    return (
      '<div class="matrix" style="--days:' +
      rows.length +
      '"><strong>@short@</strong>' +
      labels +
      "<strong>Sum</strong>" +
      rows
        .map(({ d, wd, cells, time, n }) => {
          return (
            "<strong>" +
            pad(d) +
            "</strong>" +
            cells
              .map(
                (v, h) =>
                  '<i title="@short@ ' +
                  d +
                  " · " +
                  pad(h) +
                  ":00 · " +
                  v +
                  ' interactions" style="' +
                  box(v) +
                  '"><em>' +
                  (v || "") +
                  "</em></i>",
              )
              .join("") +
            "<strong>" +
            n +
            "</strong>"
          );
        })
        .join("") +
      (a.n
        ? '<div class="vertical" style="grid-column:' +
          (hour + 2) +
          ' / span 1;grid-row:2/-1"></div>' +
          (day >= 0
            ? '<div class="horizontal" style="grid-row:' +
              (day + 2) +
              ' / span 1;grid-column:1/-1"></div>'
            : "")
        : "") +
      "</div>"
    );
  }
  const mid = Math.ceil(a.rows.length / 2);
  $("grid").innerHTML =
    wideShort.matches && mid > 1
      ? matrix(a.rows.slice(0, mid)) + matrix(a.rows.slice(mid))
      : matrix(a.rows);
}
// Public definitions only. Award counts stay in the offline recap.
// CATALOG
function awards(a, sessions) {
  const rows = a.rows.filter((r) => r.n),
    count = (fn) => rows.filter(fn).length;
  const max = (arr) => Math.max(0, ...arr),
    freq = (arr) => max(arr.map((v) => arr.filter((x) => x === v).length));
  const hours = (r, l, h) => sum(r.cells.slice(l, h)) > 0;
  const src = (r) => new Set(r.ev.map((e) => e.a));
  const agents = (events) =>
    new Set(events.map((e) => (e.a < 3 ? "Codex" : names[e.a]))).size;
  const blocks = (r) =>
    sessions.filter((s) => Math.floor(s.start / 1440) === r.d);
  const weeks = new Map();
  for (const r of rows) {
    const k = r.d - r.wd;
    if (!weeks.has(k)) weeks.set(k, []);
    weeks.get(k).push(r.wd);
  }
  const w = [...weeks.values()];
  const values = [
    a.active,
    a.longest,
    w.filter((x) => x.length >= 3).length,
    new Set(rows.map((r) => r.wd)).size,
    max(a.totals.map((_, i) => count((r) => r.cells[i]))),
    w.filter((x) => x.filter((d) => d < 5).length === 5).length,
    ...[
      [5, 9],
      [9, 12],
      [12, 14],
      [14, 18],
      [18, 20],
      [20, 24],
    ].map(([l, h]) => count((r) => hours(r, l, h))),
    sessions.filter((s) => s.len >= 2 && s.len <= 10).length,
    sessions.filter((s) => s.len >= 30).length,
    count((r) => blocks(r).some((s) => s.len >= 60)),
    count((r) => blocks(r).length >= 2),
    count((r) =>
      blocks(r)
        .sort((x, y) => x.start - y.start)
        .some(
          (s, i, b) =>
            i && s.start - b[i - 1].end >= 60 && s.start - b[i - 1].end <= 180,
        ),
    ),
    count((r) => blocks(r).filter((s) => s.len >= 20).length >= 3),
    ...[0, 1, 2, 3].map((i) => count((r) => src(r).has(i))),
    count((r) => src(r).has(0) && src(r).has(1)),
    count((r) => src(r).size >= 3),
    rows.filter((r, i) => i && rows[i - 1].d < r.d - 1).length,
    count((r) => hours(r, 0, 12) && hours(r, 18, 24)),
    count((r) => agents(r.ev) >= 2),
    sum(
      rows.map(
        (r) =>
          r.cells.filter(
            (_, h) =>
              agents(r.ev.filter((e) => Math.floor(e.m / 60) === h)) >= 2,
          ).length,
      ),
    ),
    count((r) => r.n >= 10 && agents(r.ev) === 1),
    freq(rows.map((r) => Math.floor(r.ev[0].m / 60))),
  ];
  const results = badges.map(([name, rule, rank, steps], i) => ({
    i,
    name,
    rule,
    rank,
    steps,
    value: values[i],
    tier: steps.filter((n) => values[i] >= n).length,
  }));
  const earned = results.filter((b) => b.tier);
  $("awardTitle").textContent =
    earned.length + " of " + results.length + " badges";
  $("awardCount").textContent = tiers
    .map((t, i) => earned.filter((b) => b.tier === i + 1).length + " " + t)
    .join("  ·  ");
  const medalButton = (b) =>
    '<button class="medal" data-index="' +
    b.i +
    '">' +
    medal(b.i, b.tier) +
    "<b>" +
    b.name +
    "</b><span>" +
    (tiers[b.tier - 1] || "Locked") +
    "</span></button>";
  const winners = groups.map(
    (_, i) =>
      results
        .slice(i * 6, i * 6 + 6)
        .sort((x, y) => y.tier - x.tier || y.rank - x.rank)[0],
  );
  winners.push(
    results
      .filter((b) => !winners.includes(b) && b.tier < 3)
      .sort(
        (x, y) => y.value / y.steps[y.tier] - x.value / x.steps[x.tier],
      )[0] || results.find((b) => !winners.includes(b)),
  );
  $("display").innerHTML = winners.map(medalButton).join("");
  $("collection").innerHTML = groups
    .map(
      (g, i) =>
        "<h3>" +
        g +
        '</h3><div class="rack">' +
        results
          .slice(i * 6, i * 6 + 6)
          .map(medalButton)
          .join("") +
        "</div>",
    )
    .join("");
  for (const btn of document.querySelectorAll(".medal"))
    btn.onclick = () => {
      const b = results[+btn.dataset.index];
      $("badgeDetail").innerHTML =
        medal(b.i, b.tier) +
        "<small>" +
        ranks[b.rank] +
        " · " +
        (tiers[b.tier - 1] || "Locked") +
        "</small><h2>" +
        b.name +
        "</h2><p>" +
        b.rule +
        "</p><h3>" +
        b.value +
        " this month</h3><p>" +
        b.steps.map((n, i) => tiers[i] + " " + n).join(" · ") +
        "</p><p>" +
        (b.tier === 3
          ? "Highest tier earned."
          : b.steps[b.tier] - b.value + " more for " + tiers[b.tier] + ".") +
        "</p>";
      $("achievement").showModal();
    };
}
function analyze(a) {
  const sessions = [],
    rests = [],
    work = new Map(),
    clock = (t) => pad(Math.floor(t / 60) % 24) + ":" + pad(t % 60);
  let run = 0,
    end = 0;
  for (const row of a.rows) {
    run = row.n ? run + 1 : 0;
    if (run && run === a.longest && !end) end = row.d;
    for (const e of row.ev) {
      const t = row.d * 1440 + e.m,
        last = sessions.at(-1);
      if (last && t - last.end <= 15) last.end = t;
      else sessions.push({ start: t, end: t });
    }
  }
  // Look for a bounded overnight gap. Ignore isolated events, missing days and daytime gaps.
  const bounds = new Map();
  for (let i = 1; i < sessions.length; i++) {
    const prev = sessions[i - 1],
      next = sessions[i],
      start = prev.end,
      stop = next.start,
      len = stop - start;
    const d = Math.floor((start - 360) / 1440),
      base = d * 1440;
    if (
      prev.start === prev.end ||
      next.start === next.end ||
      len < 120 ||
      len > 840 ||
      start - base < 1200 ||
      start - base > 1740 ||
      stop - base < 1740 ||
      stop - base > 2220
    )
      continue;
    if (!bounds.has(d) || bounds.get(d).len < len)
      bounds.set(d, { d, len, start, stop });
  }
  rests.push(...bounds.values());
  for (const s of sessions) {
    s.len = s.end - s.start + 1;
    const day = Math.floor(s.start / 1440),
      boundary = bounds.get(day - 1);
    // Assign early sessions to the preceding wake window, even across midnight.
    const d = s.start < (boundary?.stop ?? day * 1440 + 240) ? day - 1 : day;
    const span = work.get(d) ?? { start: s.start, end: s.end };
    span.end = s.end;
    work.set(d, span);
  }
  const ordered = [...work.values()]
    .filter((r) => r.end > r.start)
    .map((r) => ({ ...r, len: r.end - r.start }))
    .sort((x, y) => x.len - y.len);
  rests.sort((x, y) => x.len - y.len);
  const longest = sessions.sort((x, y) => y.len - x.len)[0];
  awards(a, sessions);
  const range = (t) => "@short@ " + Math.floor(t / 1440) + " · " + clock(t);
  const night = (r) =>
    r
      ? [
          dur(r.len),
          range(r.start) +
            "–" +
            clock(r.stop) +
            (Math.floor(r.start / 1440) !== Math.floor(r.stop / 1440)
              ? " (+1d)"
              : ""),
        ]
      : ["—", "Insufficient data"];
  const workday = (r) =>
    r
      ? [
          dur(r.len),
          range(r.start) +
            "–" +
            clock(r.end) +
            (Math.floor(r.start / 1440) !== Math.floor(r.end / 1440)
              ? " (+1d)"
              : ""),
        ]
      : ["—", "Insufficient data"];
  const records = [
    [
      "Active day streak",
      a.longest + "d",
      end
        ? "@short@ " + (end - a.longest + 1) + (a.longest > 1 ? "–" + end : "")
        : "No activity",
    ],
    [
      "Longest activity run",
      longest ? dur(longest.len) : "—",
      longest
        ? range(longest.start) + "–" + clock(longest.end + 1)
        : "No activity",
    ],
    ["Longest workday", ...workday(ordered.at(-1))],
    ["Most chill day", ...workday(ordered[0])],
    ["Shortest overnight gap", ...night(rests[0])],
    ["Longest overnight gap", ...night(rests.at(-1))],
  ];
  $("records").innerHTML = records
    .map(
      ([title, v, note]) =>
        "<div><span>" +
        title +
        "</span><b>" +
        v +
        "</b><p>" +
        note +
        "</p></div>",
    )
    .join("");
  if (!a.n)
    return [
      "Off Duty",
      "No interactions recorded on these dates.",
      "There was no activity to classify.",
    ];
  const pct = (l, h) => sum(a.totals.slice(l, h)) / a.n,
    shares = (k, list) =>
      list.map((_, i) => a.events.filter((e) => e[k] === i).length / a.n);
  const agentsUsed = [
    shares("a", names)
      .slice(0, 3)
      .reduce((x, y) => x + y),
    shares("a", names)[3],
    shares("a", names)[4],
  ];
  const rules = [
    pct(20, 24) >= 0.35,
    pct(5, 9) >= 0.3,
    pct(0, 5) >= 0.25,
    pct(9, 12) >= 0.4,
    pct(12, 14) >= 0.35,
    pct(14, 18) >= 0.45,
    pct(18, 20) >= 0.35,
    a.rows.length >= 7 &&
      sum(a.rows.filter((r) => r.wd > 4).map((r) => r.n)) > a.n / 2,
    a.longest >= 7 && a.longest === a.rows.length,
    false,
    false,
    Math.max(...agentsUsed) >= 0.85,
    Math.min(...agentsUsed) >= 0.25,
    a.active > 1 && Math.max(...a.rows.map((r) => r.n)) >= a.n / 2,
    longest.len >= 240,
    true,
  ];
  const i = rules.indexOf(true),
    [title, rule] = profiles[i];
  return [
    "The " + title,
    i === 0
      ? a.late + "% of your interactions came between 8 PM and midnight."
      : rule,
    num(a.n) +
      " interactions across " +
      a.active +
      " active " +
      (a.active === 1 ? "day." : "days.") +
      " " +
      rule,
  ];
}

function compare(a) {
  const b = aggregate(1, previous.length, previous);
  $("table").innerHTML = [
    ["Recorded", "@prev@", "@short@"],
    ["Interactions", num(b.n), num(a.n)],
    ["Active time", dur(b.time), dur(a.time)],
    ["Active days", b.active, a.active],
    ["Streak", b.longest + "d", a.longest + "d"],
    [
      "Busiest hour",
      b.n ? pad(peak(b.totals)) + ":00" : "—",
      a.n ? pad(peak(a.totals)) + ":00" : "—",
    ],
  ]
    .map(
      ([label, x, y]) =>
        "<div><span>" + label + "</span><b>" + x + "</b><b>" + y + "</b></div>",
    )
    .join("");
}
function story() {
  const a = (current = aggregate(lo, hi)),
    best = a.rows[peak(a.rows.map((r) => r.n))];
  $("period").textContent = period(lo, hi);
  const [name, , why] = analyze(a);
  $("grid").style.setProperty("--rows", a.rows.length);
  rhythm();
  const agents = names.map((_, i) => a.events.filter((e) => e.a === i).length);
  $("crewTitle").textContent = a.n
    ? ["Codex", "Antigravity", "Claude Code"][
        peak([sum(agents.slice(0, 3)), agents[3], agents[4]])
      ] + " led the way."
    : "No activity.";
  $("crewCopy").textContent =
    num(a.n) +
    " recorded interactions. Cloud counts turn starts. The other sources count user inputs.";
  compare(a);
  $("crew").innerHTML = agents
    .map((v, i) =>
      !v
        ? ""
        : '<div class="row spread"><span>' +
          names[i] +
          "</span><b>" +
          num(v) +
          '</b></div><div class=bar><i style="background:' +
          colors[i] +
          ";width:" +
          (100 * v) / (a.n || 1) +
          '%"></i></div>',
    )
    .join("");
  $("recordN").textContent = best.n + " interactions";
  $("recordTitle").textContent = a.n
    ? "@month@ " + best.d + " was your busiest day."
    : "No recorded activity.";
  $("recordText").textContent = a.n
    ? "Your busiest hour that day started at " +
      pad(peak(best.cells)) +
      ":00, with " +
      Math.max(...best.cells) +
      " interactions."
    : "";
  $("chart").innerHTML = a.rows
    .map(
      (r) =>
        '<i title="@short@ ' +
        r.d +
        " · " +
        r.n +
        ' interactions" style="height:' +
        (100 * r.n) / (best.n || 1) +
        "%;background:" +
        (r === best ? "#6049b7" : "#b2a4d9") +
        '"></i>',
    )
    .join("");
  $("axis").innerHTML =
    "<small>@short@ " +
    lo +
    "</small>" +
    (lo !== hi ? "<small>@short@ " + hi + "</small>" : "");
  $("identity").textContent = name;
  $("why").textContent =
    name === "The All-Rounder"
      ? num(a.n) +
        " interactions across " +
        a.active +
        " active days, with a " +
        a.longest +
        "-day streak."
      : why;
  card();
}
function card() {
  const c = $("card").getContext("2d"),
    a = current;
  c.fillStyle = "#11122f";
  c.fillRect(0, 0, 1080, 1350);
  c.imageSmoothingEnabled = false;
  c.save();
  c.scale(3, 3);
  sky(c, 360, 220);
  c.restore();
  function text(s, y, size, color = "white", x = 540, font = "Pixel") {
    c.fillStyle = color;
    c.textAlign = "center";
    c.font = (font === "Pixel" ? "" : "700 ") + size + "px " + font;
    c.fillText(s, x, y, 980);
  }
  text(
    "CODEMON   /   " + period(lo, hi).toUpperCase(),
    100,
    34,
    "#88f6cf",
    540,
    "Jakarta",
  );
  text($("identity").textContent, 777, 148);
  text(num(a.n), 920, 94, "#88f6cf", 285);
  text(dur(a.time), 920, 94, "#88f6cf", 795);
  text("interactions", 971, 32, "white", 285, "Jakarta");
  text("estimated activity", 971, 32, "white", 795, "Jakarta");
  a.totals.forEach((v, i) => {
    let h = 4 + (122 * v) / (Math.max(...a.totals) || 1);
    c.fillStyle = i === peak(a.totals) ? "#88f6cf" : "#ac9ded";
    c.fillRect(76 + i * 39, 1155 - h, 31, h);
  });
  text(a.active + " active days   /   " + a.longest + " day streak", 1225, 46);
  text(
    "codemon.io    •    @month@ @year@",
    1300,
    26,
    "#c0bbdc",
    540,
    "Jakarta",
  );
}
$("save").onclick = () => {
  const link = document.createElement("a");
  link.download = "Codemon-@short@-" + lo + "-" + hi + ".png";
  link.href = $("card").toDataURL();
  link.click();
};
// The camera follows the wagon. Planted hooves travel left at road speed,
// then swing forward off the ground in a four-beat walk.
const roadSpeed = 76;
function hoofPosition(t, offset, front) {
  const period = 1.04,
    stance = 0.62;
  const phase = (t / period + 1 - offset) % 1;
  const stride = roadSpeed * period * stance;
  if (phase < stance) return [stride / 2 - phase * period * roadSpeed, 0];
  const swing = (phase - stance) / (1 - stance);
  return [
    stride * (swing * swing * (3 - 2 * swing) - 0.5),
    (front ? 19 : 14) * Math.sin(Math.PI * swing) ** 2,
  ];
}

function walkHorse(ctx, t, y, hips, outline, coat, shade) {
  // Far hind, far fore, near hind, near fore. Draw far legs behind near legs.
  hips.forEach((hip, i) => {
    const front = i % 2 === 1;
    const [dx, lift] = hoofPosition(t, i / 4, front);
    const x = hip + dx - (front ? 4 : 10);
    const sole = y + (i < 2 ? 62 : 66) - lift;
    const knee = hip + dx * 0.5 + (front ? 4 + lift * 0.8 : -9 - lift * 0.35);
    const joint = y + 24 - lift * 0.35;
    const snap = (n) => Math.round(n / 2) * 2;
    function stroke(color, width, ...points) {
      ctx.strokeStyle = color;
      ctx.lineWidth = width;
      ctx.lineJoin = ctx.lineCap = "round";
      ctx.beginPath();
      for (const [a, b] of points) ctx.lineTo(snap(a), snap(b));
      ctx.stroke();
    }
    const upper = [
      [hip, y - 5],
      [knee, joint],
    ];
    const lower = [
      [knee, joint],
      [x - 2, sole - 17],
      [x, sole - 8],
    ];
    stroke(outline, 21, ...upper);
    stroke(outline, 16, ...lower);
    const color = i < 2 ? shade : coat;
    stroke(color, 14, ...upper);
    stroke(color, 9, ...lower);
    stroke(i < 2 ? "#b49a86" : "#e1ccb7", 9, [x - 2, sole - 16], [x, sole - 9]);
    // A flat sole and a short toe pointing in the direction of travel.
    ctx.fillStyle = "#473632";
    ctx.fillRect(snap(x) - 8, snap(sole) - 10, 18, 10);
    ctx.fillRect(snap(x) + 10, snap(sole) - 6, 4, 6);
    ctx.fillStyle = "#92796b";
    ctx.fillRect(snap(x) - 4, snap(sole) - 8, 10, 4);
  });
}

function drawCaravan(ctx, image, t) {
  ctx.save();
  ctx.drawImage(image, 0, 0);
  ctx.fillStyle = "#f8f3ea";
  ctx.fillRect(0, 264, 1200, 116);
  ctx.fillRect(687, 257, 174, 8);
  ctx.fillRect(920, 249, 180, 16);
  // Restore the undercarriage, tails and hindquarters above the trail.
  ctx.drawImage(image, 48, 264, 365, 77, 48, 264, 365, 77);
  for (const [x, w, h] of [
    [414, 39, 38],
    [652, 35, 28],
    [889, 31, 20],
  ]) {
    ctx.drawImage(image, x, 264, w, h, x, 264, w, h);
  }
  for (let i = 0; i < 47; i++) {
    const x = (((i * 173 - t * roadSpeed) % 1200) + 1200) % 1200;
    const y = 329 + Math.sin(i * 13) * 8 - 0.012 * x;
    ctx.fillStyle = ["#dabb93", "#dfd3bc", "#c6b597"][i % 3];
    ctx.fillRect(Math.round(x), Math.round(y), 7 + (i % 6) * 3, 4);
  }
  for (const x of [101, 259, 533, 771, 1007]) {
    ctx.fillStyle = "#965b3428";
    ctx.beginPath();
    ctx.ellipse(
      x,
      x < 300 ? 340 : 348 - x * 0.032,
      x < 300 ? 45 : 90,
      6,
      0,
      0,
      Math.PI * 2,
    );
    ctx.fill();
  }
  for (const x of [101, 259]) {
    ctx.save();
    ctx.translate(x, 294);
    ctx.rotate((t * roadSpeed) / 43);
    ctx.beginPath();
    ctx.arc(0, 0, 38, 0, Math.PI * 2);
    ctx.clip();
    ctx.drawImage(image, -x, -294);
    ctx.restore();
  }
  walkHorse(ctx, t, 264, [509, 568, 480, 586], "#493937", "#695758", "#574747");
  walkHorse(
    ctx,
    t + 0.17,
    257,
    [744, 805, 714, 828],
    "#56372c",
    "#9a5e40",
    "#774332",
  );
  walkHorse(
    ctx,
    t + 0.33,
    249,
    [978, 1040, 946, 1063],
    "#594440",
    "#d6c2b6",
    "#938078",
  );
  for (let i = 0; i < 9; i++) {
    const age = (t * 1.6 + i / 9) % 1;
    ctx.fillStyle = "rgba(178,135,86," + 0.53 * (1 - age) + ")";
    ctx.fillRect(
      Math.round(65 - age * 67),
      Math.round(329 - age * (26 + (i % 3) * 12)),
      9,
      5,
    );
  }
  ctx.restore();
}

function animateCaravan() {
  const image = document.querySelector(".caravan");
  const motion = matchMedia("(prefers-reduced-motion: reduce)");
  const canvas = document.createElement("canvas");
  canvas.width = 1200;
  canvas.height = 380;
  canvas.className = "caravan-motion";
  canvas.setAttribute("aria-hidden", "true");
  const ctx = canvas.getContext("2d");
  if (!ctx) return;
  image.after(canvas);
  let visible = false,
    timer;
  function update() {
    clearInterval(timer);
    image.style.opacity = motion.matches ? "1" : "0";
    canvas.hidden = motion.matches;
    if (motion.matches || !visible || document.hidden) return;
    const draw = () => {
      const t = performance.now() / 1000;
      ctx.setTransform(1, 0, 0, 1, 0, 0);
      ctx.clearRect(0, 0, 1200, 380);
      drawCaravan(ctx, image, t);
    };
    draw();
    timer = setInterval(draw, 1000 / 24);
  }
  motion.addEventListener("change", update);
  document.addEventListener("visibilitychange", update);
  new IntersectionObserver(([entry]) => {
    visible = entry.isIntersecting;
    update();
  }).observe(image);
}
document
  .querySelector(".caravan")
  .decode()
  .then(animateCaravan)
  .catch(() => {});

// SLIDESHOW
$("movie").onclick = async () => {
  const button = $("movie");
  const label = button.textContent;
  button.disabled = true;
  button.textContent = "Preparing GIF…";
  try {
    await document.fonts.ready;
    await document.querySelector(".caravan").decode();
    const link = document.createElement("a");
    link.download = "Codemon-@month@.gif";
    link.href = URL.createObjectURL(await slideshow());
    link.click();
    setTimeout(() => URL.revokeObjectURL(link.href), 60000);
  } catch {
    alert(
      "Could not generate the slideshow. Try opening the file in a desktop browser.",
    );
  } finally {
    button.disabled = false;
    button.textContent = label;
  }
};

if (unavailable.length)
  $("sources").append(
    "Unavailable during generation · " + unavailable.join(", "),
  );
story();
document.fonts.ready.then(card);
