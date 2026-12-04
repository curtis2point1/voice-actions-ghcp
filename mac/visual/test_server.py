"""The visual summary server's pure parts. From the repo root:
/usr/bin/python3 -I -m unittest discover -s mac/visual
"""
import aifc
import contextlib
import io
import json
import os
import shutil
import struct
import subprocess
import tempfile
import unittest

import server
import status


def H(run, engine="eleven"):
    """A highlights store with its rate file in the run folder, and a fixed engine."""
    return server.Highlights(os.path.join(run, "speech-rate.json"), engine=lambda: engine)


class TabSession(unittest.TestCase):
    def test_supa_and_the_id_in_lowercase(self):
        self.assertEqual(server.tab_session("8F3A-11B2\n"), "supa-8f3a-11b2")

    def test_no_id(self):
        self.assertIsNone(server.tab_session(""))
        self.assertIsNone(server.tab_session("  \n"))
        self.assertIsNone(server.tab_session(None))


class ValidSession(unittest.TestCase):
    def test_zmx_names(self):
        self.assertTrue(server.valid_session("supa-8f3a-11b2"))
        self.assertTrue(server.valid_session("fx-list"))

    def test_nothing_outside_the_folder(self):
        for name in ("", None, "../x", "a/b", ".hidden", "..", "x\n"):
            self.assertFalse(server.valid_session(name), name)


class ViewFromText(unittest.TestCase):
    def test_title_and_markdown(self):
        text = json.dumps({"start": 1763151234.5, "title": "Visual", "markdown": "- one", "result": "written"})
        self.assertEqual(server.view_from_text(text), {"title": "Visual", "markdown": "- one"})

    def test_empty_markdown_keeps_the_title(self):
        text = json.dumps({"start": 1, "title": "Visual", "markdown": "", "result": "empty"})
        self.assertEqual(server.view_from_text(text), {"title": "Visual", "markdown": ""})

    def test_no_file_is_nothing(self):
        self.assertEqual(server.view_from_text(None), {})

    def test_not_a_visual_summary_is_nothing(self):
        self.assertEqual(server.view_from_text("{half"), {})
        self.assertEqual(server.view_from_text("[1, 2]"), {})

    def test_fields_that_arent_text(self):
        self.assertEqual(server.view_from_text('{"title": 3}'), {"title": "", "markdown": ""})


class ReplyFromText(unittest.TestCase):
    def test_title_and_markdown(self):
        text = json.dumps({"start": 1763151234.5, "title": "Reply", "markdown": "Done.\n\n- one\n"})
        self.assertEqual(server.reply_from_text(text), {"title": "Reply", "markdown": "Done.\n\n- one\n"})

    def test_no_file_or_not_one(self):
        self.assertIsNone(server.reply_from_text(None))
        self.assertIsNone(server.reply_from_text("{half"))
        self.assertIsNone(server.reply_from_text("[1]"))


class SpokenView(unittest.TestCase):
    def write(self, path, text):
        os.makedirs(os.path.dirname(path), exist_ok=True)
        with open(path, "w", encoding="utf-8") as f:
            f.write(text)

    def test_the_newest_waiting_summary_first_then_the_last_spoken(self):
        with tempfile.TemporaryDirectory() as run:
            self.assertIsNone(server.spoken_view(run, "supa-t1", H(run)))
            last = os.path.join(run, "tmp", "supa-t1", "last.json")
            self.write(last, json.dumps({"engine": "say", "format": "aiff", "text": "Last one."}))
            self.assertEqual(server.spoken_view(run, "supa-t1", H(run)), {"text": "Last one.", "heard": True})
            self.write(os.path.join(run, "waiting", "supa-t1", "1763150000.5.txt"), "Older one.")
            self.write(os.path.join(run, "waiting", "supa-t1", "1763150010.25.txt"), "Newer one.")
            self.assertEqual(server.spoken_view(run, "supa-t1", H(run)), {"text": "Newer one.", "heard": False})
            self.assertIsNone(server.spoken_view(run, "supa-t2", H(run)))

    def test_a_file_that_cant_be_read(self):
        with tempfile.TemporaryDirectory() as run:
            last = os.path.join(run, "tmp", "supa-t1", "last.json")
            for text in ("{half", "[1]", '{"text": 3}', '{"engine": "say"}'):
                self.write(last, text)
                self.assertIsNone(server.spoken_view(run, "supa-t1", H(run)), text)
            os.makedirs(os.path.join(run, "waiting", "supa-t1", "2.txt"))   # a folder, not a file
            self.assertIsNone(server.spoken_view(run, "supa-t1", H(run)))

    def test_the_view_keys(self):
        with tempfile.TemporaryDirectory() as run:
            self.assertEqual(server.session_view(run, "supa-t1", H(run)), {"session": "supa-t1"})
            self.write(server.reply_file(run, "supa-t1"), json.dumps({"start": 1, "title": "T", "markdown": "Hi."}))
            self.write(os.path.join(run, "waiting", "supa-t1", "1.txt"), "Said.")
            self.assertEqual(server.session_view(run, "supa-t1", H(run)), {"session": "supa-t1",
                "reply": {"title": "T", "markdown": "Hi."}, "spoken": {"text": "Said.", "heard": False}})


