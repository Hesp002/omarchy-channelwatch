import importlib.machinery
import importlib.util
import json
import os
import re
import sys
import tempfile
import time
import unittest
import urllib.error
from pathlib import Path
from unittest import mock

sys.dont_write_bytecode = True
ROOT = Path(__file__).resolve().parent.parent
loader = importlib.machinery.SourceFileLoader("channelwatch", str(ROOT / "bin/channelwatch"))
cw = importlib.util.module_from_spec(importlib.util.spec_from_loader("channelwatch", loader))
loader.exec_module(cw)

CID = "UC" + "a" * 22


def vid(n):
    return "video%06d" % n


def feed(*entries, name="Chan"):
    rows = "".join(
        f'<entry><yt:videoId>{i}</yt:videoId><title>{title}</title>'
        f'<link rel="alternate" href="https://www.youtube.com/{"shorts/" if short else "watch?v="}{i}"/>'
        f'<published>{time.strftime("%Y-%m-%dT%H:%M:%S+00:00", time.gmtime(when))}</published></entry>'
        for i, title, when, short in entries)
    return (f'<feed xmlns:yt="{cw.NS["yt"]}" xmlns="{cw.NS["a"]}"><title>x</title>'
            f'<author><name>{name}</name></author>{rows}</feed>').encode()


