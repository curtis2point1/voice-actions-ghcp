// The reply page's scroll from the D-pad's left and right (AO-12), for mac/test/visual.sh: a live
// page in headless Chrome, driven over the DevTools protocol with Node's own WebSocket (standard
// library only), and the presses posted to the server as the listener posts them (POST /scroll, and
// POST /page for up and down). --dump-dom can't do this: it dumps once the page loads, and the scroll
// needs the page's status stream open.
//
//   node reply-scroll.mjs <chrome> <profile dir> <server port> <session> <reply file>
//
// It opens the reply page first (POST /page reply); <session>'s reply file must be a reply long
// enough to scroll a few screens. Prints one "<step>: <result>" line per step, for the test to
// compare; it rewrites the reply file to a short one for the last steps.
import { spawn } from 'node:child_process';
import fs from 'node:fs';
import path from 'node:path';

const [chrome, profile, port, session, replyFile] = process.argv.slice(2);
const base = `http://127.0.0.1:${port}`;
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
const out = (step, result) => console.log(`${step}: ${result}`);

async function post(where, body) {
  const res = await fetch(`${base}/${where}`, { method: 'POST', body });
  return (await res.text()).trim();
}
const page = (body) => post('page', body);
const scroll = (body) => post('scroll', body);

const browser = spawn(chrome, ['--headless', '--disable-gpu', `--user-data-dir=${profile}`,
  '--remote-debugging-port=0', '--window-size=1200,800', `${base}/?session=${session}`],
  { stdio: 'ignore' });
const deadline = setTimeout(() => { console.log('timeout: 40 s'); browser.kill(); process.exit(1); }, 40000);

let ws, id = 0;
const waiting = new Map();
async function connect() {
  const file = path.join(profile, 'DevToolsActivePort');
  for (let i = 0; i < 200 && !fs.existsSync(file); i++) await sleep(50);
  const devPort = fs.readFileSync(file, 'utf8').split('\n')[0];
  let target;
  for (let i = 0; i < 100 && !target; i++) {
    const list = await (await fetch(`http://127.0.0.1:${devPort}/json/list`)).json();
    target = list.find((t) => t.type === 'page' && t.url.startsWith(base));
    if (!target) await sleep(50);
  }
  ws = new WebSocket(target.webSocketDebuggerUrl);
  ws.onmessage = (e) => {
    const msg = JSON.parse(e.data);
    if (waiting.has(msg.id)) { waiting.get(msg.id)(msg); waiting.delete(msg.id); }
  };
  await new Promise((r) => { ws.onopen = r; });
}
function evaluate(expression) {
  return new Promise((resolve) => {
    const n = ++id;
    waiting.set(n, (msg) => resolve(msg.result?.result?.value));
    ws.send(JSON.stringify({ id: n, method: 'Runtime.evaluate', params: { expression, returnByValue: true } }));
  });
}
// The page's state: its page, the reply's edge as sent to the server, its scroll and sizes.
const state = () => evaluate(`(() => {
  const b = document.getElementById("reply-body"), s = getComputedStyle(b);
  return { page: document.getElementById("page").dataset.page, edge: document.getElementById("reply").dataset.edge,
    top: b.scrollTop, client: b.clientHeight, line: parseFloat(s.lineHeight) || 1.2 * parseFloat(s.fontSize) || 16 };
})()`);
// until <test>: the state once test passes, within 3 s, or the last one; then a pause for the
// page's edge to reach the server.
async function until(test) {
  let s;
  for (let i = 0; i < 60; i++) {
    s = await state();
    if (s && test(s)) break;
    await sleep(50);
  }
  await sleep(200);
  return s;
}
// settled <from>: the state once the reply has moved from <from>'s top and stopped (the same top
// over 150 ms), within 3 s, with every top seen on the way, for the glide.
async function settled(from) {
  const seen = [];
  let s, last, still = 0;
  for (let i = 0; i < 300; i++) {
    s = await state();
    seen.push(s.top);
    if (s.top !== from.top && s.top === last) { if (++still >= 15) break; } else still = 0;
    last = s.top;
    await sleep(10);
  }
  return { s, seen };
}
// glided <from> <to> <seen>: whether a top strictly between the two was seen on the way.
const glided = (from, to, seen) => seen.some((t) => Math.min(from, to) + 1 < t && t < Math.max(from, to) - 1);
const lines = (by, line) => Math.round(Math.abs(by) / line * 10) / 10;