class Playing(unittest.TestCase):
    """The spoken page's "playing", from run/playing.json (VA-50)."""
    write = SpokenView.write

    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.run_dir = self.tmp.name
        self.saved = os.path.join(self.run_dir, "tmp", "supa-t1")
        self.waiting = os.path.join(self.run_dir, "waiting", "supa-t1", "1763150010.25.txt")
        self.h = H(self.run_dir)

    def tearDown(self):
        self.tmp.cleanup()

    def playing(self, **fields):
        data = {"pid": 1, "players": [2], "session": "supa-t1", "file": os.path.join(self.saved, "last.pcm"),
                "start_s": 0, "started": 1763150020.5, "lead_ms": 250, "waiting": []}
        data.update(fields)
        return data

    def write_playing(self, **fields):
        self.write(server.playing_json(self.run_dir), json.dumps(self.playing(**fields)))

    def pcm(self, name, seconds):
        os.makedirs(self.saved, exist_ok=True)
        with open(os.path.join(self.saved, name), "wb") as f:
            f.write(b"\0" * int(seconds * 48000))

    def test_the_audio_and_its_timing(self):
        timing = {"started": 1763150020.5, "start_s": 0, "lead_ms": 250}
        self.assertEqual(server.playing_audio(self.playing(), "supa-t1", None, self.saved),
                         (os.path.join(self.saved, "last.pcm"), timing))
        stream = self.playing(file=os.path.join(self.saved, "last.pcm.part"), waiting=[self.waiting])
        self.assertEqual(server.playing_audio(stream, "supa-t1", self.waiting, self.saved)[0],
                         os.path.join(self.saved, "last.pcm.part"))

    def test_only_the_summary_the_page_shows(self):
        cases = {
            "another session": (self.playing(session="supa-t2"), None),
            "not started yet": (self.playing(started=None), None),
            "Mac mode, no file here": (self.playing(file=""), None),
            "another tab's file": (self.playing(file=os.path.join(self.run_dir, "tmp", "supa-t2", "last.pcm")), None),
            "a stream while last.json's old text shows": (self.playing(file=os.path.join(self.saved, "last.pcm.part")), None),
            "last.json shown, waiting files played": (self.playing(waiting=[self.waiting]), None),
            "a waiting summary it wasn't given": (self.playing(waiting=[self.waiting + "x"]), self.waiting),
            "a number that isn't": (self.playing(start_s=True), None),
            "not an object": ([1], None),
        }
        for name, (data, shown) in cases.items():
            self.assertIsNone(server.playing_audio(data, "supa-t1", shown, self.saved), name)

    def test_an_estimate_then_the_length_once_the_file_is_complete(self):
        self.write(self.waiting, "Newer one.")   # 11 characters: 0.733 s at the default 15 a second
        self.write_playing(file=os.path.join(self.saved, "last.pcm.part"), waiting=[self.waiting])
        self.pcm("last.pcm", 9.0)          # the last summary's audio, not this one's
        self.pcm("last.pcm.part", 1.5)     # still downloading
        estimated = server.playing_view(self.run_dir, "supa-t1", self.waiting, "Newer one.", self.h, now=1763150021.0)
        self.assertEqual(estimated, {"started": 1763150020.5, "start_s": 0, "lead_ms": 250,
                                     "length_s": 11 / 15.0, "estimated": True})
        key = server.view_key(self.run_dir, "supa-t1", self.h)
        self.assertEqual(server.view_key(self.run_dir, "supa-t1", self.h), key)   # the estimate holds still
        os.replace(os.path.join(self.saved, "last.pcm.part"), os.path.join(self.saved, "last.pcm"))
        real = server.playing_view(self.run_dir, "supa-t1", self.waiting, "Newer one.", self.h, now=1763150021.0)
        self.assertEqual(real, {"started": 1763150020.5, "start_s": 0, "lead_ms": 250, "length_s": 1.5,   # twice as long:
                                "from_s": 0.25, "from_share": 0.25 / 1.5 + server.MAX_DRIFT})       # held near the real share
        self.assertNotEqual(server.view_key(self.run_dir, "supa-t1", self.h), key)
        view = server.spoken_view(self.run_dir, "supa-t1", self.h)
        self.assertEqual(view["playing"]["length_s"], 1.5)
        self.assertEqual(view["playing"]["from_s"], 0.25)   # worked out once, when first seen
        key = server.view_key(self.run_dir, "supa-t1", self.h)
        os.remove(server.playing_json(self.run_dir))   # played to the end, or paused
        self.assertEqual(server.spoken_view(self.run_dir, "supa-t1", self.h), {"text": "Newer one.", "heard": False})
        self.assertNotEqual(server.view_key(self.run_dir, "supa-t1", self.h), key)

    def test_a_replay_of_the_last_one(self):
        self.write(os.path.join(self.saved, "last.json"), json.dumps({"engine": "say", "format": "aiff", "text": "Last."}))
        with aifc.open(os.path.join(self.saved, "last.aiff"), "wb") as f:
            f.setnchannels(1)
            f.setsampwidth(2)
            f.setframerate(22050)
            f.writeframes(b"\0\0" * 44100)
        self.write_playing(file=os.path.join(self.saved, "last.aiff"), start_s=0.75, lead_ms=0)
        self.assertEqual(server.spoken_view(self.run_dir, "supa-t1", self.h), {"text": "Last.", "heard": True,
            "playing": {"started": 1763150020.5, "start_s": 0.75, "lead_ms": 0, "length_s": 2.0}})

    # Mac mode (Curtis, 2026-11-17, 20:43): the phone plays it, nothing is saved here, so its length
    # is the estimate throughout.

    def phone_playing(self, **fields):
        """playing.json as va-speak writes it at the phone's started: no file, no lead."""
        self.write_playing(file="", lead_ms=0, players=[], **fields)

    def mac_mode(self, on=True):
        active = os.path.join(self.run_dir, "remote", "active")
        if on:
            self.write(active, "")
        elif os.path.exists(active):
            os.remove(active)

    def test_in_mac_mode_the_phones_summary_gets_an_estimate(self):
        self.write(self.waiting, "Newer one.")   # 11 characters: 0.733 s at the default 15 a second
        self.phone_playing(waiting=[self.waiting])
        self.mac_mode()
        view = server.spoken_view(self.run_dir, "supa-t1", self.h)
        self.assertEqual(view, {"text": "Newer one.", "heard": False, "playing": {
            "started": 1763150020.5, "start_s": 0, "lead_ms": 0, "length_s": 11 / 15.0, "estimated": True}})
        self.assertFalse(os.path.exists(self.h.path))   # no real length, so no rate learned

    def test_in_mac_mode_a_replay_of_last_json_from_a_position(self):
        self.write(os.path.join(self.saved, "last.json"), json.dumps({"engine": "phone", "format": "phone", "text": "Last."}))
        self.phone_playing(start_s=2.5)
        self.mac_mode()
        self.assertEqual(server.spoken_view(self.run_dir, "supa-t1", self.h)["playing"],
                         {"started": 1763150020.5, "start_s": 2.5, "lead_ms": 0, "length_s": 6 / 15.0, "estimated": True})   # a word's characters and its space

    def test_in_mac_mode_only_the_summary_the_page_shows(self):
        self.mac_mode()
        cases = {
            "another session": (self.playing(session="supa-t2", file=""), None),
            "not started yet": (self.playing(file="", started=None), None),
            "audio saved here": (self.playing(), None),   # playing_audio's, not this
            "last.json shown, waiting files played": (self.playing(file="", waiting=[self.waiting]), None),
            "a waiting summary it wasn't given": (self.playing(file="", waiting=[self.waiting + "x"]), self.waiting),
            "no waiting list": (self.playing(file="", waiting=None), None),
            "not an object": ([1], None),
        }
        for name, (data, shown) in cases.items():
            self.assertIsNone(server.phone_timing(data, "supa-t1", shown), name)
        self.assertEqual(server.phone_timing(self.playing(file="", waiting=[self.waiting]), "supa-t1", self.waiting),
                         {"started": 1763150020.5, "start_s": 0, "lead_ms": 250})

    def test_out_of_mac_mode_no_file_here_no_playing(self):
        self.write(self.waiting, "Newer one.")
        self.phone_playing(waiting=[self.waiting])
        self.mac_mode(False)
        self.assertEqual(server.spoken_view(self.run_dir, "supa-t1", self.h), {"text": "Newer one.", "heard": False})
        self.assertIsNone(server.playing_view(self.run_dir, "supa-t1", self.waiting, "Newer one.", self.h))

    def test_no_length_no_playing(self):
        self.write_playing()
        self.assertIsNone(server.playing_view(self.run_dir, "supa-t1", None, "Last.", self.h))   # no last.pcm
        self.pcm("last.pcm", 0)
        self.assertIsNone(server.playing_view(self.run_dir, "supa-t1", None, "Last.", self.h))   # empty
        self.write(server.playing_json(self.run_dir), "{half")
        self.assertIsNone(server.playing_view(self.run_dir, "supa-t1", None, "Last.", self.h))

    def stream(self, text, part_s=0.5):
        """A stream of text downloading, as va-speak's playing() writes it."""
        self.write(self.waiting, text)
        self.write_playing(file=os.path.join(self.saved, "last.pcm.part"), waiting=[self.waiting])
        self.pcm("last.pcm.part", part_s)

    def complete(self, seconds, engine="eleven", text=None):
        """The download done: the .part renamed, then last.json written, as va-speak's finish()."""
        self.pcm("last.pcm.part", seconds)
        os.replace(os.path.join(self.saved, "last.pcm.part"), os.path.join(self.saved, "last.pcm"))
        if text is not None:
            self.write(os.path.join(self.saved, "last.json"), json.dumps({"engine": engine, "format": "pcm", "text": text}))

    def test_the_estimate_uses_the_engines_rate(self):
        text = "One two three four five six seven eight."   # 41 characters
        self.write(self.h.path, json.dumps({"engines": {"eleven": {"cps": 20.5, "clips": 3}}}))
        self.stream(text)
        playing = server.playing_view(self.run_dir, "supa-t1", self.waiting, text, H(self.run_dir), now=1763150021.0)
        self.assertEqual(playing["length_s"], 2.0)
        playing = server.playing_view(self.run_dir, "supa-t1", self.waiting, text, H(self.run_dir, "kokoro"),
                                      now=1763150021.0)
        self.assertEqual(playing["length_s"], 41 / 15.0)   # kokoro has no clips yet: the default
        self.assertIsNone(server.playing_view(self.run_dir, "supa-t1", self.waiting, "[pause]", self.h))   # no words

    def test_a_streamed_clip_teaches_its_engines_rate_once(self):
        text = "One two three four five six seven eight."   # 41 characters
        self.stream(text)
        server.playing_view(self.run_dir, "supa-t1", self.waiting, text, self.h, now=1763150021.0)
        self.complete(2.05)   # renamed, but last.json still has the last summary's text
        server.playing_view(self.run_dir, "supa-t1", self.waiting, text, self.h, now=1763150022.0)
        self.assertFalse(os.path.exists(self.h.path))
        self.write(os.path.join(self.saved, "last.json"), json.dumps({"engine": "eleven", "format": "pcm", "text": text + "\n"}))
        for _ in range(3):   # every poll of every page sees it; it counts once
            server.playing_view(self.run_dir, "supa-t1", self.waiting, text, self.h, now=1763150022.25)
        with open(self.h.path) as f:
            saved = json.load(f)
        self.assertEqual(saved["engines"], {"eleven": {"cps": 20.0, "clips": 1}})
        self.assertEqual(H(self.run_dir).cps("eleven"), 20.0)   # kept across a restart
        self.assertEqual(H(self.run_dir).cps("kokoro"), server.DEFAULT_CPS)

    def test_a_replay_or_say_teaches_nothing(self):
        self.write(os.path.join(self.saved, "last.json"), json.dumps({"engine": "eleven", "format": "pcm", "text": "Last."}))
        self.pcm("last.pcm", 0.5)
        self.write_playing()
        self.assertEqual(server.playing_view(self.run_dir, "supa-t1", None, "Last.", self.h)["length_s"], 0.5)
        self.assertFalse(os.path.exists(self.h.path))

    def test_a_clip_no_page_showed_as_its_length_came_hands_over_nowhere(self):
        text = "One two three four five six seven eight."
        self.stream(text)
        server.playing_view(self.run_dir, "supa-t1", self.waiting, text, self.h, now=1763150021.0)
        self.complete(3.0)
        later = server.playing_view(self.run_dir, "supa-t1", self.waiting, text, self.h,
                                    now=1763150021.0 + server.SHOWN_S + 0.5)
        self.assertNotIn("from_s", later)

    def test_a_clip_seen_only_once_complete_hands_over_nowhere(self):
        text = "One two three four five six seven eight."
        self.stream(text)
        self.complete(3.0, text=text)
        playing = server.playing_view(self.run_dir, "supa-t1", self.waiting, text, self.h, now=1763150022.0)
        self.assertEqual(playing, {"started": 1763150020.5, "start_s": 0, "lead_ms": 250, "length_s": 3.0})


