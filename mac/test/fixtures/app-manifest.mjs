// The page as an installed app (specs/mac-visual-mobile.md, step 9), for mac/test/visual.sh: a live
// page in headless Chrome asked, over the DevTools protocol with Node's own WebSocket (standard
// library only), as row-click.mjs does, for the manifest it found and what would stop an install.
// 127.0.0.1 is a secure context, so Chrome's install checks run as they would on https.
//
//   node app-manifest.mjs <chrome> <profile dir> <server port>
//
// Prints "manifest: <its URL's path> <its parse errors' count>", then "installable: yes" or
// "installable: <each error's id>".
import { spawn } from 'node:child_process';
import fs from 'node:fs';
import path from 'node:path';

const [chrome, profile, port] = process.argv.slice(2);
const base = `http://127.0.0.1:${port}`;
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

const browser = spawn(chrome, ['--headless', '--disable-gpu', `--user-data-dir=${profile}`,
  '--remote-debugging-port=0', '--window-size=1920,1080', `${base}/`], { stdio: 'ignore' });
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

try {
  await connect();
  // The page loaded first, within 10 s: Chrome 157's Page.getAppManifest asked earlier never answered.
  for (let i = 0; i < 200; i++) {
    const state = (await send('Runtime.evaluate', { expression: 'document.readyState', returnByValue: true }))
      .result?.result?.value;
    if (state === 'complete') break;
    await sleep(50);
  }
  // The install checks (they fetch the manifest's icon), retried for a moment while they run.
  let errors;
  for (let i = 0; i < 20; i++) {
    errors = (await send('Page.getInstallabilityErrors', {})).result?.installabilityErrors;
    if (errors && errors.length === 0) break;
    await sleep(250);
  }
  const manifest = (await send('Page.getAppManifest', {})).result;
  console.log(`manifest: ${manifest?.url ? new URL(manifest.url).pathname : 'none'} ${manifest?.errors?.length ?? '-'}`);
  for (const e of manifest?.errors ?? []) console.log(`  manifest error: ${e.message}`);
  console.log(`installable: ${!errors ? 'unknown' : errors.length ? errors.map((e) => e.errorId).join(' ') : 'yes'}`);
} finally {
  clearTimeout(deadline);
  ws?.close();
  browser.kill();
}
