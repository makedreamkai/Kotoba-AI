"""Soniox 实时转写翻译测试：对着麦克风说话，终端实时显示原文、译文和延迟。

用法（在本目录下）：
    .venv\\Scripts\\python mic_test.py                  # 麦克风，中日互译
    .venv\\Scripts\\python mic_test.py --langs zh en    # 换语言对
    .venv\\Scripts\\python mic_test.py --file a.wav     # 用录音文件（16kHz 单声道 16bit）
    .venv\\Scripts\\python mic_test.py --list-devices   # 列出麦克风
按 Ctrl+C 结束。音频会发送给 Soniox 并按时长计费，不在本地保存。
"""

import argparse
import array
import asyncio
import json
import os
import shutil
import signal
import statistics
import sys
import time
import wave
from pathlib import Path

from websockets.asyncio.client import connect
from websockets.exceptions import ConnectionClosed, InvalidStatus

from soniox_core import SAMPLE_RATE, SonioxError, Transcript, build_config, parse_env, server_url, tail

ENV_FILE = Path(__file__).resolve().parents[2] / ".env"
CHUNK_FRAMES = SAMPLE_RATE // 10  # 每 100 毫秒发一次


def load_settings():
    """读取 Key 和区域。Key 只用于建立连接，任何地方都不打印。"""
    values = parse_env(ENV_FILE.read_text(encoding="utf-8-sig")) if ENV_FILE.exists() else {}
    key = os.environ.get("SONIOX_API_KEY") or values.get("SONIOX_API_KEY")
    if not key:
        sys.exit("没有找到 SONIOX_API_KEY。请确认项目根目录 .env 里有一行：SONIOX_API_KEY=你的Key")
    region = os.environ.get("SONIOX_REGION") or values.get("SONIOX_REGION", "")
    return key, region.lower()


class Screen:
    """说完的句子永久打印；正在说的句子固定占两行原地刷新。"""

    def __init__(self):
        self.live = sys.stdout.isatty()
        self.drawn = False

    def clear(self):
        if self.drawn:
            sys.stdout.write("\x1b[2F\x1b[J")
            self.drawn = False

    def show(self, done, current):
        self.clear()
        for language, original, translation in done:
            print(f"[{language or '?'}] 原文  {original}")
            print(f"     译文  {translation or '（无译文）'}\n")
        original, translation = current
        if self.live and (original or translation):
            width = max(shutil.get_terminal_size().columns - 10, 10)
            print(f"\x1b[90m  …  原文  {tail(original, width)}\n     译文  {tail(translation, width)}\x1b[0m")
            self.drawn = True
        sys.stdout.flush()


async def mic_chunks(device, stop):
    import sounddevice

    loop = asyncio.get_running_loop()
    queue = asyncio.Queue()

    def on_audio(data, frames, timing, status):
        loop.call_soon_threadsafe(queue.put_nowait, bytes(data))

    heard = False
    count = 0
    with sounddevice.RawInputStream(
        samplerate=SAMPLE_RATE, channels=1, dtype="int16", blocksize=CHUNK_FRAMES, device=device, callback=on_audio
    ):
        print("麦克风已打开，请说话。按 Ctrl+C 结束。\n")
        while not stop.is_set():
            try:
                chunk = await asyncio.wait_for(queue.get(), 0.5)
            except TimeoutError:
                continue
            count += 1
            heard = heard or max(map(abs, array.array("h", chunk)), default=0) > 200
            if count == 50 and not heard:
                print("提示：5 秒内几乎没有声音，请检查麦克风权限和设备（--list-devices）。\n")
            yield chunk


