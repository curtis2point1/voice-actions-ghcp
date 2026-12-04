// The phone layout (specs/mac-visual-mobile.md, decisions 13 and 15), for mac/test/visual.sh: a live
// page in headless Chrome at 412x915, taken as the Pixel 9 Pro XL's CSS size, driven over the DevTools protocol with
// Node's own WebSocket (standard library only), as reply-scroll.mjs is. The swipes are touch scroll
// gestures (Input.synthesizeScrollGesture); the page posts its own views.
//
//   node phone-view.mjs <chrome> <profile dir> <server port> <session> <page file>
//
// <session>'s summary should hold a wide mermaid diagram, and the window's page should be one other
// than reply, so a page change is seen. Prints one "<step>: <result>" line per step.
import { spawn } from 'node:child_process';
import fs from 'node:fs';
import path from 'node:path';

const [chrome, profile, port, session, pageFile] = process.argv.slice(2);
const base = `http://127.0.0.1:${port}`;
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
const out = (step, result) => console.log(`${step}: ${result}`);
const WIDTH = 412, HEIGHT = 915;
const pageNow = () => { try { return fs.readFileSync(pageFile, 'utf8').trim(); } catch (e) { return 'none'; } };

const browser = spawn(chrome, ['--headless', '--disable-gpu', `--user-data-dir=${profile}`,
  '--remote-debugging-port=0', `--window-size=${WIDTH},${HEIGHT}`, `${base}/?session=${session}`],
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
function send(method, params) {
  return new Promise((resolve) => {
    const n = ++id;
    waiting.set(n, resolve);
    ws.send(JSON.stringify({ id: n, method, params }));
  });
}
const evaluate = async (expression) =>
  (await send('Runtime.evaluate', { expression, returnByValue: true, awaitPromise: true })).result?.result?.value;
// until <expression>: its value once truthy, within 5 s, or the last one.
async function until(expression) {
  let value;
  for (let i = 0; i < 100; i++) {
    value = await evaluate(expression);
    if (value) break;
    await sleep(50);
  }
  return value;
}
const view = () => evaluate('document.getElementById("page").dataset.view || "none"');
// swipe [back]: one finger's swipe right to left across most of the screen (to the next view), or
// with back left to right (to the one before), then the snap settling.
async function swipe(back = false) {
  // Low on the screen, below the summary's diagram and table, which take a swipe over them themselves.
  await send('Input.synthesizeScrollGesture', { x: back ? 40 : WIDTH - 40, y: HEIGHT - 80,
    xDistance: (back ? 1 : -1) * (WIDTH - 80), yDistance: 0, gestureSourceType: 'touch', speed: 1200 });
  await sleep(700);
  return view();
}

// The phone's screen: Chrome clamps --window-size (412 wide came out 500x828), so the size is set
// with a device metrics override, as a mobile device, then the page loaded again at it.
async function screen(width, height) {
  await send('Emulation.setDeviceMetricsOverride', { width, height, deviceScaleFactor: 1, mobile: true });
}

try {
  await connect();
  await send('Emulation.setTouchEmulationEnabled', { enabled: true, maxTouchPoints: 1 });
  await screen(WIDTH, HEIGHT);
  await send('Page.reload', {});
  await sleep(300);
  await until('document.querySelector("#sidebar-frame .tab")');
  out('layout', await evaluate(`(() => {
    const page = document.getElementById("page");
    const order = [...page.children].filter((c) => c.offsetWidth > 0).sort((a, b) => a.offsetLeft - b.offsetLeft);
    return [innerWidth + "x" + innerHeight, matchMedia("(max-width: 700px)").matches ? "phone" : "desk",
            getComputedStyle(page).scrollSnapType,
            order.map((c) => c.id + "=" + Math.round(c.offsetWidth / innerWidth * 100)).join(" ")].join(" | ");
  })()`));
  out('home', await until('document.getElementById("page").dataset.view'));
  const before = pageNow();
  out('swipe 1', await swipe());
  out('swipe 2', await swipe());
  out('the window page after the swipes', pageNow() === before ? 'unchanged' : `changed to ${pageNow()}`);
  // The controller's page change (POST /page, as the listener sends it) moves the desk's page alone.
  const left = await evaluate('document.getElementById("page").scrollLeft');
  const stepped = (await (await fetch(`${base}/page`, { method: 'POST', body: 'down' })).text()).trim();
  await until(`document.getElementById("page").dataset.page === "${stepped}"`);
  await sleep(300);
  out('a page change', `${stepped} ${await view()} ${await evaluate('document.getElementById("page").scrollLeft') === left ? 'unmoved' : 'moved'}`);
  // The D-pad's up and down in Mac mode (decision 14): the stream's step event runs stepView; here it
  // is run directly, the server's half being test_server.py's. Up goes right, wrapping; down left.
  const steps = [];
  for (const step of ['up', 'up', 'down']) {
    await evaluate(`stepView("${step}")`);
    await sleep(800);
    steps.push(await view());
  }
  out('D-pad steps', steps.join(' '));
  // The summary: its diagram's own box scrolls sideways; the summary keeps its CSS size.
  out('diagram', await evaluate(`(() => {
    const s = document.querySelector("#body .diagram-scroll");
    if (!s) return "none";
    return [getComputedStyle(s).overflowX, s.scrollWidth > s.clientWidth ? "wider than its box" : "fits",
            document.getElementById("frame").style.fontSize || "css size"].join(" ");
  })()`));
  // A table wider than the phone: its own box scrolls sideways to it, nothing cut off, the summary not.
  out('wide table', await evaluate(`(() => {
    const b = document.getElementById("body"), s = b.querySelector(".table-scroll"), t = s && s.querySelector("table");
    if (!t) return "none";
    return [getComputedStyle(s).overflowX, t.offsetWidth > b.clientWidth ? "wider than the summary" : "fits",
            s.scrollWidth >= t.offsetWidth ? "reachable" : "cut off", getComputedStyle(b).overflowX].join(" ");
  })()`));
  // The browser in the background: the view sent is "hidden"; back in sight, the view again.
  await evaluate(`(() => {
    Object.defineProperty(document, "visibilityState", { configurable: true, get: () => "hidden" });
    document.dispatchEvent(new Event("visibilitychange"));
  })()`);
  const hidden = await view();
  await evaluate(`(() => {
    Object.defineProperty(document, "visibilityState", { configurable: true, get: () => "visible" });
    document.dispatchEvent(new Event("visibilitychange"));
  })()`);
  out('in the background, then back', `${hidden} ${await view()}`);
  // Turned to landscape, out of the phone layout: "hidden" sent, no view; back upright, a view again.
  await screen(HEIGHT, WIDTH);
  await sleep(500);
  const turned = await evaluate('[matchMedia("(max-width: 700px)").matches ? "phone" : "desk", viewSent, document.getElementById("page").dataset.view || "none"].join(" ")');
  await screen(WIDTH, HEIGHT);
  await sleep(800);
  const upright = await evaluate('viewSent !== "hidden" && viewSent === document.getElementById("page").dataset.view ? "a view sent" : "sent " + viewSent');
  out('landscape, then upright', `${turned} | ${upright}`);
  // The reply with a wide table: its own box scrolls sideways, the reply not, and a swipe on the
  // reply's plain text (low on the screen, below the table it opens with at its top) moves back to
  // the spoken view (the reply is the last view since Curtis's order of 2026-11-17, 20:42).
  out('reply table', await evaluate(`(() => {
    const r = document.getElementById("reply-body"), s = r.querySelector(".table-scroll"), t = s && s.querySelector("table");
    if (!t) return "none";
    return [getComputedStyle(s).overflowX, t.offsetWidth > r.clientWidth ? "wider than the reply" : "fits",
            getComputedStyle(r).overflowX].join(" ");
  })()`));
  await evaluate('document.getElementById("page").scrollTo({ left: document.getElementById("reply").offsetLeft })');
  await sleep(500);
  const onReply = await view();
  out('a swipe on the reply', `${onReply} ${await swipe(true)}`);
  // The spoken text as large as fits the screen (Curtis, 2026-11-17, 20:41): a 70-word summary, the
  // long end of the usual, fits without scrolling in type larger than the reply's, and a short one
  // gets larger type still.
  const spokenSize = (text) => evaluate(`(() => {
    drawSpoken(spokenSession, { text: ${JSON.stringify(text)}, heard: true });
    const t = document.getElementById("spoken-text"), r = document.getElementById("reply-body");
    const px = parseFloat(getComputedStyle(t).fontSize);
    return { px, fits: t.scrollHeight <= t.clientHeight + 1, reply: parseFloat(getComputedStyle(r).fontSize) };
  })()`);
  const long = await spokenSize(Array.from({ length: 70 }, (_, i) => ['the', 'summary', 'says', 'what', 'changed'][i % 5]).join(' ') + '.');
  const short = await spokenSize('Done. The tests pass.');
  out('spoken size', [long.fits ? 'fits' : 'scrolls', long.px > long.reply ? 'larger than the reply' : `${long.px}px, the reply ${long.reply}px`,
    short.px > long.px ? 'a short one larger' : `short ${short.px}px`, short.fits ? 'fits' : 'scrolls'].join(' '));
  out('spoken px', `long ${Math.round(long.px)} short ${Math.round(short.px)} reply ${Math.round(long.reply)}`);   // for the log, not checked
} finally {
  clearTimeout(deadline);
  ws?.close();
  browser.kill();
}
