// The drawing engine of docs/visual. A plate is text (see README.md); this turns it into pictures.
const PLATES = [];
function plate(group, id, title, meta = {}) {
  const p = { group, id, title, src: (meta.src || '').split(/\s+/).filter(Boolean), doc: meta.doc, see: (meta.see || '').split(/\s+/).filter(Boolean), figs: [] };
  PLATES.push(p);
  const add = kind => (name, text) => { p.figs.push({ kind, name, text }); return api; };
  const api = { flow: add('flow'), seq: add('seq'), roll: add('roll') };
  return api;
}
const esc = s => String(s).replace(/[&<>"']/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' })[c]);
const lines = t => t.split('\n').map(l => l.trim()).filter(l => l && !l.startsWith('//'));
const textW = (s, px) => s.length * px * 0.56;

function parseFlow(text) {
  const nodes = {}, edges = [];
  for (const l of lines(text)) {
    let m = l.match(/^(\w+) (-?[\d.]+),(-?[\d.]+) (.+)$/);
    if (m) {
      let [, id, c, r, rest] = m, kind = 'box', to = null;
      rest = rest.replace(/ >([\w-]+)$/, (_, t) => (to = t, '')).replace(/ :(\w+)$/, (_, k) => (kind = k, ''));
      nodes[id] = { id, c: +c, r: +r, text: rest.split('|').map(s => s.trim()), kind, to };
      continue;
    }
    m = l.match(/^(\w+) (~?>) (\w+)(?: : (.*))?$/);
    if (!m) throw new Error('flow line: ' + l);
    edges.push({ a: m[1], b: m[3], dash: m[2] === '~>', text: m[4] || '' });
  }
  for (const e of edges) for (const k of [e.a, e.b]) if (!nodes[k]) throw new Error('no box ' + k);
  return { nodes, edges };
}
const CX = 226, CY = 112, NH = 54;
function border(n, tx, ty) {
  const dx = tx - n.x, dy = ty - n.y, s = Math.min(dx ? (n.w / 2 + (n.kind === 'ask' ? 15 : 5)) / Math.abs(dx) : 9e9, dy ? (n.h / 2 + 5) / Math.abs(dy) : 9e9);
  return [n.x + dx * s, n.y + dy * s];
}
function drawFlow(text) {
  const { nodes, edges } = parseFlow(text), ns = Object.values(nodes);
  for (const n of ns) {
    n.w = Math.min(174, Math.max(84, Math.max(...n.text.map((t, i) => textW(t, i ? 12 : 14))) + 24));
    n.h = NH + (n.text.length > 2 ? 14 * (n.text.length - 2) : 0);
    n.x = n.c * CX; n.y = n.r * CY;
  }
  const x0 = Math.min(...ns.map(n => n.x - n.w / 2)) - 34, x1 = Math.max(...ns.map(n => n.x + n.w / 2)) + 34;
  const y0 = Math.min(...ns.map(n => n.y)) - 62, y1 = Math.max(...ns.map(n => n.y)) + 62;
  let out = '', lab = [], low = y1, high = y0, wide = x1;
  edges.forEach((e, i) => {
    const a = nodes[e.a], b = nodes[e.b], back = edges.some(o => o.a === e.b && o.b === e.a);
    let d, mx, my, anchor = 'middle';
    if (a === b) {
      d = `M${a.x - 16},${a.y - a.h / 2 - 3} c-14,-30 46,-30 32,0`; mx = a.x; my = a.y - a.h / 2 - 30;
    } else {
      const dx = b.x - a.x, dy = b.y - a.y, L = Math.hypot(dx, dy), nx = -dy / L, ny = dx / L;
      const hits = n => { for (let k = 1; k < 40; k++) { const px = a.x + dx * k / 40, py = a.y + dy * k / 40; if (Math.abs(px - n.x) < n.w / 2 + 2 && Math.abs(py - n.y) < n.h / 2 + 2) return true; } return false; };
      const between = ns.some(n => n !== a && n !== b && hits(n));
      const off = back ? 11 : 0;
      if (between) {
        const bulge = Math.abs(dy) < 1 ? 62 + 18 * Math.abs(b.c - a.c) : 190, sgn = 1;
        low = Math.max(low, Math.max(a.y, b.y) + bulge / 2 + 40); high = Math.min(high, Math.min(a.y, b.y) - bulge / 2 - 40); wide = Math.max(wide, Math.abs(dy) < 1 ? 0 : (a.x + b.x) / 2 + 150);
        const qx = (a.x + b.x) / 2 + (Math.abs(dy) < 1 ? 0 : bulge * sgn), qy = (a.y + b.y) / 2 + (Math.abs(dy) < 1 ? (dx > 0 ? -bulge : bulge) : 0);
        const p = border(a, qx, qy), q = border(b, qx, qy);
        d = `M${p[0]},${p[1]} Q${qx},${qy} ${q[0]},${q[1]}`;
        mx = p[0] / 4 + qx / 2 + q[0] / 4; my = p[1] / 4 + qy / 2 + q[1] / 4 - (Math.abs(dy) < 1 && dx > 0 ? 6 : -14);
        if (Math.abs(dy) >= 1) { mx += 6; anchor = 'start'; }
      } else {
        const ox = nx * off, oy = ny * off, p = border(a, b.x, b.y), q = border(b, a.x, a.y);
        d = `M${p[0] + ox},${p[1] + oy} L${q[0] + ox},${q[1] + oy}`;
        mx = (p[0] + q[0]) / 2 + ox; my = (p[1] + q[1]) / 2 + oy;
        if (Math.abs(dy) < 1) my += back && oy > 0 ? 17 : -7;
        else if (Math.abs(dx) < 1) { const right = !back || ox > 0; mx += right ? 8 : -8; my += 4; anchor = right ? 'start' : 'end'; }
        else my += back ? (oy > 0 ? 12 : -4) : 4;
      }
    }
    out += `<path class="edge${e.dash ? ' dash' : ''}" data-i="${i}" d="${d}" marker-end="url(#tip)"/>`;
    if (e.text) {
      const parts = e.text.split('|').map(s => s.trim());
      parts.forEach((t, k) => { const yy = my + (k - (parts.length - 1)) * 14 + (Math.abs(a.y - b.y) >= 1 ? (parts.length - 1) * 7 : 0);
        const tw = textW(t, 13) + 4, lx = anchor === 'middle' ? mx - tw / 2 : anchor === 'start' ? mx - 2 : mx - tw + 2;
        lab.push(`<rect class="lb" x="${lx}" y="${yy - 12}" width="${tw}" height="15"/><text class="el" data-i="${i}" x="${mx}" y="${yy}" text-anchor="${anchor}">${esc(t)}</text>`); });
    }
  });
  const boxes = ns.map(n => {
    const { x, y, w, h, kind } = n, l = x - w / 2, t = y - h / 2;
    let s = '';
    if (kind === 'db') s = `<path class="nd db" d="M${l},${t + 7} a${w / 2},7 0 0 1 ${w},0 v${h - 14} a${w / 2},7 0 0 1 ${-w},0z"/><path class="rim" d="M${l},${t + 7} a${w / 2},7 0 0 0 ${w},0"/>`;
    else if (kind === 'state') s = `<rect class="nd state" x="${l}" y="${t}" width="${w}" height="${h}" rx="${h / 2}"/>`;
    else if (kind === 'ask') s = `<path class="nd ask" d="M${l - 10},${y} l16,${-h / 2} h${w - 12} l16,${h / 2} l-16,${h / 2} h${-(w - 12)}z"/>`;
    else if (kind === 'file') s = `<path class="nd file" d="M${l},${t} h${w - 14} l14,14 v${h - 14} h${-w}z"/><path class="rim" d="M${l + w - 14},${t} v14 h14"/>`;
    else if (kind === 'client') s = `<rect class="nd client" x="${l}" y="${t}" width="${w}" height="${h}" rx="4"/><path class="rim" d="M${l},${t + h - 7} h${w}"/>`;
    else if (kind === 'hot') s = `<rect class="nd hot" x="${l}" y="${t}" width="${w}" height="${h}" rx="3"/>`;
    else if (kind === 'stop') s = `<rect class="nd stop" x="${l}" y="${t}" width="${w}" height="${h}" rx="3"/>`;
    else s = `<rect class="nd" x="${l}" y="${t}" width="${w}" height="${h}" rx="3"/>`;
    const k = n.text.length, top = y - (k - 1) * 8 + (kind === 'db' ? 9 : 5);
    s += n.text.map((tx, i) => `<text class="${i ? 'ns' : 'nt'}" x="${x}" y="${top + i * 16}" text-anchor="middle">${esc(tx)}</text>`).join('');
    const go = n.to ? `<path class="go" d="M${l + w - 11},${t + 5} h6 v6 M${l + w - 5},${t + 5} l-7,7"/>` : '';
    return n.to ? `<a href="#${n.to}" class="lk" data-n="${n.id}">${s}${go}</a>` : `<g data-n="${n.id}">${s}</g>`;
  }).join('');
  return { w: wide - x0, h: low - high, box: `${x0} ${high} ${wide - x0} ${low - high}`, body: out + lab.join('') + boxes, steps: edges.map(e => ({ text: `${nodes[e.a].text[0]} → ${nodes[e.b].text[0]}${e.text ? ': ' + e.text.replace(/\|/g, ' ') : ''}`, on: [e.a, e.b] })) };
}
function drawSeq(text) {
  const L = lines(text), lanes = L[0].split('|').map(s => { const [k, v] = s.split('='); return { k: k.trim(), name: (v || k).trim() }; });
  const ix = Object.fromEntries(lanes.map((l, i) => [l.k, i])), GAP = Math.max(190, Math.min(300, 1080 / lanes.length)), X = i => 92 + i * GAP;
  let y = 74, body = '', steps = [], n = 0;
  for (const l of L.slice(1)) {
    let m;
    if ((m = l.match(/^== (.+)$/))) { body += `<line class="cut" x1="10" x2="${X(lanes.length - 1) + 82}" y1="${y - 6}" y2="${y - 6}"/><text class="cutt" x="14" y="${y - 12}">${esc(m[1])}</text>`; y += 34; continue; }
    if ((m = l.match(/^(\w+) \. (.+)$/))) {
      const x = X(ix[m[1]]), w = textW(m[2], 13) + 18;
      body += `<g class="edge act" data-i="${n}"><rect x="${x - w / 2}" y="${y - 18}" width="${w}" height="25" rx="3"/><text x="${x}" y="${y - 1}" text-anchor="middle">${esc(m[2])}</text></g>`;
      steps.push({ text: `${lanes[ix[m[1]]].name}: ${m[2]}`, on: [m[1]] }); n++; y += 42; continue;
    }
    m = l.match(/^(\w+) (~?>) (\w+) : (.+)$/);
    if (!m || !(m[1] in ix) || !(m[3] in ix)) throw new Error('seq line: ' + l);
    const a = X(ix[m[1]]), b = X(ix[m[3]]), s = b > a ? 1 : -1;
    body += `<path class="edge${m[2] === '~>' ? ' dash' : ''}" data-i="${n}" d="M${a},${y} L${b - s * 4},${y}" marker-end="url(#tip)"/><text class="el" data-i="${n}" x="${(a + b) / 2}" y="${y - 7}" text-anchor="middle">${esc(m[4])}</text>`;
    steps.push({ text: `${lanes[ix[m[1]]].name} → ${lanes[ix[m[3]]].name}: ${m[4]}`, on: [m[1], m[3]] }); n++; y += 42;
  }
  const W = X(lanes.length - 1) + 112, heads = lanes.map((l, i) => `<line class="life" x1="${X(i)}" x2="${X(i)}" y1="42" y2="${y - 18}"/><g data-n="${l.k}"><rect class="nd" x="${X(i) - 78}" y="6" width="156" height="36" rx="3"/><text class="nt" x="${X(i)}" y="29" text-anchor="middle">${esc(l.name)}</text></g>`).join('');
  return { w: W, h: y, box: `0 0 ${W} ${y}`, body: heads + body, steps };
}
function drawRoll(text) { // things tried in order: the first that fits wins
  const L = lines(text), W = 1040, w = W / L.length, steps = [];
  let body = `<path class="edge" d="M10,30 H${W + 8}" marker-end="url(#tip)"/>`;
  L.forEach((l, i) => { const [a, b] = l.split('|').map(s => s.trim());
    body += `<g class="cell" data-i="${i}"><rect x="${10 + i * w}" y="46" width="${w - 5}" height="76" rx="2"/><text class="nt" x="${10 + i * w + (w - 5) / 2}" y="${b ? 78 : 90}" text-anchor="middle">${esc(a)}</text>${b ? `<text class="ns" x="${10 + i * w + (w - 5) / 2}" y="100" text-anchor="middle">${esc(b)}</text>` : ''}</g>`;
    steps.push({ text: `${a}${b ? ': ' + b : ''}`, on: [] }); });
  return { w: W + 24, h: 136, box: `0 0 ${W + 24} 136`, body, steps };
}
const DRAW = { flow: drawFlow, seq: drawSeq, roll: drawRoll };
if (typeof module !== 'undefined') module.exports = { PLATES, plate, DRAW };