try {
  await page('reply');
  await connect();
  // The reply opens at its top (Curtis, 2026-11-17, 20:39; at its end before).
  let s = await until((s) => s.page === 'reply' && s.edge === 'top');
  out('opened', `${s.page} ${s.edge}`);
  const line = s.line;

  // One left press: five lines down, gliding.
  let before = s;
  let answer = await scroll('left');
  let { s: after, seen } = await settled(before);
  out('left', `${answer} ${after.page} ${after.edge}`);
  const by = after.top - before.top;
  out('left by', Math.abs(by - 5 * line) <= 1 && by < before.client ? 'five lines'
    : `${by} px, want ${5 * line} of ${before.client}`);
  out('left glides', glided(before.top, after.top, seen) ? 'yes' : `no: ${seen.join(' ')}`);

  before = after;
  answer = await scroll('right');
  ({ s: after } = await settled(before));
  out('right', `${answer} ${after.page} ${after.edge}`);

  // At the top, right moves nothing and changes no page.
  before = after;
  answer = await scroll('right');
  await sleep(400);
  s = await state();
  out('right at the top', `${answer} ${s.page} ${s.top === before.top ? 'unmoved' : 'moved'}`);

  // Three quick presses add up to fifteen lines.
  before = s;
  const quick = [await scroll('left'), await scroll('left'), await scroll('left')];
  ({ s: after } = await settled(before));
  out('three quick lefts', `${quick.join(' ')}, ${lines(after.top - before.top, line)} lines`);

  // The press after the one that reaches the top, sent while that one still glides, finds the top.
  before = after;
  const ups = [await scroll('right'), await scroll('right')];
  await sleep(150);
  ups.push(await scroll('right'));
  await sleep(250);
  answer = await scroll('right');
  ({ s: after } = await settled(before));
  out('the press after the top', `${ups.join(' ')}, then ${answer} ${after.page} ${after.edge}`);

  // Up and down still switch page on the reply page.
  answer = await page('up');
  s = await until((s) => s.page !== 'reply');
  out('up', `${answer} ${s.page}`);
  await page('reply');
  s = await until((s) => s.page === 'reply' && s.edge === 'top');
  answer = await page('down');
  s = await until((s) => s.page !== 'reply');
  out('down', `${answer} ${s.page}`);
  await page('reply');
  s = await until((s) => s.page === 'reply' && s.edge === 'top');

  // At the end, left moves nothing and changes no page.
  await evaluate('(() => { const b = document.getElementById("reply-body"); b.scrollTop = b.scrollHeight; })()');
  s = await until((s) => s.edge === 'end');
  before = s;
  answer = await scroll('left');
  await sleep(400);
  s = await state();
  out('left at the end', `${answer} ${s.page} ${s.top === before.top ? 'unmoved' : 'moved'}`);

  // On another page, left and right are the tab walk's.
  await page('summary');
  s = await until((s) => s.page === 'summary');
  out('right on the summary page', `${await scroll('right')} ${s.page}`);
  await page('reply');
  s = await until((s) => s.page === 'reply' && s.edge === 'top');

  // A view whose tab has no sidebar row shows "Not a Claude Code tab" on the reply page too: left
  // and right walk the tabs there, as on the spoken and summary pages.
  const view = await evaluate('spokenSession');
  await evaluate('spokenSession = "supa-no-row"; markFront()');
  s = await until((s) => s.edge === 'norow');
  out('no row', `${s.page} ${s.edge} ${await scroll('right')} ${await scroll('left')}`);
  await evaluate(`spokenSession = ${JSON.stringify(view)}; markFront()`);
  s = await until((s) => s.edge === 'top');
  out('row back', `${s.edge} ${await scroll('right')}`);

  const tmp = `${replyFile}.tmp`;
  fs.writeFileSync(tmp, JSON.stringify({ start: 1763150001, title: 'Short', markdown: 'One short line.' }));
  fs.renameSync(tmp, replyFile);
  s = await until((s) => s.edge === 'both');
  out('short', `${s.page} ${s.edge}`);
  const shortRight = await scroll('right'), shortLeft = await scroll('left');
  await sleep(300);
  s = await state();
  out('short presses', `${shortRight} ${shortLeft} ${s.page}`);
} finally {
  clearTimeout(deadline);
  ws?.close();
  browser.kill();
}