class HeardFirst(unittest.TestCase):
    """While a summary plays or is paused, the page shows it, not a newer one queued meanwhile."""
    write = SpokenView.write

    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.run_dir = self.tmp.name
        self.saved = os.path.join(self.run_dir, "tmp", "supa-t1")
        self.folder = os.path.join(self.run_dir, "waiting", "supa-t1")
        self.old, self.new = os.path.join(self.folder, "100.5.txt"), os.path.join(self.folder, "200.5.txt")
        self.h = H(self.run_dir)
        os.makedirs(self.saved)
        with open(os.path.join(self.saved, "last.pcm"), "wb") as f:
            f.write(b"\0" * 48000 * 4)   # 4 s, complete

    def tearDown(self):
        self.tmp.cleanup()

    def state(self, name, waiting, session="supa-t1", **fields):
        data = {"pid": 1, "session": session, "waiting": waiting}
        if name == "playing.json":
            data.update(players=[2], file=os.path.join(self.saved, "last.pcm"), start_s=0, started=1763150020.5,
                        lead_ms=250)
        data.update(fields)
        self.write(os.path.join(self.run_dir, name), json.dumps(data))

    now = 1763150030.0

    def view(self, after=0.25):
        """The view a poll after seconds more sends."""
        self.now += after
        return server.spoken_view(self.run_dir, "supa-t1", self.h, now=self.now)

    def key(self):
        return server.view_key(self.run_dir, "supa-t1", self.h, now=self.now)

    def test_a_summary_queued_mid_playback_waits_for_the_end(self):
        self.write(self.old, "Playing one.")
        self.state("playing.json", [self.old])
        self.assertEqual(self.view()["text"], "Playing one.")
        self.write(self.new, "Queued one.")   # a newer turn's summary, queued
        view = self.view()
        self.assertEqual((view["text"], view["heard"], view["playing"]["length_s"]), ("Playing one.", False, 4.0))
        key = self.key()
        os.remove(self.old)   # the newer turn's Stop hook removes the older waiting file
        view = self.view()
        self.assertEqual((view["text"], view["playing"]["length_s"]), ("Playing one.", 4.0))
        self.assertEqual(self.key(), key)
        os.remove(server.playing_json(self.run_dir))   # it played to the end
        self.assertEqual(self.view(), {"text": "Playing one.", "heard": False})   # for HEARD_GRACE_S, plain
        self.assertEqual(self.view(server.HEARD_GRACE_S), {"text": "Queued one.", "heard": False})
        self.assertNotEqual(self.key(), key)

    def test_a_resume_doesnt_flash_the_queued_one(self):
        # B's resume removes paused.json a moment before its replay writes playing.json.
        self.write(self.old, "Paused one.")
        self.state("paused.json", [self.old], position=1.5, download_pid=None)
        self.assertEqual(self.view()["text"], "Paused one.")
        self.write(self.new, "Queued one.")
        os.remove(self.old)
        os.remove(server.paused_json(self.run_dir))
        self.assertEqual(self.view(0.4)["text"], "Paused one.")
        self.state("playing.json", [self.old], start_s=1.5)
        self.assertEqual(self.view(0.4)["text"], "Paused one.")

    def test_the_newer_one_shows_once_it_plays(self):
        self.write(self.old, "Playing one.")
        self.write(self.new, "Queued one.")
        self.state("playing.json", [self.new])
        self.assertEqual(self.view()["text"], "Queued one.")

    def test_a_pause_keeps_the_paused_one_up(self):
        self.write(self.old, "Paused one.")
        self.state("playing.json", [self.old])
        self.view()
        os.remove(server.playing_json(self.run_dir))
        self.state("paused.json", [self.old], position=1.5, download_pid=None)
        self.write(self.new, "Queued one.")
        os.remove(self.old)
        self.assertEqual(self.view(), {"text": "Paused one.", "heard": False})   # remembered, no highlight
        self.state("playing.json", [self.old], session="supa-t2")   # another tab's summary plays meanwhile
        self.assertEqual(self.view(), {"text": "Paused one.", "heard": False})
        os.remove(server.paused_json(self.run_dir))   # a press cancelled the pause
        self.assertEqual(self.view(server.HEARD_GRACE_S + 0.25), {"text": "Queued one.", "heard": False})

    def test_its_file_gone_unseen_last_json_has_it_once_downloaded(self):
        # A restart, or no page polled it before the next turn removed its file.
        self.write(os.path.join(self.saved, "last.json"), json.dumps({"engine": "eleven", "format": "pcm", "text": "Played one."}))
        self.write(self.new, "Queued one.")
        self.state("playing.json", [self.old])
        self.assertEqual(self.view(), {"text": "Played one.", "heard": False,
            "playing": {"started": 1763150020.5, "start_s": 0, "lead_ms": 250, "length_s": 4.0}})
        part = os.path.join(self.saved, "last.pcm.part")
        self.write(part, "")   # still downloading: last.json is the summary before
        self.state("playing.json", [self.old], pid=2, file=part)
        self.h = H(self.run_dir)   # restarted
        self.assertEqual(self.view()["text"], "Queued one.")

    def test_a_replay_of_the_last_one(self):
        self.write(os.path.join(self.saved, "last.json"), json.dumps({"engine": "eleven", "format": "pcm", "text": "Last."}))
        self.state("playing.json", [])
        self.write(self.new, "Queued one.")
        view = self.view()
        self.assertEqual((view["text"], view["heard"], view["playing"]["length_s"]), ("Last.", True, 4.0))

    def test_nothing_to_show_for_it_leaves_the_newest(self):
        self.write(self.new, "Queued one.")
        cases = {
            "another tab's": dict(waiting=[self.old], session="supa-t2"),
            "its file gone, never seen": dict(waiting=[self.old]),
            "a file outside its folder": dict(waiting=[os.path.join(self.run_dir, "x.txt")]),
            "a stream with no waiting file, its text not saved yet": dict(
                waiting=[], file=os.path.join(self.saved, "last.pcm.part")),
            "no list": dict(waiting=None),
        }
        self.write(os.path.join(self.run_dir, "x.txt"), "Elsewhere.")
        for name, fields in cases.items():
            self.state("playing.json", **fields)
            self.assertEqual(self.view()["text"], "Queued one.", name)


def page_share(p, position):
    """index.html's clipShare, and past an estimate's end its last word held (a share of 1)."""
    if "from_s" in p and position >= p["from_s"]:
        share = p["from_share"] + (1 - p["from_share"]) * (position - p["from_s"]) / (p["length_s"] - p["from_s"])
    else:
        share = position / p["length_s"]
    return min(share, 1.0)


class Handover(unittest.TestCase):
    """From the estimated length onto the real one: no jump back or forward (VA-93)."""
    timing = {"started": 1000.0, "start_s": 0, "lead_ms": 500}

    def handed(self, estimate_s, length_s, now):
        point = server.handover(self.timing, estimate_s, length_s, now)
        real = dict(self.timing, length_s=length_s)
        if point is not None:
            real["from_s"], real["from_share"] = point
        return dict(self.timing, length_s=estimate_s, estimated=True), real

    def check_smooth(self, estimate_s, length_s, now):
        estimated, real = self.handed(estimate_s, length_s, now)
        position = now - 1000.5
        self.assertAlmostEqual(page_share(real, position), page_share(estimated, position))   # no jump
        self.assertAlmostEqual(page_share(real, length_s), 1.0)   # done as the audio is
        shares = [page_share(real, position + i * (length_s - position) / 20) for i in range(21)]
        self.assertEqual(shares, sorted(shares))   # never backwards
        return real

    def test_a_long_estimate_speeds_up(self):
        real = self.check_smooth(estimate_s=20.0, length_s=15.0, now=1004.5)
        self.assertEqual((real["from_s"], real["from_share"]), (4.0, 0.2))
        self.assertGreater(page_share(real, 10.0), 10.0 / 20.0)   # ahead of the estimate's pace after it

    def test_a_short_estimate_slows_down(self):
        real = self.check_smooth(estimate_s=10.0, length_s=15.0, now=1004.5)
        self.assertLess(page_share(real, 6.0), 6.0 / 10.0)

    def test_an_estimate_far_off_is_held_near_the_real_share(self):
        # 6 s in, a 3 s estimate long past its end (its last word held) and the real length 15 s:
        # a small jump back to 0.15 past the real share, not the last word held for 9 s more.
        estimated, real = self.handed(3.0, 15.0, now=1006.5)
        self.assertEqual(page_share(estimated, 6.0), 1.0)
        self.assertEqual(real["from_share"], 6.0 / 15.0 + server.MAX_DRIFT)
        self.assertLess(page_share(real, 10.0), 1.0)
        self.assertAlmostEqual(page_share(real, 15.0), 1.0)
        # And a 60 s estimate of the same: a small jump on, from 0.1 to 0.25.
        self.assertEqual(self.handed(60.0, 15.0, now=1006.5)[1]["from_share"], 6.0 / 15.0 - server.MAX_DRIFT)

    def test_in_the_lead_the_real_length_applies(self):
        self.assertIsNone(server.handover(self.timing, 10.0, 12.0, 1000.4))
        self.assertIsNone(server.handover(self.timing, 10.0, 12.0, 1000.5))

    def test_a_resume_hands_over_from_its_position(self):
        timing = dict(self.timing, start_s=5.0)
        self.assertEqual(server.handover(timing, 20.0, 20.0, 1002.5), (7.0, 0.35))


class SpeechRate(unittest.TestCase):
    def test_spoken_characters_as_the_page_counts_them(self):
        self.assertEqual(server.spoken_chars("One two."), 9)
        self.assertEqual(server.spoken_chars("[softly] One,  [pause]\ntwo."), 10)
        self.assertEqual(server.spoken_chars("[ unclosed"), 11)   # a lone [ is a word, as on the page
        self.assertEqual(server.spoken_chars(""), 0)

    def test_the_first_clips_averaged_then_a_moving_average(self):
        cps, clips = server.DEFAULT_CPS, 0
        cps, clips = server.next_rate(cps, clips, 12.0)
        self.assertEqual((cps, clips), (12.0, 1))   # the first replaces the default
        cps, clips = server.next_rate(cps, clips, 14.0)
        self.assertEqual((cps, clips), (13.0, 2))
        for _ in range(10):
            cps, clips = server.next_rate(cps, clips, 18.0)
        self.assertEqual(clips, server.RATE_CLIPS)
        self.assertAlmostEqual(server.next_rate(16.0, clips, 21.0)[0], 17.0)

    def test_a_rate_outside_the_range_is_left_out(self):
        with tempfile.TemporaryDirectory() as run:
            h = H(run)
            h.learn((1, 2), "eleven", 100, 1.0)   # 100 characters a second
            self.assertEqual(h.cps("eleven"), server.DEFAULT_CPS)
            h.learn((1, 3), "eleven", 100, 10.0)
            self.assertEqual(h.cps("eleven"), 10.0)

    def test_a_rate_file_that_isnt_one(self):
        empty = {"engines": {}, "last": None}
        for text in (None, "{half", "[1]", '{"engines": 3}'):
            self.assertEqual(server.rates_from_text(text), empty, text)
        self.assertEqual(server.rates_from_text('{"engines": {"eleven": {"cps": "x"}, "kokoro": {"cps": 0, "clips": 1}}}'),
                         empty)


class EventBytes(unittest.TestCase):
    def test_one_data_line(self):
        data = server.event_bytes({"title": "Ünïcode", "markdown": "## Steps\n\n1. one\n2. two"})
        self.assertTrue(data.startswith(b"data: "))
        self.assertTrue(data.endswith(b"\n\n"))
        self.assertEqual(data.count(b"\n"), 2)
        self.assertEqual(json.loads(data[len(b"data: "):].decode("utf-8")),
                         {"title": "Ünïcode", "markdown": "## Steps\n\n1. one\n2. two"})

    def test_nothing(self):
        self.assertEqual(server.event_bytes({}), b"data: {}\n\n")


