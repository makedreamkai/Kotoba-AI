import unittest

from soniox_core import (
    SonioxError,
    Transcript,
    build_config,
    parse_env,
    server_url,
    tail,
)


def tok(text, status="original", final=True, lang="ja", end_ms=None):
    t = {"text": text, "translation_status": status, "is_final": final, "language": lang}
    if end_ms is not None:
        t["end_ms"] = end_ms
    return t


class ParseEnvTest(unittest.TestCase):
    def test_reads_key_value_pairs(self):
        text = "﻿# 注释\nSONIOX_API_KEY=abc123\nexport SONIOX_REGION=\"jp\"\n\n坏行\n"
        self.assertEqual(parse_env(text), {"SONIOX_API_KEY": "abc123", "SONIOX_REGION": "jp"})


class ConfigTest(unittest.TestCase):
    def test_two_way_translation_without_api_key_field(self):
        cfg = build_config("zh", "ja")
        self.assertEqual(cfg["model"], "stt-rt-v6")
        self.assertEqual(cfg["audio_format"], "pcm_s16le")
        self.assertEqual(cfg["sample_rate"], 16000)
        self.assertEqual(cfg["num_channels"], 1)
        self.assertEqual(cfg["translation"], {"type": "two_way", "language_a": "zh", "language_b": "ja"})
        self.assertEqual(cfg["language_hints"], ["zh", "ja"])
        self.assertTrue(cfg["enable_endpoint_detection"])
        self.assertNotIn("api_key", cfg)

    def test_region_selects_host(self):
        self.assertEqual(server_url(""), "wss://stt-rt.soniox.com/transcribe-websocket")
        self.assertEqual(server_url("jp"), "wss://stt-rt.jp.soniox.com/transcribe-websocket")


class TranscriptTest(unittest.TestCase):
    def test_non_final_tokens_are_replaced_by_each_response(self):
        t = Transcript()
        t.feed({"tokens": [tok("こん", final=False)]})
        t.feed({"tokens": [tok("こんにちは", final=False), tok("你好", "translation", final=False, lang="zh")]})
        self.assertEqual(t.current(), ("こんにちは", "你好"))

    def test_final_tokens_accumulate_and_pending_follows(self):
        t = Transcript()
        t.feed({"tokens": [tok("今日は"), tok("いい", final=False)]})
        t.feed({"tokens": [tok("いい天気")]})
        self.assertEqual(t.current(), ("今日はいい天気", ""))

    def test_end_token_completes_segment(self):
        t = Transcript()
        done = t.feed({"tokens": [tok("はい"), tok("好的", "translation", lang="zh"), tok("<end>", "none")]})
        self.assertEqual(done, [("ja", "はい", "好的")])
        self.assertEqual(t.current(), ("", ""))

    def test_flush_returns_unfinished_segment_once(self):
        t = Transcript()
        t.feed({"tokens": [tok("你好", lang="zh")]})
        self.assertEqual(t.flush(), [("zh", "你好", "")])
        self.assertEqual(t.flush(), [])

    def test_latency_measured_against_end_of_spoken_audio(self):
        t = Transcript()
        t.feed({"tokens": [tok("はい", end_ms=1000)]}, audio_now_ms=1600)
        t.feed({"tokens": [tok("好的", "translation", lang="zh")]}, audio_now_ms=2100)
        self.assertEqual(t.original_latencies, [600])
        self.assertEqual(t.translation_latencies, [1100])

    def test_error_response_raises(self):
        with self.assertRaisesRegex(SonioxError, "unauthenticated"):
            Transcript().feed({"tokens": [], "error_code": 401, "error_type": "unauthenticated", "error_message": "bad"})


class TailTest(unittest.TestCase):
    def test_keeps_end_of_text_within_display_width(self):
        self.assertEqual(tail("abcdef", 4), "cdef")
        self.assertEqual(tail("今日はいい天気", 6), "い天気")
        self.assertEqual(tail("短", 10), "短")


if __name__ == "__main__":
    unittest.main()