async def file_chunks(path, stop):
    with wave.open(path, "rb") as audio:
        if (audio.getframerate(), audio.getnchannels(), audio.getsampwidth()) != (SAMPLE_RATE, 1, 2):
            sys.exit("录音文件需要是 16kHz、单声道、16bit 的 WAV")
        print(f"按实际语速发送 {path}\n")
        started = time.monotonic()
        sent = 0
        while not stop.is_set() and (chunk := audio.readframes(CHUNK_FRAMES)):
            sent += len(chunk) // 2
            await asyncio.sleep(max(0, started + sent / SAMPLE_RATE - time.monotonic()))
            yield chunk


async def run(args, key, region):
    stop = asyncio.Event()
    loop = asyncio.get_running_loop()

    def on_interrupt(*_):
        signal.signal(signal.SIGINT, signal.default_int_handler)  # 再按一次强制退出
        loop.call_soon_threadsafe(stop.set)

    signal.signal(signal.SIGINT, on_interrupt)

    transcript = Transcript()
    screen = Screen()
    clock = {"start": None}  # 第 0 毫秒音频对应的时刻

    print("正在连接 Soniox …")
    async with connect(server_url(region), additional_headers={"Authorization": f"Bearer {key}"}) as socket:
        await socket.send(json.dumps(build_config(*args.langs)))

        async def send():
            source = file_chunks(args.file, stop) if args.file else mic_chunks(args.device, stop)
            async for chunk in source:
                if clock["start"] is None:
                    clock["start"] = time.monotonic() - len(chunk) / 2 / SAMPLE_RATE
                await socket.send(chunk)
            await socket.send("")  # 空文本帧表示音频结束

        async def receive():
            async for message in socket:
                response = json.loads(message)
                now = None if clock["start"] is None else (time.monotonic() - clock["start"]) * 1000
                done = transcript.feed(response, audio_now_ms=now)
                finished = response.get("finished", False)
                if finished:
                    done += transcript.flush()
                screen.show(done, transcript.current())
                if finished:
                    return
            raise SonioxError("连接在结束前被关闭")

        sender = asyncio.create_task(send())
        receiver = asyncio.create_task(receive())
        try:
            await asyncio.wait({sender, receiver}, return_when=asyncio.FIRST_COMPLETED)
            if sender.done() and not receiver.done():
                try:
                    sender.result()
                except ConnectionClosed:
                    pass  # 具体原因由接收端给出
                await asyncio.wait_for(receiver, 15)
            else:
                await receiver
        finally:
            sender.cancel()
            receiver.cancel()
            screen.show(transcript.flush(), ("", ""))
            report(transcript)


def report(transcript):
    for name, values in (("原文定稿延迟", transcript.original_latencies), ("译文定稿延迟", transcript.translation_latencies)):
        if values:
            print(f"{name}（约）：中位数 {statistics.median(values) / 1000:.1f} 秒，最大 {max(values) / 1000:.1f} 秒")


def main():
    sys.stdout.reconfigure(encoding="utf-8")
    parser = argparse.ArgumentParser(description="Soniox 实时转写翻译测试")
    parser.add_argument("--langs", nargs=2, default=["zh", "ja"], metavar=("A", "B"), help="互译的两种语言")
    parser.add_argument("--device", type=int, help="麦克风编号")
    parser.add_argument("--file", help="用 WAV 文件代替麦克风")
    parser.add_argument("--list-devices", action="store_true")
    args = parser.parse_args()
    if args.list_devices:
        import sounddevice

        print(sounddevice.query_devices())
        return
    os.system("")  # 让 Windows 终端识别刷新用的控制符
    key, region = load_settings()
    try:
        asyncio.run(run(args, key, region))
    except SonioxError as error:
        sys.exit(f"Soniox 返回错误：{error}")
    except InvalidStatus as error:
        sys.exit(f"连接被拒绝（HTTP {error.response.status_code}）。401 一般是 Key 无效或区域不对。")
    except TimeoutError:
        sys.exit("连接超时，请检查网络或代理。")
    except (OSError, ConnectionClosed) as error:
        sys.exit(f"网络或设备错误：{type(error).__name__}")


if __name__ == "__main__":
    main()