class HostAllowed(unittest.TestCase):
    def test_this_macs_names_with_the_port(self):
        self.assertTrue(server.local_host("127.0.0.1:8788", 8788))
        self.assertTrue(server.local_host("localhost:8788", 8788))

    def test_anything_else(self):
        for host in ("", "127.0.0.1", "localhost", "127.0.0.1:8787", "evil.example:8788", "0.0.0.0:8788",
                     "mac.example.ts.net:8443", "mac.example.ts.net:8788"):
            self.assertFalse(server.local_host(host, 8788), host)


class Files(unittest.TestCase):
    def test_read_view_and_file_key(self):
        with tempfile.TemporaryDirectory() as run:
            os.makedirs(os.path.join(run, "visual"))
            path = server.session_file(run, "supa-t1")
            self.assertEqual(server.read_view(path), {})
            self.assertIsNone(server.file_key(path))
            with open(path + ".tmp", "w") as f:
                json.dump({"title": "T", "markdown": "- a"}, f)
            os.replace(path + ".tmp", path)
            first = server.file_key(path)
            self.assertEqual(server.read_view(path), {"title": "T", "markdown": "- a"})
            with open(path + ".tmp", "w") as f:
                json.dump({"title": "T", "markdown": "- b"}, f)
            os.replace(path + ".tmp", path)
            self.assertNotEqual(server.file_key(path), first)

    def test_the_listeners_activity_file_and_its_staleness(self):
        fixtures = os.path.join(os.path.dirname(os.path.abspath(__file__)), "fixtures")
        with tempfile.TemporaryDirectory() as run:
            self.assertIsNone(server.read_activity(run))
            with open(server.activity_file(run), "w") as f:
                f.write("{half")
            self.assertIsNone(server.read_activity(run))
            for name, now, want in (("tab-activity.json", 1794700702, {"supa-fx-a1": 2, "supa-fx-a2": 0, "supa-fx-b1": 1}),
                                    ("tab-activity.json", 1794700711, {}),
                                    ("tab-activity-old.json", 1794700700, {})):
                with open(os.path.join(fixtures, name)) as src, open(server.activity_file(run), "w") as f:
                    f.write(src.read())
                self.assertEqual(server.status.activity_counts(server.read_activity(run), now), want, (name, now))

    def test_the_listeners_recent_tabs_file(self):
        with tempfile.TemporaryDirectory() as run:
            self.assertEqual(server.read_recent_tabs(run), [])   # missing
            path = os.path.join(run, "recent-tabs.json")
            for text, want in (('["FX-B1","FX-A1"]\n', ["FX-B1", "FX-A1"]), ("[half", []), ('{"tabs": []}', [])):
                with open(path, "w") as f:
                    f.write(text)
                self.assertEqual(server.read_recent_tabs(run), want, text)

    def test_port_file(self):
        with tempfile.TemporaryDirectory() as run:
            path = os.path.join(run, "server.port")
            server.write_port_file(path, 50123)
            with open(path) as f:
                self.assertEqual(f.read(), "50123\n")
            self.assertEqual(os.listdir(run), ["server.port"])


FIXTURES = os.path.join(os.path.dirname(os.path.abspath(__file__)), "fixtures")
TRANSCRIPT_FIXTURE = os.path.join(FIXTURES, "transcript-context.jsonl")
MARKER = "PRIVATE-MARKER-4c1e"   # in every message text of the fixture transcript
PLANNER = {"sessionId": "11111111-0000-4000-8000-000000000001", "cwd": "/Users/alex/dev/garden-app"}
# The hooks' context number, mac/hooks/common.sh's context_size (about line 58; stop.sh's context
# warning and the coordinator's handoff use it), copied as it is there.
STOP_SH_JQ = ('[inputs | fromjson? | select(.type == "assistant" and .isSidechain != true and .message.model != '
              '"<synthetic>") | .message.usage | select(.)] | last // empty | [.input_tokens, '
              '.cache_creation_input_tokens, .cache_read_input_tokens, .output_tokens] | map(. // 0) | add')


def write(path, text):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w", encoding="utf-8") as f:
        f.write(text)


class ContextTokens(unittest.TestCase):
    def setUp(self):
        with open(TRANSCRIPT_FIXTURE, encoding="utf-8") as f:
            self.transcript = f.read()

    def test_the_transcripts_path(self):
        self.assertEqual(server.transcript_path("/p", PLANNER),
                         "/p/-Users-alex-dev-garden-app/11111111-0000-4000-8000-000000000001.jsonl")
        for entry in ({"sessionId": "../x", "cwd": "/a"}, {"sessionId": "a/b", "cwd": "/a"}, {"cwd": "/a"},
                      {"sessionId": "abc", "cwd": ""}, {"sessionId": "abc"}):
            self.assertIsNone(server.transcript_path("/p", entry), entry)

    @unittest.skipUnless(shutil.which("jq"), "no jq")
    def test_the_same_number_as_stop_sh(self):
        out = subprocess.run(["jq", "-Rrn", STOP_SH_JQ], input=self.transcript, stdout=subprocess.PIPE,
                             universal_newlines=True, check=True).stdout.strip()
        self.assertEqual(status.claude_context(self.transcript), int(out))

    def test_a_record_far_from_the_end_reads_further_back(self):
        filler = '{"type":"user","message":{"role":"user","content":"%s %s"}}\n' % (MARKER, "x" * 1000)
        with tempfile.TemporaryDirectory() as root:
            path = server.transcript_path(root, PLANNER)
            write(path, self.transcript.rsplit("\n", 2)[0] + "\n" + filler * 600)   # about 600 KB after it
            self.assertGreater(os.path.getsize(path), 2 * server.TAIL_BYTES)
            cache = server.TailCache(status.claude_context, "transcript")
            self.assertEqual(cache.value(path), 130004)

    def test_a_tail_starting_mid_line_drops_it(self):
        with tempfile.TemporaryDirectory() as root:
            path = os.path.join(root, "t.jsonl")
            # The tail's cut first line would parse as this nested record; dropped, nothing is found.
            nested = '{"type":"user","x":' + " " * server.TAIL_BYTES + \
                '{"type":"assistant","message":{"usage":{"input_tokens":5}}}}\n'
            write(path, nested)
            self.assertIsNone(server.tail_value(path, os.path.getsize(path), lambda t: status.claude_context(t) if t else None))

    def test_an_unchanged_file_isnt_read_again_a_changed_one_is(self):
        calls = []

        def parse(text):
            calls.append(len(text))
            return status.claude_context(text)

        with tempfile.TemporaryDirectory() as root:
            path = server.transcript_path(root, PLANNER)
            write(path, self.transcript)
            cache = server.TailCache(parse, "transcript")
            self.assertEqual((cache.value(path), cache.value(path)), (130004, 130004))
            self.assertEqual(len(calls), 1)
            with open(path, "a", encoding="utf-8") as f:
                f.write('{"type":"assistant","message":{"model":"m","usage":{"input_tokens":7}},"isSidechain":false}\n')
            self.assertEqual(cache.value(path), 7)
            self.assertEqual(len(calls), 2)

    def test_each_tabs_context_and_none_without_a_file(self):
        with tempfile.TemporaryDirectory() as root:
            write(server.transcript_path(root, PLANNER), self.transcript)
            sessions = {"supa-fx-a1": PLANNER, "supa-fx-a2": {"sessionId": "22222222-0000-4000-8000-000000000002",
                                                              "cwd": "/Users/alex/dev/garden-app"},
                        "supa-fx-a3": {"sessionId": "../x", "cwd": "/a"}}
            cache = server.TailCache(status.claude_context, "transcript")
            self.assertEqual(server.tab_contexts(sessions, cache, lambda e: server.transcript_path(root, e)),
                             {"supa-fx-a1": 130004})

    def test_only_the_usage_numbers_leave_the_read(self):
        # Outcome 2: the marker in every message text reaches neither the status's sidebar nor the log,
        # whether the read works or fails.
        with tempfile.TemporaryDirectory() as root:
            good = server.transcript_path(root, PLANNER)
            write(good, self.transcript)
            bad_entry = {"sessionId": "33333333-0000-4000-8000-000000000003", "cwd": "/Users/alex/" + MARKER,
                         "name": "Beds"}   # the path holds the marker, so the log can't name it
            os.makedirs(server.transcript_path(root, bad_entry))   # a folder where the file goes: a read error
            sessions = {"supa-fx-a1": dict(PLANNER, name="Planner", status="idle"), "supa-fx-a3": bad_entry}
            log = io.StringIO()
            with contextlib.redirect_stderr(log):
                cache = server.TailCache(status.claude_context, "transcript")
                found = server.tab_contexts(sessions, cache, lambda e: server.transcript_path(root, e))
                rows = status.build_sidebar(["%2FUsers%2Falex%2F"], ["%2FUsers%2Falex%2F"],
                                            {"%2FUsers%2Falex%2F": ["FX-A1", "FX-A3"]}, sessions, None, 0, found)
            self.assertEqual(found, {"supa-fx-a1": 130004})
            text = json.dumps(rows) + log.getvalue()
            self.assertNotIn(MARKER, text)
            self.assertNotIn("answer", text)
            self.assertNotIn(root, log.getvalue())
            self.assertRegex(log.getvalue(), r"^\d\d:\d\d:\d\d context: transcript IsADirectoryError\n\Z")


def usage_line(kind, inp, out, window=272000):
    return json.dumps({"type": "session.usage_record", "data": {"usage": {
        "interactionType": kind, "inputTokens": inp, "outputTokens": out, "maxPromptTokens": window,
        "note": MARKER}}}, separators=(",", ":")) + "\n"


