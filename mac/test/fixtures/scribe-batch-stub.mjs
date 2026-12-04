// A stand-in for ElevenLabs Scribe v3 batch (POST /v1/speech-to-text, multipart), for
// mac/test/stt-scribe.sh (specs/scribe-stt.md step 6): standard library only, 127.0.0.1 only, on a free
// port written to <port file>.
//
//   node scribe-batch-stub.mjs <port file> <record file> <response file>
//
// STUB_CASE picks the answer: normal (200 with <response file>, a real Scribe v3 response), silent (200
// with no words and empty text), http401 (ElevenLabs' invalid_api_key body), garbage (200 that isn't
// JSON), hang (never answers). STUB_KEY is the key the test's keys file holds: the record keeps only
// whether the xi-api-key header matched it, never the header's value. Each request appends a line to
// <record file>.connections; the last one's record (the path, the fields, the file part's size and
// first bytes) is written to <record file>.
import http from 'node:http';
import fs from 'node:fs';

const [portFile, recordFile, responseFile] = process.argv.slice(2);
const mode = process.env.STUB_CASE || 'normal';
const key = process.env.STUB_KEY || '';

// The multipart body's parts: { name, filename, data } for each, split on the header's boundary.
function parts(body, boundary) {
  const out = [];
  const sep = Buffer.from(`--${boundary}`);
  let at = body.indexOf(sep);
  while (at >= 0) {
    const start = at + sep.length;
    if (body.slice(start, start + 2).toString() === '--') break;
    const next = body.indexOf(sep, start);
    if (next < 0) break;
    const part = body.slice(start + 2, next - 2);   // past the CRLF after the boundary, before the CRLF ahead of the next
    const split = part.indexOf('\r\n\r\n');
    const head = part.slice(0, split).toString();
    const name = /name="([^"]*)"/.exec(head)?.[1];
    const filename = /filename="([^"]*)"/.exec(head)?.[1];
    out.push({ name, filename, data: part.slice(split + 4) });
    at = next;
  }
  return out;
}

const server = http.createServer((req, res) => {
  fs.appendFileSync(`${recordFile}.connections`, `${req.method} ${req.url}\n`);
  const chunks = [];
  req.on('data', (c) => chunks.push(c));
  req.on('end', () => {
    const body = Buffer.concat(chunks);
    const boundary = /boundary=(.+)$/.exec(req.headers['content-type'] || '')?.[1] || '';
    const record = { method: req.method, path: req.url, key_ok: req.headers['xi-api-key'] === key, fields: {}, keyterms: [] };
    for (const p of parts(body, boundary)) {
      if (p.name === 'file') {
        record.file_name = p.filename;
        record.file_bytes = p.data.length;
        record.file_first = [...p.data.slice(0, 2)];
      } else if (p.name === 'keyterms') {
        record.keyterms.push(p.data.toString());
      } else {
        record.fields[p.name] = p.data.toString();
      }
    }
    fs.writeFileSync(recordFile, JSON.stringify(record));
    if (mode === 'hang') return;   // the client's deadline ends it
    if (mode === 'http401') {
      res.writeHead(401, { 'content-type': 'application/json' });
      return res.end(JSON.stringify({ detail: { status: 'invalid_api_key', message: 'Invalid API key' } }));
    }
    if (mode === 'garbage') { res.writeHead(200); return res.end('not json'); }
    res.writeHead(200, { 'content-type': 'application/json' });
    if (mode === 'silent') return res.end(JSON.stringify({ language_code: 'eng', text: '', words: [] }));
    res.end(fs.readFileSync(responseFile));
  });
});
server.listen(0, '127.0.0.1', () => fs.writeFileSync(portFile, String(server.address().port)));
