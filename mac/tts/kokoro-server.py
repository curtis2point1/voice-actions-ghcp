# kokoro-server.py <port> <model> <voice>
# The Mac voice's local text-to-speech: Kokoro through mlx-audio, for bin/va-speak's kokoro engine.
# Run by bin/va-tts-server on the mlx-audio uv tool's own Python (-I), so it needs only the standard
# library besides mlx-audio. Single-threaded, so MLX stays on one thread.
#
# POST /speak with JSON {"text": ..., "voice": ...} (voice optional) answers with raw 24 kHz mono s16le
# PCM, the format va-speak plays for ElevenLabs, in a chunked response. The text is split into
# sentences by one fixed rule (after ".", "!" or "?" followed by whitespace), and each sentence is
# written as soon as it is rendered. When the client hangs up (barge-in kills curl), rendering stops
# before the next sentence. GET /health answers "ok" once the model is loaded and warm.
# Logs one line per request and per sentence to stdout (run/kokoro.log).
import json
import re
import select
import socket
import sys
import time
from http.server import BaseHTTPRequestHandler, HTTPServer

SENTENCE_END = r"(?<=[.!?])\s+"


def log(message):
    print(time.strftime("%H:%M:%S"), message, flush=True)


def sentences(text):
    return [s for s in re.split(SENTENCE_END, text.strip()) if s]


def pcm(audio):
    import numpy as np

    samples = np.clip(np.asarray(audio, dtype=np.float32).reshape(-1), -1.0, 1.0)
    return (samples * 32767).astype("<i2").tobytes()


def client_gone(conn):
    # The client sends nothing after its request body, so a readable socket means it closed.
    try:
        readable, _, _ = select.select([conn], [], [], 0)
        return bool(readable) and conn.recv(1, socket.MSG_PEEK) == b""
    except OSError:
        return True


def render(model, text, voice):
    # Kokoro's language is the voice name's first letter ("a" for af_heart, American English).
    return model.generate(text=text, voice=voice, lang_code=voice[0], speed=1.0, split_pattern=SENTENCE_END)


class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    model = None
    voice = None

    def log_message(self, format, *args):
        pass

    def do_GET(self):
        if self.path != "/health":
            self.send_error(404)
            return
        self.send_response(200)
        self.send_header("Content-Type", "text/plain")
        self.send_header("Content-Length", "3")
        self.end_headers()
        self.wfile.write(b"ok\n")

    def do_POST(self):
        if self.path != "/speak":
            self.send_error(404)
            return
        try:
            body = json.loads(self.rfile.read(int(self.headers.get("Content-Length", 0))))
            text = str(body["text"]).strip()
            voice = str(body.get("voice") or self.voice)
        except (ValueError, KeyError, TypeError) as error:
            log(f"bad request: {error}")
            self.send_error(400)
            return
        if not text:
            log("bad request: no text")
            self.send_error(400)
            return
        count = len(sentences(text))
        log(f"speak: {len(text)} chars, {count} sentences, voice {voice}")
        start = time.time()
        self.close_connection = True
        done = 0
        seconds = 0.0
        first = None
        try:
            segments = render(self.model, text, voice)
            while True:
                if client_gone(self.connection):
                    log(f"client gone: stopped after {done} of {count} sentences, {time.time() - start:.2f} s")
                    return
                rendered = time.time()
                try:
                    result = next(segments)
                except StopIteration:
                    break
                data = pcm(result.audio)
                if not done:
                    # The headers wait for the first sentence, so the client's first byte is the
                    # first audio (curl's time_starttransfer, va-speak's first_byte_s).
                    self.send_response(200)
                    self.send_header("Content-Type", "application/octet-stream")
                    self.send_header("Transfer-Encoding", "chunked")
                    self.send_header("Connection", "close")
                    self.end_headers()
                self.wfile.write(b"%x\r\n%s\r\n" % (len(data), data))
                self.wfile.flush()
                done += 1
                seconds += len(data) / 48000
                first = first if first is not None else time.time() - start
                log(f"  sentence {done}: rendered in {time.time() - rendered:.3f} s, {len(data) / 48000:.1f} s of audio")
            self.wfile.write(b"0\r\n\r\n")
            self.wfile.flush()
        except (BrokenPipeError, ConnectionResetError):
            log(f"client gone: stopped after {done} of {count} sentences, {time.time() - start:.2f} s")
            return
        log(f"done: {done} sentences, {seconds:.1f} s of audio in {time.time() - start:.2f} s, first audio {first or 0:.3f} s")


def main():
    if len(sys.argv) != 4:
        sys.exit("usage: kokoro-server.py <port> <model> <voice>")
    port, model_name, voice = int(sys.argv[1]), sys.argv[2], sys.argv[3]
    # Bound before the model loads, so a second server fails at once.
    server = HTTPServer(("127.0.0.1", port), Handler)
    start = time.time()
    from mlx_audio.tts.utils import load_model

    model = load_model(model_name)
    loaded = time.time()
    # The first render after loading takes seconds (3.3 s measured), and the first long sentence
    # after that 1.2 s; render one short and one long sentence before serving.
    warm = ("Ready when you are. When the headset switched from music to call mode in the middle of a "
            "recording, it pulled the audio device out from under the recorder, so the take was lost.")
    for _ in render(model, warm, voice):
        pass
    log(f"started on 127.0.0.1:{port}: {model_name}, voice {voice}; loaded in {loaded - start:.2f} s, warmed in {time.time() - loaded:.2f} s")
    Handler.model, Handler.voice = model, voice
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass


if __name__ == "__main__":
    main()
