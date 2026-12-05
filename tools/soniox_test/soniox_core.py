"""Soniox 实时转写翻译：与网络、麦克风无关的纯逻辑。"""

import unicodedata

MODEL = "stt-rt-v6"
SAMPLE_RATE = 16000


class SonioxError(Exception):
    pass


def parse_env(text):
    values = {}
    for line in text.lstrip("﻿").splitlines():
        line = line.strip().removeprefix("export ")
        if line.startswith("#") or "=" not in line:
            continue
        key, value = line.split("=", 1)
        values[key.strip()] = value.strip().strip("\"'")
    return values


def server_url(region):
    host = f"stt-rt.{region}.soniox.com" if region else "stt-rt.soniox.com"
    return f"wss://{host}/transcribe-websocket"


def build_config(language_a, language_b):
    return {
        "model": MODEL,
        "audio_format": "pcm_s16le",
        "sample_rate": SAMPLE_RATE,
        "num_channels": 1,
        "language_hints": [language_a, language_b],
        "enable_language_identification": True,
        "enable_endpoint_detection": True,
        "translation": {"type": "two_way", "language_a": language_a, "language_b": language_b},
    }


class Transcript:
    """把 Soniox 返回的 token 拼成一句句的（语言, 原文, 译文）。"""

    def __init__(self):
        self.original_latencies = []
        self.translation_latencies = []
        self._spoken_end_ms = None
        self._reset()

    def _reset(self):
        self._language = ""
        self._original = ""
        self._translation = ""
        self._pending_original = ""
        self._pending_translation = ""

    def current(self):
        return (self._original + self._pending_original, self._translation + self._pending_translation)

    def feed(self, response, audio_now_ms=None):
        """处理一条返回，返回本次说完的句子。audio_now_ms 是当前已经说到的音频位置。"""
        if response.get("error_code") or response.get("error_type"):
            raise SonioxError(
                f"{response.get('error_code')} {response.get('error_type')}: {response.get('error_message')}"
            )
        done = []
        self._pending_original = self._pending_translation = ""
        new_original = new_translation = False
        for token in response.get("tokens", []):
            text = token.get("text", "")
            final = token.get("is_final", False)
            if text in ("<end>", "<fin>"):
                done += self.flush()
            elif token.get("translation_status") == "translation":
                if final:
                    self._translation += text
                    new_translation = True
                else:
                    self._pending_translation += text
            else:
                self._language = self._language or token.get("language", "")
                if final:
                    self._original += text
                    if "end_ms" in token:
                        self._spoken_end_ms = token["end_ms"]
                        new_original = True
                else:
                    self._pending_original += text
        if audio_now_ms is not None and self._spoken_end_ms is not None:
            lag = round(audio_now_ms - self._spoken_end_ms)
            if new_original:
                self.original_latencies.append(lag)
            if new_translation:
                self.translation_latencies.append(lag)
        return done

    def flush(self):
        original, translation = self.current()
        language = self._language
        self._reset()
        if not original.strip() and not translation.strip():
            return []
        return [(language, original.strip(), translation.strip())]


def tail(text, width):
    """取文本末尾不超过 width 个终端列宽的部分（中日文占两列）。"""
    used = 0
    for i in range(len(text) - 1, -1, -1):
        used += 2 if unicodedata.east_asian_width(text[i]) in "WF" else 1
        if used > width:
            return text[i + 1 :]
    return text