class CopilotMode(unittest.TestCase):
    """Copilot's sessions and context (step 6), on made-up folders: a session-state root with lock
    files, workspace.yaml and events.jsonl, and a run folder with the hooks' status files."""

    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.root, self.run = os.path.join(self.tmp.name, "state"), os.path.join(self.tmp.name, "run")
        # Tab supa-a (zmx pid 100): copilot 102 under a shell 101, and a nested copilot 103 under 102.
        # Tab supa-b (zmx 200): copilot 201. A live copilot 300 with no tab; a dead lock, pid 400.
        self.zmx, self.parents = {100: "supa-a", 200: "supa-b"}, {101: 100, 102: 101, 103: 102, 201: 200, 300: 1}
        for sid, pid, name in (("s-near", 102, "Near one"), ("s-deep", 103, "Deep one"), ("s-b", 201, "Bee"),
                               ("s-untabbed", 300, "Hook call"), ("s-dead", 400, "Gone")):
            write(os.path.join(self.root, sid, "inuse.%d.lock" % pid), "")
            write(os.path.join(self.root, sid, "workspace.yaml"),
                  "id: %s\ncwd: /Users/alex/dev/garden-app\nname: %s\nsummary: %s\n" % (sid, name, MARKER))
        write(os.path.join(self.root, "s-near", "events.jsonl"),
              usage_line("conversation-agent", 150000, 2000) + usage_line("conversation-subagent", 9, 9, 128000)
              + '{"type":"assistant.message","data":{"content":"%s"}}\n' % MARKER)
        write(os.path.join(self.run, "copilot-sessions", "201.json"),
              json.dumps({"pid": 201, "sessionId": "s-b", "cwd": "/Users/alex/dev/garden-app", "status": "busy"}))
        write(os.path.join(self.run, "copilot-sessions", "999.json"),   # stale: its process is gone
              json.dumps({"pid": 999, "sessionId": "s-stale", "cwd": "/x", "status": "idle"}))

    def tearDown(self):
        self.tmp.cleanup()

    def test_one_session_per_tab_none_without_a_tab_none_dead(self):
        agents, winners = server.copilot_sessions(self.run, self.zmx, self.parents, self.root)
        self.assertEqual({tab: (e["sessionId"], e["name"], e["status"]) for tab, e in winners.items()},
                         {"supa-a": ("s-near", "Near one", None), "supa-b": ("s-b", "Bee", "busy")})
        self.assertEqual(sorted(e["sessionId"] for e in agents), ["s-b", "s-near"])

    def test_the_status_groups_hold_the_winners(self):
        agents, winners = server.copilot_sessions(self.run, self.zmx, self.parents, self.root)
        tabs = {e["sessionId"]: tab for tab, e in winners.items()}
        got = status.build_status(agents, tabs, "supa-b", set(), False, None)
        self.assertTrue(got["agents_ok"])
        self.assertEqual([(s["name"], s["kind"], s["tab"], s["waitingFor"]) for g in got["groups"] for s in g["sessions"]],
                         [("Near one", "interactive", "supa-a", None), ("Bee", "interactive", "supa-b", None)])

    def test_no_session_state_folder_cant_list(self):
        agents, winners = server.copilot_sessions(self.run, self.zmx, self.parents, os.path.join(self.tmp.name, "none"))
        self.assertEqual((agents, winners), (None, {}))
        self.assertFalse(status.build_status(agents, {}, None, set(), False, None)["agents_ok"])

    def test_each_rows_context_against_its_window(self):
        _, winners = server.copilot_sessions(self.run, self.zmx, self.parents, self.root)
        cache = server.TailCache(status.copilot_context, "event log")
        found = server.tab_contexts(winners, cache, lambda e: server.event_log_path(self.root, e))
        self.assertEqual(found, {"supa-a": (152000, 272000)})

    def test_only_the_usage_numbers_and_names_leave_the_reads(self):
        # Outcome 2 for Copilot: the marker in the event log's text and workspace.yaml's other lines
        # reaches neither the status nor the log, the read working or failing.
        os.makedirs(os.path.join(self.root, "s-b", "events.jsonl"))   # a folder where the file goes
        log = io.StringIO()
        with contextlib.redirect_stderr(log):
            agents, winners = server.copilot_sessions(self.run, self.zmx, self.parents, self.root)
            found = server.tab_contexts(winners, server.TailCache(status.copilot_context, "event log"),
                                        lambda e: server.event_log_path(self.root, e))
            got = status.build_status(agents, {e["sessionId"]: t for t, e in winners.items()}, None, set(), False, None)
            got["sidebar"] = status.build_sidebar(["%2FUsers%2Falex%2F"], ["%2FUsers%2Falex%2F"],
                                                  {"%2FUsers%2Falex%2F": ["A", "B"]}, winners, None, 0, found)
        text = json.dumps(got) + log.getvalue()
        self.assertNotIn(MARKER, text)
        self.assertNotIn(self.root, log.getvalue())
        self.assertRegex(log.getvalue(), r"^\d\d:\d\d:\d\d context: event log IsADirectoryError\n\Z")
        self.assertEqual(got["sidebar"][0]["context_window"], 272000)

    def test_the_event_logs_path(self):
        self.assertEqual(server.event_log_path("/s", {"sessionId": "abc-1"}), "/s/abc-1/events.jsonl")
        for sid in ("../x", "a/b", "", None):
            self.assertIsNone(server.event_log_path("/s", {"sessionId": sid}), sid)


class StatusBoardErrors(unittest.TestCase):
    def test_a_failed_gather_logs_its_class_alone(self):
        board = server.StatusBoard("/nonexistent", "/nonexistent")

        def boom():
            raise ValueError(MARKER)

        board.gather = boom
        log = io.StringIO()
        with contextlib.redirect_stderr(log):
            self.assertEqual(board.latest(), ({}, "{}"))
        self.assertNotIn(MARKER, log.getvalue())
        self.assertRegex(log.getvalue(), r"^\d\d:\d\d:\d\d status: ValueError\n\Z")


class ReplyScrollState(unittest.TestCase):
    """ReplyScroll: the D-pad's left and right scroll the reply page while a window is open, and walk
    the tabs otherwise (AO-12)."""

    @staticmethod
    def window(edge="neither"):
        """A ReplyScroll with one window open that has reported its edge."""
        scrolls = server.ReplyScroll()
        scrolls.opened()
        scrolls.report(edge)
        return scrolls

    def test_the_mapping_right_scrolls_up_and_left_scrolls_down(self):
        self.assertEqual(server.REPLY_SCROLLS, {"right": "up", "left": "down"})

    def test_left_and_right_scroll_the_reply_with_a_window_open(self):
        scrolls = self.window()
        self.assertEqual(scrolls.press("reply", "right"), "up")
        self.assertEqual(scrolls.press("reply", "left"), "down")

    def test_every_other_page_walks_the_tabs(self):
        scrolls = self.window()
        for page in ("status", "spoken", "summary", None):
            for press in ("left", "right"):
                self.assertIsNone(scrolls.press(page, press))

    def test_no_window_open_walks_the_tabs(self):
        scrolls = server.ReplyScroll()
        scrolls.report("neither")
        self.assertIsNone(scrolls.press("reply", "left"))
        scrolls.opened()
        scrolls.report("neither")
        scrolls.closed()
        self.assertIsNone(scrolls.press("reply", "right"))

    def test_a_window_with_no_edge_reported_walks_the_tabs(self):
        # A window still on a page from before AO-12 sends no edge and can't scroll.
        scrolls = server.ReplyScroll()
        a = scrolls.opened()
        for press in ("left", "right"):
            self.assertIsNone(scrolls.press("reply", press))
            self.assertIsNone(server.scroll_answer("reply", press, None))
        self.assertEqual(scrolls.since(a)[1], [])

    def test_a_phone_view_is_shown_only_while_a_window_is_open_and_not_hidden(self):
        scrolls = server.ReplyScroll()
        self.assertTrue(scrolls.see("reply"))
        self.assertIsNone(scrolls.shown())   # no window open
        scrolls.opened()
        self.assertEqual(scrolls.shown(), "reply")
        scrolls.see("hidden")
        self.assertIsNone(scrolls.shown())
        scrolls.see("summary")
        self.assertEqual(scrolls.shown(), "summary")
        self.assertFalse(scrolls.see("status"))
        self.assertEqual(scrolls.shown(), "summary")
        scrolls.closed()
        scrolls.opened()
        self.assertIsNone(scrolls.shown())   # forgotten once none was open

    def test_scroll_reply_picks_the_phone_only_in_mac_mode_while_it_shows(self):
        desk, phone = self.window(), self.window()
        phone.see("reply")
        self.assertEqual(server.scroll_reply(desk, phone, "summary", "right", True), "up")   # the phone's
        self.assertEqual((phone.seq, desk.seq), (1, 0))
        self.assertIsNone(server.scroll_reply(desk, phone, "summary", "right", False))      # the desk's page
        self.assertEqual(server.scroll_reply(desk, phone, "reply", "right", False), "up")
        self.assertEqual(desk.seq, 1)
        phone.see("spoken")
        self.assertIsNone(server.scroll_reply(desk, phone, "reply", "right", True))          # walks the tabs
        phone.see("hidden")
        self.assertEqual(server.scroll_reply(desk, phone, "reply", "right", True), "up")      # the desk again
        self.assertEqual(server.scroll_reply(desk, None, "reply", "left", True), "down")      # no phone listener

    def test_step_phone_only_in_mac_mode_while_the_phone_shows(self):
        phone = self.window()
        phone.see("summary")
        a = phone.seq
        self.assertTrue(server.step_phone(phone, "up", True))
        self.assertFalse(server.step_phone(phone, "up", False))      # Mac mode off
        self.assertFalse(server.step_phone(phone, "reply", True))    # a page's name is the desk's
        self.assertFalse(server.step_phone(None, "up", True))        # no phone listener
        phone.see("hidden")
        self.assertFalse(server.step_phone(phone, "down", True))
        self.assertEqual(phone.events(a)[1], [{"step": "up"}])
        self.assertEqual(phone.since(a)[1], [])                      # since() is the scrolls alone

    def test_the_reply_page_of_a_tab_with_no_row_walks_the_tabs(self):
        scrolls = self.window("norow")   # "Not a Claude Code tab" shown instead of the reply
        a = scrolls.seq
        for press in ("left", "right"):
            self.assertIsNone(scrolls.press("reply", press))
        self.assertEqual(scrolls.since(a)[1], [])
        scrolls.report("end")   # its row is back
        self.assertEqual(scrolls.press("reply", "right"), "up")

    def test_up_down_or_another_body_never_scrolls(self):
        scrolls = self.window()
        for press in ("up", "down", "reply", ""):
            self.assertIsNone(scrolls.press("reply", press))

    def test_at_its_edge_that_way_a_press_answers_the_edge_and_sends_nothing(self):
        scrolls = server.ReplyScroll()
        a = scrolls.opened()
        self.assertTrue(scrolls.report("end"))
        self.assertEqual(scrolls.press("reply", "left"), "end")
        self.assertEqual(scrolls.press("reply", "right"), "up")   # away from it, a scroll
        scrolls.report("top")
        self.assertEqual(scrolls.press("reply", "right"), "top")
        self.assertEqual(scrolls.press("reply", "left"), "down")
        self.assertEqual(scrolls.since(a)[1], ["up", "down"])   # no scroll event for an edge

    def test_a_reply_too_short_to_scroll_is_at_both_edges(self):
        scrolls = server.ReplyScroll()
        scrolls.opened()
        scrolls.report("both")
        self.assertEqual(scrolls.press("reply", "right"), "top")
        self.assertEqual(scrolls.press("reply", "left"), "end")

    def test_in_the_middle_a_press_scrolls(self):
        self.assertEqual(server.scroll_answer("reply", "right", "neither"), "up")
        self.assertEqual(server.scroll_answer("reply", "left", "neither"), "down")

    def test_an_edge_never_answers_on_another_page(self):
        for edge in server.REPLY_EDGES:
            for press in ("left", "right"):
                self.assertIsNone(server.scroll_answer("summary", press, edge))

    def test_only_an_edge_is_kept_and_it_is_forgotten_with_the_last_window(self):
        scrolls = server.ReplyScroll()
        scrolls.opened()
        scrolls.report("end")
        self.assertFalse(scrolls.report("middle"))
        self.assertEqual(scrolls.press("reply", "left"), "end")
        scrolls.closed()
        scrolls.opened()
        self.assertIsNone(scrolls.press("reply", "left"))   # forgotten: no edge yet, a walk
        scrolls.report("neither")
        self.assertEqual(scrolls.press("reply", "left"), "down")

    def test_each_window_gets_every_scroll_once_in_order(self):
        scrolls = server.ReplyScroll()
        a = scrolls.opened()
        scrolls.report("neither")
        scrolls.press("reply", "right")
        scrolls.press("reply", "right")   # two presses within one look are two scrolls
        scrolls.press("reply", "left")
        a, new = scrolls.since(a)
        self.assertEqual(new, ["up", "up", "down"])
        self.assertEqual(scrolls.since(a), (a, []))
        b = scrolls.opened()   # a window opened since gets no older scroll
        self.assertEqual(scrolls.since(b), (b, []))

    def test_one_window_closing_leaves_the_other_open(self):
        scrolls = server.ReplyScroll()
        scrolls.opened()
        scrolls.opened()
        scrolls.report("neither")
        scrolls.closed()
        self.assertEqual(scrolls.press("reply", "left"), "down")
        scrolls.closed()
        scrolls.closed()   # never below none
        self.assertIsNone(scrolls.press("reply", "left"))
        scrolls.opened()
        scrolls.report("neither")
        self.assertEqual(scrolls.press("reply", "left"), "down")

    def test_a_hung_up_client_is_gone_and_an_open_one_is_not(self):
        import socket
        a, b = socket.socketpair()
        try:
            self.assertFalse(server.client_gone(a))
            b.sendall(b"x")   # data waiting isn't a hang-up
            self.assertFalse(server.client_gone(a))
            a.recv(1)
            b.close()
            self.assertTrue(server.client_gone(a))
        finally:
            a.close()


