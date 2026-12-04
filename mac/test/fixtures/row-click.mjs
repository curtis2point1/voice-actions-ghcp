// A click on a sidebar row (specs/mac-visual-mobile.md), for mac/test/visual.sh: a live page in
// headless Chrome, driven over the DevTools protocol with Node's own WebSocket (standard library
// only), as reply-scroll.mjs is. The click is a real mouse press and release at the row's middle,
// so the page's own handler posts it (POST /focus); the test reads what reached its stand-in
// listener.
//
//   node row-click.mjs <chrome> <profile dir> <server port> <session> <tab ID>
//
// The window's page must be one with the sidebar (not status). Prints "row: <its cursor>" once the
// row is drawn, then "clicked: <tab ID>", or "row: none" when it never is.
import { spawn } from 'node:child_process';
import fs from 'node:fs';
import path from 'node:path';

const [chrome, profile, port, session, tab] = process.argv.slice(2);
const base = `http://127.0.0.1:${port}`;
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

const browser = spawn(chrome, ['--headless', '--disable-gpu', `--user-data-dir=${profile}`,
  '--remote-debugging-port=0', '--window-size=1920,1080', `${base}/?session=${session}`],
  { stdio: 'ignore' });
const deadline = setTimeout(() => { console.log('timeout: 30 s'); browser.kill(); process.exit(1); }, 30000);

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
function send(method, params) {
  return new Promise((resolve) => {
    const n = ++id;
    waiting.set(n, resolve);
    ws.send(JSON.stringify({ id: n, method, params }));
  });
}
const evaluate = async (expression) =>
  (await send('Runtime.evaluate', { expression, returnByValue: true })).result?.result?.value;

try {
  await connect();
  // The row's middle and cursor, once it is drawn with a size, within 5 s.
  let row;
  for (let i = 0; i < 100 && !row; i++) {
    row = await evaluate(`(() => {
      const r = document.querySelector('#sidebar-frame .tab[data-tab="${tab}"]');
      if (!r) return null;
      const b = r.getBoundingClientRect();
      return b.width && b.height ? { x: b.x + b.width / 2, y: b.y + b.height / 2, cursor: getComputedStyle(r).cursor } : null;
    })()`);
    if (!row) await sleep(50);
  }
  if (!row) {
    console.log('row: none');
  } else {
    console.log(`row: ${row.cursor}`);
    for (const type of ['mousePressed', 'mouseReleased']) {
      await send('Input.dispatchMouseEvent', { type, x: row.x, y: row.y, button: 'left', clickCount: 1 });
    }
    await sleep(500);   // the page's POST
    console.log(`clicked: ${tab}`);
  }
} finally {
  clearTimeout(deadline);
  ws?.close();
  browser.kill();
}
