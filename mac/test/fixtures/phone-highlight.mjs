// The spoken word's highlight in the phone layout (specs/mac-visual-mobile.md; VA-50), for
// mac/test/visual.sh: a live page in headless Chrome at 412x915 as a mobile device, as phone-view.mjs
// sets it, driven over the DevTools protocol with Node's own WebSocket (standard library only). The
// page is moved to its spoken view, and the marked word read twice, 1.5 s apart.
//
//   node phone-highlight.mjs <chrome> <profile dir> <server port> <session>
//
// <session>'s summary must be playing (run/playing.json) with a length of several seconds still to
// go. Prints "highlight: <the view> <the first word's index> <the second's> <moving|still>".
import { spawn } from 'node:child_process';
import fs from 'node:fs';
import path from 'node:path';

const [chrome, profile, port, session] = process.argv.slice(2);
const base = `http://127.0.0.1:${port}`;
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
const WIDTH = 412, HEIGHT = 915;

const browser = spawn(chrome, ['--headless', '--disable-gpu', `--user-data-dir=${profile}`,
  '--remote-debugging-port=0', `--window-size=${WIDTH},${HEIGHT}`, `${base}/?session=${session}`],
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
const word = () => evaluate('document.getElementById("spoken-text").dataset.word ?? "none"');

try {
  await connect();
  await send('Emulation.setDeviceMetricsOverride', { width: WIDTH, height: HEIGHT, deviceScaleFactor: 1, mobile: true });
  await send('Page.reload', {});
  await sleep(300);
  // The spoken view, once a word is marked, within 5 s.
  let first = 'none';
  for (let i = 0; i < 100 && first === 'none'; i++) {
    await evaluate('document.getElementById("page").scrollTo({ left: document.getElementById("spoken").offsetLeft })');
    first = await word();
    if (first === 'none') await sleep(50);
  }
  await sleep(800);   // the scroll settled and the view reported
  first = await word();
  await sleep(1500);
  const second = await word();
  const view = await evaluate('document.getElementById("page").dataset.view || "none"');
  console.log(`highlight: ${view} ${first} ${second} ${Number(second) > Number(first) ? 'moving' : 'still'}`);
} finally {
  clearTimeout(deadline);
  ws?.close();
  browser.kill();
}
