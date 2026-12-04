// A stand-in for ElevenLabs Scribe Realtime's WebSocket, for mac/test/stt-scribe.sh: standard library
// only (Node has a WebSocket client but no server, and the repo has no `ws` dependency), so it does the
// handshake and the frames itself. 127.0.0.1 only, on a free port written to <port file>.
//
//   node scribe-stub.mjs <port file> <record file>
//
// STUB_CASE picks the script: normal (session_started at once, each commit answered with
// "Part N, ask claude."), nosession (never sends session_started), nofinal (answers no final commit,
// the chunk with empty audio), error (a quota_exceeded message after 3 chunks, then a close), close (a
// close frame 1011 after 3 chunks). STUB_KEY is the key the test's keys file holds: the record keeps only
// whether the xi-api-key header matched it, never the header's value. Each connection appends a line to
// <record file>.connections; the last one's record (the query, the chunks, the commits) is rewritten to
// <record file> at each change.
import http from 'node:http';
import crypto from 'node:crypto';
import fs from 'node:fs';

const [portFile, recordFile] = process.argv.slice(2);
const mode = process.env.STUB_CASE || 'normal';
const key = process.env.STUB_KEY || '';

function frame(opcode, payload) {
  const body = Buffer.isBuffer(payload) ? payload : Buffer.from(payload);
  let head;
  if (body.length < 126) head = Buffer.from([0x80 | opcode, body.length]);
  else if (body.length < 65536) { head = Buffer.alloc(4); head[0] = 0x80 | opcode; head[1] = 126; head.writeUInt16BE(body.length, 2); }
  else { head = Buffer.alloc(10); head[0] = 0x80 | opcode; head[1] = 127; head.writeBigUInt64BE(BigInt(body.length), 2); }
  return Buffer.concat([head, body]);
}

const server = http.createServer((req, res) => { res.writeHead(404); res.end(); });
server.on('upgrade', (req, socket) => {
  const url = new URL(req.url, 'http://stub');
  const record = {
    path: url.pathname,
    model_id: url.searchParams.get('model_id'),
    audio_format: url.searchParams.get('audio_format'),
    language_code: url.searchParams.get('language_code'),
    commit_strategy: url.searchParams.get('commit_strategy'),
    keyterms: url.searchParams.getAll('keyterms'),
    key_ok: key !== '' && req.headers['xi-api-key'] === key,
    chunks: 0, audio_bytes: 0, commits: 0, final_commits: 0, sample_rates: [],
  };
  const save = () => fs.writeFileSync(recordFile, JSON.stringify(record));
  fs.appendFileSync(`${recordFile}.connections`, `${mode}\n`);
  save();
  const accept = crypto.createHash('sha1')
    .update(req.headers['sec-websocket-key'] + '258EAFA5-E914-47DA-95CA-C5AB0DC85B11').digest('base64');
  socket.write('HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\n'
    + `Sec-WebSocket-Accept: ${accept}\r\n\r\n`);
  const send = (object) => socket.write(frame(1, JSON.stringify(object)));
  const close = (code) => {
    const body = Buffer.alloc(2); body.writeUInt16BE(code);
    socket.write(frame(8, body));
    socket.end();
  };
  if (mode !== 'nosession') send({ message_type: 'session_started', session_id: 'stub-session', config: { sample_rate: 16000 } });

  let pending = Buffer.alloc(0), ended = false;
  const onMessage = (text) => {
    let message;
    try { message = JSON.parse(text); } catch { return; }
    if (message.message_type !== 'input_audio_chunk') return;
    record.chunks += 1;
    record.audio_bytes += Buffer.from(message.audio_base_64 || '', 'base64').length;
    if (!record.sample_rates.includes(message.sample_rate)) record.sample_rates.push(message.sample_rate);
    const final = message.commit === true && !message.audio_base_64;
    if (message.commit === true) record.commits += 1;
    if (final) record.final_commits += 1;
    save();
    if ((mode === 'error' || mode === 'close') && record.chunks === 3) {
      ended = true;
      if (mode === 'error') send({ message_type: 'quota_exceeded', error: 'stub quota' });
      return close(mode === 'error' ? 1008 : 1011);
    }
    if (message.commit !== true) return;
    if (mode === 'nofinal' && final) return;
    send({ message_type: 'partial_transcript', text: 'part' });
    send({ message_type: 'committed_transcript', text: `Part ${record.commits}, ask claude.` });
  };
  socket.on('data', (data) => {
    pending = Buffer.concat([pending, data]);
    while (!ended && pending.length >= 2) {
      const opcode = pending[0] & 0x0f, masked = (pending[1] & 0x80) !== 0;
      let length = pending[1] & 0x7f, at = 2;
      if (length === 126) { if (pending.length < 4) return; length = pending.readUInt16BE(2); at = 4; }
      else if (length === 127) { if (pending.length < 10) return; length = Number(pending.readBigUInt64BE(2)); at = 10; }
      const mask = masked ? pending.subarray(at, at + 4) : null;
      if (masked) at += 4;
      if (pending.length < at + length) return;
      const payload = Buffer.from(pending.subarray(at, at + length));
      pending = pending.subarray(at + length);
      if (mask) for (let i = 0; i < payload.length; i += 1) payload[i] ^= mask[i % 4];
      if (opcode === 1) onMessage(payload.toString('utf8'));
      else if (opcode === 8) { ended = true; socket.write(frame(8, payload.subarray(0, 2))); socket.end(); }
      else if (opcode === 9) socket.write(frame(10, payload));
    }
  });
  socket.on('error', () => {});
});
server.listen(0, '127.0.0.1', () => fs.writeFileSync(portFile, String(server.address().port)));
