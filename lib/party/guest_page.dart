/// Сторінка, яку гості відкривають у браузері телефона (за QR-кодом).
/// Самодостатня: без зовнішніх скриптів і шрифтів, працює в локальній мережі без інтернету.
const guestPageHtml = r'''<!doctype html>
<html lang="uk">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1, viewport-fit=cover">
<meta name="theme-color" content="#121016">
<title>Pulse · Вечірка</title>
<style>
:root{--bg:#0e0d12;--card:#1a1820;--card2:#24212c;--text:#f3f1f8;--text2:#a9a4b6;--text3:#6f6a7c;--accent:#8b7cff;--ok:#4fd18b;--bad:#ff6b7a}
*{box-sizing:border-box;-webkit-tap-highlight-color:transparent}
body{margin:0;background:var(--bg);color:var(--text);font:15px/1.4 system-ui,-apple-system,"Segoe UI",Roboto,sans-serif;padding-bottom:env(safe-area-inset-bottom)}
header{padding:20px 16px 8px;background:linear-gradient(180deg,#2a2342,var(--bg))}
h1{margin:0;font-size:24px;letter-spacing:-.4px}
.sub{color:var(--text2);font-size:13px;margin-top:2px}
.now{display:flex;gap:12px;align-items:center;background:var(--card);border-radius:16px;padding:12px;margin:14px 0 4px}
.now img,.cov{width:56px;height:56px;border-radius:10px;object-fit:cover;background:var(--card2);flex:none}
.cov{width:44px;height:44px;border-radius:8px;display:flex;align-items:center;justify-content:center;color:var(--text3)}
.eq{display:inline-flex;gap:2px;align-items:flex-end;height:12px;margin-right:6px}
.eq i{width:3px;background:var(--accent);animation:b 1s infinite ease-in-out}
.eq i:nth-child(2){animation-delay:.2s}.eq i:nth-child(3){animation-delay:.4s}
@keyframes b{0%,100%{height:3px}50%{height:12px}}
.t{font-weight:600;white-space:nowrap;overflow:hidden;text-overflow:ellipsis}
.a{color:var(--text2);font-size:13px;white-space:nowrap;overflow:hidden;text-overflow:ellipsis}
.grow{flex:1;min-width:0}
nav{position:sticky;top:0;z-index:5;display:flex;gap:6px;padding:10px 16px;background:var(--bg)}
nav button{flex:1;border:0;border-radius:20px;padding:9px 0;background:var(--card);color:var(--text2);font:600 14px system-ui}
nav button.on{background:var(--accent);color:#fff}
main{padding:0 16px 90px}
input{width:100%;border:0;border-radius:14px;padding:13px 14px;background:var(--card);color:var(--text);font-size:16px;outline:none;margin-bottom:10px}
input:focus{box-shadow:0 0 0 2px var(--accent)}
.row{display:flex;gap:12px;align-items:center;padding:8px 4px;border-radius:12px}
.row+.row{border-top:1px solid #ffffff0a}
.add{border:0;border-radius:18px;padding:8px 14px;background:var(--card2);color:var(--text);font:600 13px system-ui;flex:none}
.add:active{transform:scale(.96)}
.add.done{background:transparent;color:var(--ok)}
.add[disabled]{opacity:.45}
.by{font-size:11px;color:var(--accent);margin-top:1px}
.st{font-size:12px;flex:none}
.pending{color:#ffc65c}.queued{color:var(--accent)}.played{color:var(--text3)}.rejected{color:var(--bad)}
.empty{color:var(--text3);text-align:center;padding:40px 10px}
#toast{position:fixed;left:16px;right:16px;bottom:calc(16px + env(safe-area-inset-bottom));background:#2d2a36;color:var(--text);padding:13px 16px;border-radius:14px;box-shadow:0 8px 30px #0008;transform:translateY(150%);transition:transform .25s;z-index:20}
#toast.show{transform:none}
#toast.err{background:#4a2129}
.dlg{position:fixed;inset:0;background:#000a;display:flex;align-items:center;justify-content:center;padding:24px;z-index:30}
.dlg div{background:var(--card);border-radius:20px;padding:22px;width:100%;max-width:360px}
.dlg h2{margin:0 0 6px;font-size:20px}
.dlg p{margin:0 0 14px;color:var(--text2);font-size:14px}
.dlg button{width:100%;border:0;border-radius:14px;padding:13px;background:var(--accent);color:#fff;font:600 15px system-ui}
.note{font-size:12px;color:var(--text3);margin:6px 2px 12px}
</style>
</head>
<body>
<header>
  <h1 id="party">Вечірка</h1>
  <div class="sub" id="rules"></div>
  <div class="now" id="now" hidden>
    <img id="nowCover" alt="">
    <div class="grow"><div class="t" id="nowT"></div><div class="a" id="nowA"></div></div>
  </div>
</header>
<nav>
  <button data-tab="search" class="on">Пошук</button>
  <button data-tab="queue">Черга</button>
  <button data-tab="mine">Мої</button>
</nav>
<main>
  <section id="search">
    <input id="q" type="search" placeholder="Назва або виконавець" autocomplete="off">
    <div id="results"></div>
  </section>
  <section id="queue" hidden></section>
  <section id="mine" hidden></section>
</main>
<div id="toast"></div>

<script>
const $ = s => document.querySelector(s);
const el = (tag, cls, text) => { const e = document.createElement(tag); if (cls) e.className = cls; if (text != null) e.textContent = text; return e; };
let gid = localStorage.getItem('pulse.gid');
if (!gid) { gid = Array.from(crypto.getRandomValues(new Uint8Array(12)), b => (b % 36).toString(36)).join(''); localStorage.setItem('pulse.gid', gid); }
let gname = localStorage.getItem('pulse.name') || '';
let state = null, requested = new Set();

function api(path, opts = {}) {
  opts.headers = Object.assign({'x-guest': gid, 'x-guest-name': encodeURIComponent(gname)}, opts.headers || {});
  return fetch('/api/' + path, opts).then(r => r.json());
}
function toast(msg, err) {
  const t = $('#toast'); t.textContent = msg; t.className = 'show' + (err ? ' err' : '');
  clearTimeout(toast.h); toast.h = setTimeout(() => t.className = '', 3200);
}
function fmt(ms) { const s = Math.round(ms / 1000); return Math.floor(s / 60) + ':' + String(s % 60).padStart(2, '0'); }
function cover(song) {
  if (song.cover) { const i = el('img', 'cov'); i.loading = 'lazy'; i.src = '/cover/' + song.id; return i; }
  return el('div', 'cov', '♪');
}
function songRow(song, right) {
  const r = el('div', 'row'); r.append(cover(song));
  const g = el('div', 'grow'); g.append(el('div', 't', song.title), el('div', 'a', (song.artist || 'Невідомий виконавець') + (song.ms ? ' · ' + fmt(song.ms) : '')));
  if (song.by) g.append(el('div', 'by', 'замовив(ла) ' + song.by));
  r.append(g); if (right) r.append(right); return r;
}

function askName() {
  const d = el('div', 'dlg'); const box = el('div');
  box.append(el('h2', null, 'Як вас звати?'), el('p', null, 'Ім\'я побачать ведучий та інші гості біля ваших замовлень.'));
  const i = el('input'); i.placeholder = 'Ім\'я'; i.maxLength = 24; i.value = gname;
  const b = el('button', null, 'Далі');
  const go = () => { gname = i.value.trim() || 'Гість'; localStorage.setItem('pulse.name', gname); d.remove(); refresh(); search(); };
  b.onclick = go; i.onkeydown = e => { if (e.key === 'Enter') go(); };
  box.append(i, b); d.append(box); document.body.append(d); setTimeout(() => i.focus(), 50);
}

function renderState() {
  if (!state) return;
  $('#party').textContent = state.party || 'Вечірка';
  document.title = 'Pulse · ' + (state.party || 'Вечірка');
  const rules = [];
  if (state.limit > 0) rules.push('до ' + state.limit + ' треків у черзі від гостя');
  if (state.approval) rules.push('замовлення схвалює ведучий');
  $('#rules').textContent = rules.length ? 'Правила: ' + rules.join(' · ') : 'Замовляйте треки з бібліотеки ведучого';
  const n = state.now;
  $('#now').hidden = !n;
  if (n) {
    $('#nowT').textContent = n.title;
    const a = $('#nowA'); a.textContent = '';
    if (n.playing) { const eq = el('span', 'eq'); eq.append(el('i'), el('i'), el('i')); a.append(eq); }
    a.append(document.createTextNode(n.artist || 'Невідомий виконавець'));
    const img = $('#nowCover'); if (n.cover) { img.src = '/cover/' + n.id; img.hidden = false; } else img.hidden = true;
  }
  const q = $('#queue'); q.textContent = '';
  if (state.pending > 0) q.append(el('div', 'note', 'Ще ' + state.pending + ' замовлень чекають на схвалення ведучого'));
  if (!state.queue.length) q.append(el('div', 'empty', 'Черга порожня — замовте щось у «Пошуку»'));
  state.queue.forEach((s, i) => q.append(songRow(s, el('span', 'st', '#' + (i + 1)))));
  const m = $('#mine'); m.textContent = '';
  const labels = {pending: 'чекає', queued: 'у черзі', played: 'зіграно', rejected: 'відхилено'};
  if (!state.mine.length) m.append(el('div', 'empty', 'Ви ще нічого не замовили'));
  state.mine.forEach(s => {
    const r = songRow(s, el('span', 'st ' + s.status, labels[s.status] || s.status));
    if (s.note) r.querySelector('.grow').append(el('div', 'by', s.note));
    m.append(r);
  });
}

function refresh() { return api('state').then(s => { state = s; renderState(); }).catch(() => {}); }

let searchTimer;
function search() {
  const q = $('#q').value.trim();
  api('search?q=' + encodeURIComponent(q)).then(r => {
    const box = $('#results'); box.textContent = '';
    if (!q) box.append(el('div', 'note', 'Популярне'));
    if (!r.results.length) box.append(el('div', 'empty', 'Нічого не знайдено'));
    r.results.forEach(s => {
      const b = el('button', 'add', s.blocked ? 'Недоступно' : (requested.has(s.id) ? '✓' : '+ Замовити'));
      if (s.blocked) b.disabled = true;
      if (requested.has(s.id)) b.classList.add('done');
      b.onclick = () => order(s, b);
      box.append(songRow(s, b));
    });
  }).catch(() => toast('Немає зв\'язку з ведучим', true));
}
function order(s, b) {
  b.disabled = true;
  api('request', {method: 'POST', headers: {'content-type': 'application/json'}, body: JSON.stringify({song: s.id})})
    .then(r => {
      toast(r.message, !r.ok);
      if (r.ok) { requested.add(s.id); b.textContent = '✓'; b.classList.add('done'); refresh(); }
      else b.disabled = false;
    }).catch(() => { b.disabled = false; toast('Немає зв\'язку з ведучим', true); });
}

$('#q').addEventListener('input', () => { clearTimeout(searchTimer); searchTimer = setTimeout(search, 250); });
document.querySelectorAll('nav button').forEach(b => b.onclick = () => {
  document.querySelectorAll('nav button').forEach(x => x.classList.toggle('on', x === b));
  ['search', 'queue', 'mine'].forEach(id => $('#' + id).hidden = id !== b.dataset.tab);
  refresh();
});
setInterval(() => { if (!document.hidden) refresh(); }, 4000);
if (!gname) askName(); else { refresh(); search(); }
</script>
</body>
</html>
''';