# The phone and the row tap (specs/mac-visual-mobile.md).

TAILNET = "mac.example.ts.net:8443"
OWNER = "owner@example.com"   # a made-up Tailscale login, never a real one (decision 11)
UUID = "023F3A85-2DFF-4BA8-90FA-828F650460A7"   # a tab ID as Supacode's are on this Mac


class TailnetHost(unittest.TestCase):
    def test_the_name_from_tailscale_status_with_the_port(self):
        text = json.dumps({"Self": {"DNSName": "Mac.Example.ts.net.", "HostName": "mac"}})
        self.assertEqual(server.tailnet_host(text, "8443"), TAILNET)

    def test_none_without_a_port_a_name_or_a_status(self):
        good = json.dumps({"Self": {"DNSName": "mac.example.ts.net."}})
        self.assertIsNone(server.tailnet_host(good, ""))
        for text in ("", "not json", "[]", "{}", '{"Self": null}', '{"Self": {}}', '{"Self": {"DNSName": 3}}',
                     '{"Self": {"DNSName": ""}}', '{"Self": {"DNSName": "."}}', '{"Self": {"DNSName": "mac"}}',
                     '{"Self": {"DNSName": "mac.example.ts.net:99."}}', '{"Self": {"DNSName": "a b.ts.net."}}'):
            self.assertIsNone(server.tailnet_host(text, "8443"), text)


class TailnetOwner(unittest.TestCase):
    def test_the_owners_login_from_tailscale_status(self):
        text = json.dumps({"Self": {"DNSName": "mac.example.ts.net.", "UserID": 42},
                           "User": {"42": {"ID": 42, "LoginName": OWNER}, "7": {"ID": 7, "LoginName": "other@example.com"}}})
        self.assertEqual(server.tailnet_owner(text), OWNER)

    def test_none_without_one(self):
        for text in ("", "not json", "[]", "{}", '{"Self": {"UserID": 42}}', '{"Self": {}, "User": {}}',
                     '{"Self": {"UserID": 42}, "User": {"7": {"LoginName": "other@example.com"}}}',
                     '{"Self": {"UserID": 42}, "User": {"42": {}}}', '{"Self": {"UserID": 42}, "User": {"42": {"LoginName": ""}}}',
                     '{"Self": {"UserID": 42}, "User": {"42": {"LoginName": 3}}}', '{"Self": {"UserID": 42}, "User": []}'):
            self.assertIsNone(server.tailnet_owner(text), text)


class TailnetCaller(unittest.TestCase):
    """The tailnet listener's rule (decisions 11 and 12): the tailnet Host and the owner's one login."""

    def test_the_tailnet_host_with_the_owners_one_login(self):
        self.assertTrue(server.tailnet_caller(TAILNET, [OWNER], TAILNET, OWNER))

    def test_a_local_host_is_never_the_desk_there(self):
        for host in ("127.0.0.1:8789", "localhost:8789", "127.0.0.1:8788", "localhost:8788"):
            self.assertFalse(server.tailnet_caller(host, [OWNER], TAILNET, OWNER), host)
            self.assertFalse(server.tailnet_caller(host, [], TAILNET, OWNER), host)

    def test_anything_else(self):
        for logins in ([], [""], ["other@example.com"], [OWNER.upper()], [OWNER, OWNER], [OWNER, "x"]):
            self.assertFalse(server.tailnet_caller(TAILNET, logins, TAILNET, OWNER), logins)
        self.assertFalse(server.tailnet_caller(TAILNET, [OWNER], TAILNET, None))   # no owner found
        self.assertFalse(server.tailnet_caller(TAILNET, [OWNER], None, OWNER))     # no tailnet name
        for host in ("mac.example.ts.net", "mac.example.ts.net:443", "mac.example.ts.net:8788", "evil.ts.net:8443", ""):
            self.assertFalse(server.tailnet_caller(host, [OWNER], TAILNET, OWNER), host)


class Origins(unittest.TestCase):
    def test_the_desk_pages(self):
        for origin in ("http://127.0.0.1:8788", "http://localhost:8788"):
            self.assertTrue(server.desk_origin(origin, 8788), origin)
        for origin in (None, "", "null", "http://evil.example", "https://127.0.0.1:8788", "http://127.0.0.1:8787",
                       "https://" + TAILNET, "http://127.0.0.1:8788/"):
            self.assertFalse(server.desk_origin(origin, 8788), origin)

    def test_the_tailnet_page(self):
        self.assertTrue(server.tailnet_origin("https://" + TAILNET, TAILNET))
        self.assertFalse(server.tailnet_origin("https://" + TAILNET, None))   # the name unknown
        for origin in (None, "", "null", "http://" + TAILNET, "https://mac.example.ts.net", "http://127.0.0.1:8789",
                       "http://evil.example", "https://" + TAILNET + "/"):
            self.assertFalse(server.tailnet_origin(origin, TAILNET), origin)


class TabIDs(unittest.TestCase):
    def test_supacode_ids(self):
        for tab in (UUID, "FX-A3", "a_b.c", "a" * 64):
            self.assertTrue(server.valid_tab(tab), tab)

    def test_anything_else(self):
        for tab in ("", "-A3", "A3 B", "A3/../B", "é1", "A3\n", "a" * 65, '{"tab":"A3"}'):
            self.assertFalse(server.valid_tab(tab), tab)

    def test_the_line_ends_in_a_newline(self):
        self.assertEqual(server.focus_line(UUID), ('{"tab":"%s"}\n' % UUID).encode())


class StandInListener:
    """A stand-in for the listener's run/focus.sock: what each client sent, byte for byte."""

    def __init__(self, path):
        import socket
        import threading
        self.lines = []
        self.sock = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        self.sock.bind(path)
        self.sock.listen(1)
        self.thread = threading.Thread(target=self.serve, daemon=True)
        self.thread.start()

    def serve(self):
        while True:
            try:
                client, _ = self.sock.accept()
            except OSError:
                return
            data = b""
            while True:
                chunk = client.recv(4096)
                if not chunk:
                    break
                data += chunk
            client.close()
            self.lines.append(data)

    def wait(self, count):
        import time
        for _ in range(100):
            if len(self.lines) >= count:
                return self.lines
            time.sleep(0.01)
        return self.lines

    def close(self):
        self.sock.close()


class SendFocus(unittest.TestCase):
    def setUp(self):
        self.run = tempfile.mkdtemp(dir="/tmp")   # a short path: a Unix socket's is at most 104 bytes
        self.addCleanup(shutil.rmtree, self.run)
        self.path = os.path.join(self.run, "focus.sock")

    def test_the_line_reaches_the_listener(self):
        listener = StandInListener(self.path)
        self.addCleanup(listener.close)
        self.assertTrue(server.send_focus(self.path, UUID))
        self.assertEqual(listener.wait(1), [('{"tab":"%s"}\n' % UUID).encode()])

    def test_no_listener(self):
        self.assertFalse(server.send_focus(self.path, UUID))
        open(self.path, "w").close()   # a file left that isn't a socket
        self.assertFalse(server.send_focus(self.path, UUID))


