"""No audio devices or external services: feed speech and silence in Mac-sized packets."""

import asyncio
import json
from types import SimpleNamespace
from unittest.mock import AsyncMock

from freefall.config import Config
from freefall.commands import parse_line
from freefall.live.ark import ArkConversation
from freefall.providers.ark import MODEL
from freefall.server.session import Session
from freefall.server.dispatch import WireSink
from freefall.types import Frame

SPEC = "ark:" + MODEL
VOICE = b"\x00\x24" * 960  # 40 ms at 24 kHz
SILENCE = bytes(1920)


async def until(check, seconds=2):
    async with asyncio.timeout(seconds):
        while not check():
            await asyncio.sleep(.003)


async def opened(monkeypatch):
    monkeypatch.setenv("ARK_API_KEY", "offline-test-only")
    s = Session(Config(provider=SPEC, live_provider=SPEC, stt=SPEC, decider="local", live_silence_ms=700))
    s.emit = AsyncMock()
    frame(s)
    await s.live_start()
    return s, s.live


def frame(s):
    return s.ring.push(Frame(b"mock", 800, 400, s.clock.now()))


def packets(a, chunk, count):
    for _ in range(count):
        a.feed_audio(chunk)


def phrase(a):
    packets(a, VOICE, 10)
    packets(a, SILENCE, 20)


def test_speaking_interrupts_before_end_of_utterance(monkeypatch):
    async def run():
        s, a = await opened(monkeypatch)
        try:
            a.backend.transcribe = AsyncMock(return_value="取消")
            packets(a, VOICE, 2)
            await asyncio.sleep(.01)
            assert not a.transitions
            a.feed_audio(VOICE)
            await until(lambda: a.ready.done())
            assert not a.backend.transcribe.called
            assert any(c.args == ("live.activity",) and c.kwargs.get("interrupted")
                       and c.kwargs["active"] for c in s.emit.await_args_list)
            packets(a, SILENCE, 20)
            await a.turn
            assert s.live is a and not s.job
            assert ("say",) in [c.args for c in s.emit.await_args_list]
        finally:
            await s.close()
    asyncio.run(run())


def test_delayed_transcript_never_becomes_a_command(monkeypatch):
    async def run():
        s, a = await opened(monkeypatch)
        waiting = asyncio.Event()
        sent = []
        async def slow(*args, **kwargs):
            if not waiting.is_set():
                waiting.set()
                try:
                    await asyncio.sleep(10)
                except asyncio.CancelledError:
                    return "旧操作"  # Simulate a cancellation-insensitive transport.
            return "新操作"
        async def start(text, **kw):
            sent.append(text)
            s.job = asyncio.create_task(asyncio.sleep(.01))
        s.start = start
        a.backend.transcribe = slow
        try:
            phrase(a)
            await asyncio.wait_for(waiting.wait(),1)
            phrase(a)
            await a.turn
            assert sent == ["新操作"] and s.live is a
        finally:
            await s.close()
    asyncio.run(run(),debug=True)


def test_new_voice_cancels_running_plan_and_never_replays(monkeypatch):
    async def run():
        s, a = await opened(monkeypatch)
        started, cancelled = asyncio.Event(), asyncio.Event()
        steps = []
        async def plan(brain, task):
            if task.title == "第一句":
                started.set()
                try:
                    await asyncio.sleep(10)
                    steps.append("stale")
                finally:
                    cancelled.set()
            else:
                steps.append(task.title)
                s.tasks.done(task.id)
                s.current = None
        s.plan = plan
        a.backend.transcribe = AsyncMock(side_effect=["第一句", "改成第二句"])
        try:
            phrase(a)
            await asyncio.wait_for(started.wait(), 1)
            previous_id = s.current
            packets(a, VOICE, 4)
            await asyncio.wait_for(cancelled.wait(), 1)
            await a.ready
            assert previous_id in s.stopped and s.current is None
            frame(s)
            packets(a, SILENCE, 20)
            await a.turn
            assert steps == ["改成第二句"] and s.live is a
        finally:
            await s.close()
        assert not [t for t in asyncio.all_tasks() if t is not asyncio.current_task()]
    asyncio.run(run(),debug=True)


def test_last_acknowledgement_and_feedback_are_suppressed(monkeypatch):
    async def run():
        s, a = await opened(monkeypatch)
        sink = WireSink(s)
        sink.voice, sink.voice_generation = a, a.generation
        b = SimpleNamespace(voice_generation=a.generation, said=[])
        try:
            packets(a, VOICE, 5)
            await a.ready
            result = await sink.execute(parse_line("click 2 2"), frame(s))
            assert result.error == "interrupted"
            await a.completed(b, "过期任务", "过期回复")
            assert not a.history and not any(c.args[0] in ("say","computer.commands") for c in s.emit.await_args_list)
        finally:
            await s.close()
    asyncio.run(run())


def test_esc_and_close_cancel_pending_and_do_not_reopen(monkeypatch):
    async def run():
        s, a = await opened(monkeypatch)
        a.backend.transcribe = AsyncMock(side_effect=lambda *args,**kwargs: "停止")
        phrase(a)
        await s.receive(json.dumps({"type":"computer.input.nack","data":{"scope":"escape","cmd_ids":[]}}))
        phrase(a)
        assert s.live is None and a.closed and not a.backend.transcribe.called
        await s.close()
    asyncio.run(run(),debug=True)


def test_no_speech_echo_or_unrelated_task_cancellation(monkeypatch):
    async def run():
        s, a = await opened(monkeypatch)
        a.last_spoken, a.last_spoken_at = "打开了第二项。", s.clock.now()
        a.backend.transcribe = AsyncMock(return_value="打开了第二项")
        try:
            phrase(a)
            await a.turn
            assert s.job is None
            s.job = asyncio.create_task(asyncio.sleep(2))
            phrase(a)
            await s.live_stop()
            assert not s.job.done()
        finally:
            await s.close()
    asyncio.run(run())


def test_after_the_audio_limit_the_next_whole_sentence_is_accepted(monkeypatch):
    async def run(tail):
        s, a = await opened(monkeypatch)
        a.backend.transcribe = AsyncMock(return_value="停止")
        try:
            packets(a, VOICE, a.max_seconds * 25)
            packets(a, VOICE, tail)
            packets(a, SILENCE, 20)
            await asyncio.gather(*tuple(a.transitions))
            assert not a.backend.transcribe.called
            assert not a.discard
            notices = [c for c in s.emit.await_args_list
                       if c.args == ("error",) and c.kwargs["code"] == "ark_too_long"]
            assert len(notices) == 1
            frame(s)
            phrase(a)
            assert a.turn is not None
            await a.turn
            assert a.backend.transcribe.await_count == 1 and s.live is a
            assert s.job is None
        finally:
            await s.close()

    for tail in (0, 2, 25, 750):
        asyncio.run(run(tail))