class Base(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        env = mock.patch.dict(os.environ, {"XDG_DATA_HOME": tmp.name})
        env.start()
        self.addCleanup(env.stop)
        self.now = int(time.time())
        self.entries = [(vid(1), "Old", self.now - 1000, False)]
        self.pages = {}
        net = mock.patch.object(cw, "fetch", self.fetch)
        net.start()
        self.addCleanup(net.stop)

    def fetch(self, url, limit):
        if "channel_id=" in url:
            if self.entries is None:
                raise cw.Failure("network")
            return feed(*self.entries)
        if url in self.pages:
            return self.pages[url]
        raise cw.Failure("not_found")

    def news(self):
        return [v["id"] for v in cw.view(cw.load())["videos"] if v["new"]]


class News(Base):
    def test_existing_videos_are_not_news_and_later_ones_are(self):
        cw.add(CID)
        self.assertEqual(self.news(), [])
        self.entries.insert(0, (vid(2), "New", self.now + 60, False))
        cw.check(True)
        self.assertEqual(self.news(), [vid(2)])

    def test_cleared_stays_cleared_and_uncleared_survives_leaving_the_feed(self):
        cw.add(CID)
        self.entries = [(vid(2), "A", self.now + 60, False), (vid(3), "B", self.now + 61, False)]
        cw.check(True)
        cw.clear([vid(2)])
        cw.check(True)
        self.assertEqual(self.news(), [vid(3)])
        self.entries = [(vid(100 + i), "x", self.now + 100 + i, False) for i in range(50)]
        cw.check(True)
        self.assertIn(vid(3), self.news())
        self.assertNotIn(vid(2), self.news())

    def test_shorts_are_hidden_until_enabled_and_then_only_later_ones_are_news(self):
        cw.add(CID)
        self.entries = [(vid(2), "S", self.now + 60, True)]
        cw.check(True)
        self.assertNotIn(vid(2), [v["id"] for v in cw.view(cw.load())["videos"]])
        cw.set_shorts(CID, True)
        self.assertEqual(self.news(), [])
        self.entries = [(vid(3), "S2", self.now + 70, True)]
        cw.check(True)
        self.assertEqual(self.news(), [vid(3)])

    def test_failed_check_keeps_videos_and_flags_the_channel(self):
        cw.add(CID)
        self.entries = None
        cw.check(True)
        doc = cw.view(cw.load())
        self.assertTrue(doc["channels"][0]["failed"])
        self.assertEqual(len(doc["videos"]), 1)

    def test_recent_check_is_not_repeated_unless_forced(self):
        cw.add(CID)
        cw.check(True)
        self.entries = [(vid(2), "New", self.now + 60, False)]
        cw.check(False)
        self.assertEqual(self.news(), [])

    def test_unreadable_state_is_not_overwritten(self):
        cw.add(CID)
        path = Path(cw.data_dir()) / "state.json"
        path.write_text("{broken")
        with self.assertRaises(cw.Failure):
            cw.set_shorts(CID, True)
        self.assertEqual(path.read_text(), "{broken")


class Schedule(Base):
    def due_in(self):
        state = cw.load()
        due = cw.view(state)["next_check"]
        return due and (due - state["last_check"]) // 60

    def test_each_interval_sets_the_next_check(self):
        cw.add(CID)
        cw.check(True)
        self.assertEqual(self.due_in(), 30)
        for minutes in cw.INTERVALS:
            cw.run(["every", str(minutes)])
            self.assertEqual(self.due_in(), minutes)

    def test_other_intervals_are_refused(self):
        for value in ("1", "-30", "x", ""):
            with self.assertRaises(SystemExit):
                cw.run(["every", value])

    def test_nothing_is_due_without_channels(self):
        self.assertEqual(self.due_in(), 0)

    def test_a_missed_check_is_retried_soon_but_a_gone_channel_is_not(self):
        cw.add(CID)
        cw.run(["every", "1440"])
        self.entries = None
        cw.check(True)
        self.assertEqual(self.due_in(), 30)
        with mock.patch.object(cw, "fetch", side_effect=cw.Failure("not_found")):
            cw.check(True)
        self.assertEqual(self.due_in(), 1440)

    def test_the_old_on_off_switch_carries_over(self):
        os.makedirs(cw.data_dir())
        path = Path(cw.data_dir()) / "state.json"
        for auto, every in ((True, 30), (False, 0)):
            path.write_text(json.dumps({"auto": auto}))
            self.assertEqual(cw.load()["every"], every)

    def test_the_panel_offers_exactly_the_accepted_intervals(self):
        strings = json.loads((ROOT / "i18n/en.json").read_text())
        self.assertIn(str(list(cw.INTERVALS)) + ".map", (ROOT / "Panel.qml").read_text())
        for minutes in cw.INTERVALS:
            self.assertIn(f"every.{minutes}", strings)


class Resolve(Base):
    def test_accepted_inputs(self):
        page = f'<link rel="canonical" href="https://www.youtube.com/channel/{CID}">'.encode()
        self.pages = {
            "https://www.youtube.com/@Some.One": page,
            "https://www.youtube.com/c/Old": page,
            "https://www.youtube.com/oembed?format=json&url=https%3A%2F%2Fwww.youtube.com%2Fwatch%3Fv%3D" + vid(1):
                json.dumps({"author_url": "https://www.youtube.com/@Some.One"}).encode(),
        }
        for text in (CID, "@Some.One", "Some.One", "youtube.com/@Some.One/videos", "https://www.youtube.com/c/Old",
                     f"https://m.youtube.com/channel/{CID}/videos", f"https://youtu.be/{vid(1)}?si=x",
                     f"https://www.youtube.com/watch?v={vid(1)}&t=3", f"https://www.youtube.com/shorts/{vid(1)}"):
            self.assertEqual(cw.resolve(text), CID, text)

    def test_rejected_inputs(self):
        for text in ("", "two words", "https://example.com/@x", "https://youtube.com.evil.test/@x",
                     "https://www.youtube.com/playlist?list=x", "https://youtu.be/bad", "--force/../x"):
            with self.assertRaises(cw.Failure, msg=text):
                cw.resolve(text)


class Retry(unittest.TestCase):
    def attempt(self, *outcomes):
        """Runs fetch against these outcomes; returns (result or error code, tries, sleeps)."""
        def outcome(o):
            if isinstance(o, int):
                return urllib.error.HTTPError("u", o, "", {}, None)
            if isinstance(o, Exception):
                return o
            reply = mock.MagicMock()
            reply.__enter__.return_value.read.return_value = o
            return reply
        with mock.patch.object(cw.urllib.request, "build_opener") as opener, mock.patch.object(cw.time, "sleep") as sleep:
            opener.return_value.open.side_effect = [outcome(o) for o in outcomes]
            try:
                result = cw.fetch("https://www.youtube.com/x", 100)
            except cw.Failure as e:
                result = str(e)
            return result, opener.return_value.open.call_count, sleep.call_count

    def test_passing_errors_are_retried(self):
        self.assertEqual(self.attempt(503, b"ok"), (b"ok", 2, 1))
        self.assertEqual(self.attempt(TimeoutError(), 500, b"ok"), (b"ok", 3, 2))

    def test_gives_up_after_the_last_retry(self):
        self.assertEqual(self.attempt(503, 503, 503, 503), ("network", 4, 3))

    def test_final_answers_are_not_retried(self):
        self.assertEqual(self.attempt(404), ("not_found", 1, 0))
        self.assertEqual(self.attempt(429), ("network", 1, 0))


class Untrusted(Base):
    def test_markup_is_kept_as_text_and_control_characters_go(self):
        body = feed((vid(1), "&lt;img src='x'&gt;\n&#9;hi", 1, False))
        self.assertEqual(cw.parse_feed(body)[1][0]["title"], "<img src='x'> hi")

    def test_bad_ids_and_doctype_are_rejected(self):
        self.assertEqual(cw.parse_feed(feed(("../../etc", "t", 1, False)))[1], [])
        with self.assertRaises(cw.Failure):
            cw.parse_feed(b"<!DOCTYPE x>" + feed())

    def test_every_text_element_is_plain_and_shared_sinks_get_no_feed_text(self):
        qml = (ROOT / "Panel.qml").read_text()
        self.assertEqual(re.findall(r"^.*\bText \{.*$", qml, re.M), ["  component Label: Text {"])
        self.assertIn("component Label: Text {\n    textFormat: Text.PlainText", qml)
        for line in re.findall(r"(?:tooltipText|placeholderText):.*", qml):
            self.assertNotRegex(line, r"entry|title|\.name")


if __name__ == "__main__":
    unittest.main()