class FakeBoard:
    def latest(self):
        return {}, "{}"


class QuietHandler(server.Handler):
    def log_message(self, *args):
        pass


class FocusEndpoint(unittest.TestCase):
    """POST /focus and decision 10 through a live server on port 0, its status a fixed {} (no
    Supacode, claude or tailscale command runs)."""

    def setUp(self):
        import threading
        self.run = tempfile.mkdtemp(dir="/tmp")
        self.addCleanup(shutil.rmtree, self.run)
        os.makedirs(os.path.join(self.run, "visual"))   # as main makes it
        sides = {}
        for side in ("desk", "phone"):   # decision 12: the desk's listener and the one serve proxies to
            httpd = server.ThreadingHTTPServer(("127.0.0.1", 0), QuietHandler)
            httpd.daemon_threads = True
            # Each its own reply scroll (decision 15), the desk's /scroll reading the phone's in Mac mode.
            httpd.run_dir, httpd.board, httpd.scrolls, httpd.highlights = self.run, FakeBoard(), server.ReplyScroll(), None
            httpd.tailnet_side, httpd.phone_scrolls = side == "phone", None
            httpd.tailnet, httpd.owner = (TAILNET, OWNER) if side == "phone" else (None, None)
            threading.Thread(target=httpd.serve_forever, daemon=True).start()
            self.addCleanup(httpd.server_close)
            self.addCleanup(httpd.shutdown)
            sides[side] = httpd
        self.desk, self.phone = sides["desk"], sides["phone"]
        self.desk.phone_scrolls = self.phone.scrolls
        self.scrolls = self.desk.scrolls
        self.port = self.desk.server_address[1]
        self.local = "127.0.0.1:%d" % self.port

    def headers(self, side, host, origin, login):
        """A request's headers: by default the desk page's, or on the phone's listener the tailnet
        page's with the owner's login, as `tailscale serve` sets it for his devices. host, origin
        ("auto", None for none, or one) and login ("owner", None for none, or one) override them."""
        phone = side == "phone"
        headers = {"Host": host or (TAILNET if phone else self.local)}
        if origin == "auto":
            origin = "https://" + TAILNET if phone else "http://" + self.local
        if origin is not None:
            headers["Origin"] = origin
        if login is not None and (phone or login != "owner"):   # a login named outright goes to the desk too
            headers["Tailscale-User-Login"] = OWNER if login == "owner" else login
        return headers

    def post(self, path, body, side="desk", host=None, origin="auto", login="owner"):
        import http.client
        port = (self.phone if side == "phone" else self.desk).server_address[1]
        conn = http.client.HTTPConnection("127.0.0.1", port, timeout=5)
        conn.request("POST", path, body=body.encode("utf-8"), headers=self.headers(side, host, origin, login))
        response = conn.getresponse()
        answer = (response.status, response.read().decode())
        conn.close()
        return answer

    def get(self, path, side="desk", host=None, login="owner"):
        """(status, the response) of a GET; the body read only for a short answer, not a stream."""
        import http.client
        port = (self.phone if side == "phone" else self.desk).server_address[1]
        conn = http.client.HTTPConnection("127.0.0.1", port, timeout=5)
        conn.request("GET", path, headers=self.headers(side, host, None, login))
        response = conn.getresponse()
        if response.status != 200 or path in ("/", "/health", "/status"):
            response.read()
        answer = (response.status, response)
        self.addCleanup(conn.close)
        return answer

    def listener(self):
        listener = StandInListener(os.path.join(self.run, "focus.sock"))
        self.addCleanup(listener.close)
        return listener

    def test_a_tap_from_the_desk_and_from_the_phone_reaches_the_listener(self):
        listener = self.listener()
        self.assertEqual(self.post("/focus", UUID), (202, "sent\n"))
        self.assertEqual(self.post("/focus", "FX-A3", side="phone"), (202, "sent\n"))
        self.assertEqual(listener.wait(2), [('{"tab":"%s"}\n' % UUID).encode(), b'{"tab":"FX-A3"}\n'])

    def test_no_listener(self):
        self.assertEqual(self.post("/focus", UUID), (503, "no listener\n"))

    def test_another_host_or_origin_is_refused_before_the_listener(self):
        listener = self.listener()
        self.assertEqual(self.post("/focus", UUID, host="evil.example:%d" % self.port), (403, "forbidden\n"))
        for origin in (None, "null", "http://evil.example", "https://" + TAILNET, "https://" + TAILNET + ".evil.example"):
            self.assertEqual(self.post("/focus", UUID, origin=origin), (403, "forbidden\n"), origin)
        for origin in (None, "http://evil.example", "http://" + self.local, "http://" + TAILNET):
            self.assertEqual(self.post("/focus", UUID, side="phone", origin=origin), (403, "forbidden\n"), origin)
        self.assertEqual(listener.wait(1), [])

    # Decision 12: which listener a request reached says where it came from, never its Host.

    def test_the_desk_listener_never_answers_the_tailnet(self):
        listener = self.listener()
        for login in (None, OWNER):
            self.assertEqual(self.get("/health", host=TAILNET, login=login)[0], 403, login)
            self.assertEqual(self.post("/focus", "FX-A3", host=TAILNET, origin="https://" + TAILNET,
                                       login=login), (403, "forbidden\n"), login)
        self.assertEqual(listener.wait(1), [])

    def test_a_local_host_on_the_phones_listener_is_refused(self):
        listener = self.listener()
        phone_port = self.phone.server_address[1]
        for host in ("127.0.0.1:%d" % phone_port, "localhost:%d" % phone_port, self.local, "localhost:%d" % self.port):
            for login in (None, "owner"):
                self.assertEqual(self.get("/health", side="phone", host=host, login=login)[0], 403, (host, login))
                self.assertEqual(self.get("/status-events", side="phone", host=host, login=login)[0], 403, (host, login))
                for origin in ("http://" + host, "https://" + TAILNET):
                    self.assertEqual(self.post("/focus", "FX-A3", side="phone", host=host, origin=origin, login=login),
                                     (403, "forbidden\n"), (host, origin, login))
        self.assertEqual(listener.wait(1), [])
        self.assertEqual(self.scrolls.windows, 0)

    def test_every_post_on_the_phones_listener_needs_the_tailnet_origin(self):
        for path, body in (("/page", "up"), ("/scroll", "left"), ("/reply-edge", "end"), ("/focus", "FX-A3"),
                           ("/view", "reply")):
            for origin in (None, "null", "http://evil.example", "http://" + self.local):
                self.assertEqual(self.post(path, body, side="phone", origin=origin), (403, "forbidden\n"), (path, origin))
        self.assertFalse(os.path.exists(os.path.join(self.run, "visual", "page")))
        self.assertEqual(self.post("/page", "up", side="phone")[0], 200)   # the tailnet page's own Origin

    def test_a_bad_body_is_refused_before_the_listener(self):
        listener = self.listener()
        for body in ("", "!", "A3 B", "-A3", '{"tab":"A3"}', "a" * 65):
            self.assertEqual(self.post("/focus", body), (400, "bad tab\n"), body)
        self.assertEqual(listener.wait(1), [])

    def test_the_page_refuses_to_be_framed(self):
        for side in ("desk", "phone"):
            status, response = self.get("/", side=side)
            self.assertEqual(status, 200, side)
            self.assertEqual(response.getheader("X-Frame-Options"), "DENY", side)
            self.assertEqual(response.getheader("Content-Security-Policy"), "frame-ancestors 'none'", side)

    def test_the_other_posts_keep_their_own_limit(self):
        self.assertEqual(self.post("/page", "a" * 17, origin=None), (400, "bad page\n"))

    def test_a_tailnet_window_never_steers_the_d_pads_scroll(self):
        status, response = self.get("/status-events", side="phone")
        self.assertEqual(status, 200)
        response.fp.readline()   # its first event: the stream is open
        self.assertEqual(self.post("/reply-edge", "neither", side="phone"), (200, "ok\n"))
        self.assertEqual(self.scrolls.windows, 0)
        self.assertIsNone(self.scrolls.edge)
        self.assertEqual((self.phone.scrolls.windows, self.phone.scrolls.edge), (1, "neither"))   # its own
        self.assertEqual(self.post("/reply-edge", "sideways", side="phone"), (400, "bad edge\n"))
        # The desk's edge is still taken.
        self.assertEqual(self.post("/reply-edge", "end", origin=None), (200, "ok\n"))
        self.assertEqual(self.scrolls.edge, "end")
        # Out of Mac mode, a phone on its reply view still never takes the D-pad's press.
        self.assertEqual(self.post("/view", "reply", side="phone"), (200, "ok\n"))
        self.assertEqual(self.post("/scroll", "left", origin=None), (200, "no\n"))   # the desk's page isn't reply

    # Decisions 14 and 15: in Mac mode the phone's shown reply view takes left and right.

    def mac_mode(self, on=True):
        flag = os.path.join(self.run, "remote", "active")
        if on:
            os.makedirs(os.path.dirname(flag), exist_ok=True)
            open(flag, "w").close()
        elif os.path.exists(flag):
            os.remove(flag)

    def stream(self, side):
        """An open /status-events stream on that listener, its first event read."""
        status, response = self.get("/status-events", side=side)
        self.assertEqual(status, 200)
        response.fp.readline()
        return response

    def scrolls_seen(self, response, wait=1.0):
        """The scroll events a stream got within wait seconds."""
        import socket
        response.fp.raw._sock.settimeout(wait)
        seen = []
        try:
            while True:
                line = response.fp.readline()
                if not line:
                    break
                if line.startswith(b"data: ") and b'"scroll"' in line:
                    seen.append(json.loads(line[6:])["scroll"])
        except (socket.timeout, OSError):
            pass
        return seen

    def test_in_mac_mode_the_phones_reply_view_takes_the_scroll(self):
        desk, phone = self.stream("desk"), self.stream("phone")
        self.assertEqual(self.post("/page", "reply", origin=None)[1], "reply\n")   # the desk on its reply too
        self.post("/reply-edge", "neither", origin=None)
        self.post("/reply-edge", "neither", side="phone")
        self.post("/view", "reply", side="phone")
        self.mac_mode()
        self.assertEqual(self.post("/scroll", "right", origin=None), (200, "up\n"))
        self.assertEqual(self.scrolls_seen(phone), ["up"])
        self.assertEqual(self.scrolls_seen(desk, 0.3), [])   # never the desk's window
        # The phone's reply at its end: the edge answered, nothing sent.
        self.post("/reply-edge", "end", side="phone")
        self.assertEqual(self.post("/scroll", "left", origin=None), (200, "end\n"))

    def test_in_mac_mode_another_phone_view_walks_the_tabs(self):
        self.stream("phone")
        self.post("/page", "reply", origin=None)
        self.post("/reply-edge", "neither", origin=None)
        self.stream("desk")
        self.post("/reply-edge", "neither", side="phone")
        self.mac_mode()
        for view in ("sidebar", "summary", "spoken", "norow"):
            self.post("/view", view, side="phone")
            self.assertEqual(self.post("/scroll", "left", origin=None), (200, "no\n"), view)

    def test_a_hidden_or_closed_phone_leaves_the_scroll_to_the_desk(self):
        desk = self.stream("desk")
        self.post("/page", "reply", origin=None)
        self.post("/reply-edge", "neither", origin=None)
        self.mac_mode()
        # No phone window at all: the desk's, as before Mac mode.
        self.assertEqual(self.post("/scroll", "right", origin=None), (200, "up\n"))
        phone = self.stream("phone")
        self.post("/reply-edge", "neither", side="phone")
        self.post("/view", "reply", side="phone")
        self.post("/view", "hidden", side="phone")   # its browser went to the background
        self.assertEqual(self.post("/scroll", "left", origin=None), (200, "down\n"))
        self.assertEqual(self.scrolls_seen(desk), ["up", "down"])   # each stream read once: a timeout ends it
        self.assertEqual(self.scrolls_seen(phone, 0.3), [])

    def test_out_of_mac_mode_the_desk_keeps_the_scroll(self):
        desk, phone = self.stream("desk"), self.stream("phone")
        self.post("/page", "reply", origin=None)
        self.post("/reply-edge", "neither", origin=None)
        self.post("/reply-edge", "neither", side="phone")
        self.post("/view", "reply", side="phone")
        self.mac_mode(False)
        self.assertEqual(self.post("/scroll", "right", origin=None), (200, "up\n"))
        self.assertEqual(self.scrolls_seen(desk), ["up"])
        self.assertEqual(self.scrolls_seen(phone, 0.3), [])

    def steps_seen(self, response, wait=1.0):
        """The step events a stream got within wait seconds (read once: a timeout ends the stream)."""
        import socket
        response.fp.raw._sock.settimeout(wait)
        seen = []
        try:
            while True:
                line = response.fp.readline()
                if not line:
                    break
                if line.startswith(b"data: ") and b'"step"' in line:
                    seen.append(json.loads(line[6:])["step"])
        except (socket.timeout, OSError):
            pass
        return seen

    def page_file(self):
        try:
            with open(os.path.join(self.run, "visual", "page")) as f:
                return f.read().strip()
        except OSError:
            return None

    def test_in_mac_mode_up_and_down_step_the_phones_views(self):
        desk, phone = self.stream("desk"), self.stream("phone")
        self.post("/page", "spoken", origin=None)
        self.post("/view", "summary", side="phone")
        self.mac_mode()
        self.assertEqual(self.post("/page", "up", origin=None), (200, "phone\n"))
        self.assertEqual(self.post("/page", "down", origin=None), (200, "phone\n"))
        self.assertEqual(self.page_file(), "spoken")   # the desk's page stays
        self.assertEqual(self.post("/page", "reply", origin=None), (200, "reply\n"))   # a name: the desk's
        self.assertEqual(self.steps_seen(phone), ["up", "down"])
        self.assertEqual(self.steps_seen(desk, 0.3), [])

    def test_up_and_down_stay_the_desks_out_of_mac_mode_or_with_the_phone_hidden(self):
        phone = self.stream("phone")
        self.post("/page", "summary", origin=None)
        self.post("/view", "summary", side="phone")
        self.assertEqual(self.post("/page", "up", origin=None), (200, "spoken\n"))    # Mac mode off
        self.mac_mode()
        self.post("/view", "hidden", side="phone")
        self.assertEqual(self.post("/page", "up", origin=None), (200, "reply\n"))      # the phone hidden
        self.assertEqual(self.steps_seen(phone, 0.3), [])

    def test_a_view_is_one_of_the_phones(self):
        for body in ("", "status", "page", "REPLY", "a" * 17):
            self.assertEqual(self.post("/view", body, side="phone")[0], 400, body)
        self.assertEqual(self.post("/view", "reply", side="phone", origin=None)[0], 403)   # the tailnet Origin
        self.assertEqual(self.post("/view", "spoken"), (200, "ok\n"))   # a narrow desk window, kept apart

    # Decision 11: on the phone's listener, only the owner's own devices.

    ROUTES = ("/", "/health", "/status", "/events", "/status-events", "/vendor/marked.min.js")

    def test_every_route_on_the_phones_listener_needs_the_owners_login(self):
        listener = self.listener()
        for login in (None, "someone@example.com", OWNER.upper(), OWNER + " ", ""):
            for path in self.ROUTES:
                self.assertEqual(self.get(path, side="phone", login=login)[0], 403, (path, login))
            for path, body in (("/focus", "FX-A3"), ("/page", "up"), ("/scroll", "left"), ("/reply-edge", "end")):
                self.assertEqual(self.post(path, body, side="phone", login=login)[0], 403, (path, login))
        self.assertEqual(listener.wait(1), [])
        self.assertIsNone(self.scrolls.edge)
        self.assertFalse(os.path.exists(os.path.join(self.run, "visual", "page")))

    def test_two_logins_are_refused(self):
        import http.client
        conn = http.client.HTTPConnection("127.0.0.1", self.phone.server_address[1], timeout=5)
        conn.putrequest("GET", "/health", skip_host=True)
        conn.putheader("Host", TAILNET)
        conn.putheader("Tailscale-User-Login", OWNER)
        conn.putheader("Tailscale-User-Login", OWNER)
        conn.endheaders()
        response = conn.getresponse()
        response.read()
        conn.close()
        self.assertEqual(response.status, 403)

    def test_the_owners_devices_reach_every_route(self):
        for path in ("/", "/health", "/status"):
            self.assertEqual(self.get(path, side="phone")[0], 200, path)

    def test_no_owner_login_found_refuses_the_whole_tailnet(self):
        self.phone.owner = None
        self.assertEqual(self.get("/health", side="phone")[0], 403)
        self.assertEqual(self.post("/focus", "FX-A3", side="phone"), (403, "forbidden\n"))

    def test_the_desk_needs_no_login(self):
        self.assertEqual(self.get("/health")[0], 200)
        self.assertEqual(self.get("/health", host="localhost:%d" % self.port)[0], 200)

    # Step 9: the page as an installed app, its manifest and icons behind GET /'s own guards.

    APP_FILES = (("/manifest.webmanifest", "application/manifest+json"),
                 ("/icons/icon-192.png", "image/png"), ("/icons/icon-512.png", "image/png"))

    def fetch(self, path, side="desk", host=None, login="owner"):
        """(status, Content-Type, body, the frame guard) of a GET."""
        status, response = self.get(path, side=side, host=host, login=login)
        body = response.read() if status == 200 else b""
        guard = (response.getheader("X-Frame-Options"), response.getheader("Content-Security-Policy"))
        return status, response.getheader("Content-Type"), body, guard

    def test_the_app_files_on_both_listeners_for_the_owner(self):
        for side in ("desk", "phone"):
            for path, kind in self.APP_FILES:
                status, content_type, body, guard = self.fetch(path, side=side)
                self.assertEqual((status, content_type), (200, kind), (side, path))
                self.assertTrue(body, (side, path))
                self.assertEqual(guard, ("DENY", "frame-ancestors 'none'"), (side, path))
            self.assertEqual(self.fetch("/manifest.webmanifest", host="localhost:%d" % self.port)[0], 200)

    def test_the_app_files_refused_as_the_page_is(self):
        phone_port = self.phone.server_address[1]
        for path, _ in self.APP_FILES:
            for login in (None, "someone@example.com", OWNER.upper()):
                self.assertEqual(self.fetch(path, side="phone", login=login)[0], 403, (path, login))
            for host in ("127.0.0.1:%d" % phone_port, self.local, "localhost:%d" % self.port):
                self.assertEqual(self.fetch(path, side="phone", host=host)[0], 403, (path, host))
            for host in ("evil.example:%d" % self.port, TAILNET, "127.0.0.1:8788"):
                self.assertEqual(self.fetch(path, host=host)[0], 403, (path, host))
        self.phone.owner = None
        self.assertEqual(self.fetch("/manifest.webmanifest", side="phone")[0], 403)

    def test_no_other_icon(self):
        for path in ("/icons/icon-64.png", "/icons/../manifest.webmanifest", "/icons/", "/manifest.json"):
            self.assertEqual(self.fetch(path)[0], 404, path)

    def test_the_manifest_installs_and_names_its_icons_sizes(self):
        manifest = json.loads(self.fetch("/manifest.webmanifest")[2])
        self.assertTrue(manifest["name"] and manifest["short_name"])
        self.assertEqual((manifest["start_url"], manifest["scope"], manifest["display"]), ("/", "/", "standalone"))
        self.assertNotIn("related_applications", manifest)
        self.assertNotIn("prefer_related_applications", manifest)
        sizes = set()
        for icon in manifest["icons"]:
            self.assertEqual(icon["type"], "image/png")
            body = self.fetch(icon["src"], side="phone")[2]
            self.assertEqual(body[:8], b"\x89PNG\r\n\x1a\n", icon["src"])
            width, height = struct.unpack(">II", body[16:24])   # IHDR's first fields
            self.assertEqual("%dx%d" % (width, height), icon["sizes"], icon["src"])
            sizes.add((icon["sizes"], icon.get("purpose", "any")))
        for size in ("192x192", "512x512"):
            self.assertIn((size, "any"), sizes)


if __name__ == "__main__":
    unittest.main()
