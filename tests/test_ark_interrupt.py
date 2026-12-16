"""No audio devices or external services: feed speech and silence in Mac-sized packets."""

import asyncio
import json
import math
import random
import struct
from types import SimpleNamespace
from unittest.mock import AsyncMock

import pytest

from freefall.config import Config
from freefall.commands import parse_line
from freefall.providers.ark import MODEL
from freefall.server.session import HEADER, Session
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


def span(ms, sample=0):
    return sample.to_bytes(2, "little") * (24 * ms)


@pytest.mark.parametrize("lead,onset", [(800, 20), (820, 20), (0, 40), (0, 80), (0, 120)])
def test_stop_drops_speech_even_before_the_vad_opens(monkeypatch, lead, onset):
    async def run():
        s, a = await opened(monkeypatch)
        a.backend.transcribe = AsyncMock(return_value="取消")
        try:
            # Depending on the packet boundary the first 20 ms can still be
            # outside the VAD or already part of a 40 ms block.
            a.feed_audio(span(lead, 1) + span(onset, 8192))
            await s.stop()
            frame(s)
            a.feed_audio(span(240, 4096) + span(800))
            if a.turn is not None:
                await a.turn
            a.backend.transcribe.assert_not_awaited()
            assert not s.job and not a.discard
            phrase(a)
            await a.turn
            a.backend.transcribe.assert_awaited_once()
            clip = a.backend.transcribe.await_args.args[0]
            assert VOICE in clip and span(1, 4096) not in clip and span(1, 8192) not in clip
        finally:
            await s.close()
    asyncio.run(run())


@pytest.mark.parametrize("leading_silence", [0, 20, 820])
def test_stop_during_quiet_keeps_the_next_command(monkeypatch, leading_silence):
    async def run():
        s, a = await opened(monkeypatch)
        a.backend.transcribe = AsyncMock(return_value="取消")
        try:
            a.feed_audio(span(leading_silence, 1))
            await s.stop()
            frame(s)
            phrase(a)
            await a.turn
            a.backend.transcribe.assert_awaited_once()
            assert span(1, 1) not in a.backend.transcribe.await_args.args[0]
        finally:
            await s.close()
    asyncio.run(run())


@pytest.mark.parametrize("gap", [0, 1, 96002], ids=["onset", "odd", "oversize"])
def test_second_stop_counts_only_silence_after_the_cut(monkeypatch, gap):
    async def run():
        s, a = await opened(monkeypatch)
        a.backend.transcribe = AsyncMock(return_value="取消")
        try:
            a.feed_audio(span(800))
            if gap:
                with pytest.raises(ValueError):
                    a.feed_audio(bytes(gap))
            else:
                a.feed_audio(span(20, 8192))
            await s.stop()
            a.feed_audio(span(680))
            await s.stop()
            assert a.discard
            a.feed_audio(span(20))
            await s.stop()
            assert not a.discard
            frame(s)
            phrase(a)
            await a.turn
            a.backend.transcribe.assert_awaited_once()
        finally:
            await s.close()
    asyncio.run(run())


@pytest.mark.parametrize("pause_ms", [300, 320, 700, 740, 2000])
def test_first_new_phrase_at_exact_pause_without_a_second_stop(monkeypatch, pause_ms):
    async def run():
        s, a = await opened(monkeypatch)
        a.backend.transcribe = AsyncMock(return_value="取消")
        a.vad.hangover_ms = pause_ms
        try:
            a.feed_audio(span(20, 8192))
            await s.stop()
            frame(s)
            a.feed_audio(span(40, 4096))
            a.feed_audio(span(pause_ms))
            packets(a, VOICE, 10)
            packets(a, SILENCE, 51)
            assert a.turn is not None
            await a.turn
            a.backend.transcribe.assert_awaited_once()
            pcm = a.backend.transcribe.await_args.args[0]
            assert span(400, 9216) in pcm
            assert span(1, 4096) not in pcm and span(1, 8192) not in pcm
        finally:
            await s.close()
    asyncio.run(run())


def tone(ms, peak=6000):
    return b"".join(struct.pack("<h", round(peak * math.sin(math.tau * i / 120))) for i in range(ms * 24))


async def microphone(s, pcm):
    await s.receive(HEADER.pack(2, 1.0, 1) + pcm)


@pytest.mark.parametrize("tail_ms", [0, 1, 5, 10, 20, 30, 35, 39, 40, 60])
def test_speech_can_resume_a_full_pause_after_a_mid_block_tail(monkeypatch, tail_ms):
    async def run():
        s, a = await opened(monkeypatch)
        a.backend.transcribe = AsyncMock(return_value="取消")
        try:
            await microphone(s, tone(120))
            await s.stop()
            frame(s)
            fresh = tone(400, 9100)
            pcm = tone(tail_ms) + span(700) + fresh + span(880)
            for i in range(0, len(pcm), len(VOICE)):
                await microphone(s, pcm[i:i + len(VOICE)])
            assert a.turn is not None
            await a.turn
            a.backend.transcribe.assert_awaited_once()
            assert fresh in a.backend.transcribe.await_args.args[0]
        finally:
            await s.close()
    asyncio.run(run())


@pytest.mark.parametrize("offset", [0, 20])
def test_quiet_onset_in_a_mixed_block_still_cuts_the_old_sentence(monkeypatch, offset):
    async def run():
        s, a = await opened(monkeypatch)
        a.backend.transcribe = AsyncMock(return_value="取消")
        try:
            await microphone(s, span(800 + offset) + tone(20, 340))
            await s.stop()
            frame(s)
            await microphone(s, tone(240) + span(800))
            if a.turn is not None:
                await a.turn
            a.backend.transcribe.assert_not_awaited()
            assert not a.discard
        finally:
            await s.close()
    asyncio.run(run())


@pytest.mark.parametrize("bad", [
    HEADER.pack(2, 1.0, 1) + b"x",
    HEADER.pack(2, 1.0, 1) + bytes(96002),
    HEADER.pack(2, -1.0, 1) + VOICE,
    HEADER.pack(2, float("nan"), 1) + VOICE,
    bytes([2]),
], ids=["odd", "oversized", "negative-ts", "nan-ts", "short-header"])
def test_rejected_audio_at_session_boundary_requires_a_new_pause(monkeypatch, bad):
    async def run():
        s, a = await opened(monkeypatch)
        a.backend.transcribe = AsyncMock(return_value="取消")
        try:
            await microphone(s, span(800))
            with pytest.raises((ValueError, struct.error)):
                await s.receive(bad)
            await s.stop()
            frame(s)
            await microphone(s, tone(240) + span(800))
            if a.turn is not None:
                await a.turn
            a.backend.transcribe.assert_not_awaited()
            phrase(a)
            await a.turn
            a.backend.transcribe.assert_awaited_once()
        finally:
            await s.close()
    asyncio.run(run())


@pytest.mark.parametrize("peak", [340, 6000])
def test_stop_remembers_a_mixed_onset_after_it_leaves_pre_roll(monkeypatch, peak):
    async def run():
        s, a = await opened(monkeypatch)
        a.backend.transcribe = AsyncMock(return_value="取消")
        try:
            await microphone(s, span(800) + tone(20, peak) + span(420))
            await s.stop()
            frame(s)
            assert a.discard
            await microphone(s, span(280) + VOICE * 10 + span(800))
            assert a.turn is not None
            await a.turn
            a.backend.transcribe.assert_awaited_once()
        finally:
            await s.close()
    asyncio.run(run())


@pytest.mark.parametrize("extra_samples", [6, 12, 18])
def test_tail_can_end_between_milliseconds(monkeypatch, extra_samples):
    async def run():
        s, a = await opened(monkeypatch)
        a.backend.transcribe = AsyncMock(return_value="取消")
        try:
            await microphone(s, tone(120))
            await s.stop()
            frame(s)
            tail = tone(21)[:2 * (480 + extra_samples)]
            await microphone(s, tail + span(700) + VOICE * 10 + span(840))
            assert a.turn is not None
            await a.turn
            a.backend.transcribe.assert_awaited_once()
            assert VOICE * 10 in a.backend.transcribe.await_args.args[0]
        finally:
            await s.close()
    asyncio.run(run())


def test_quiet_onset_just_before_the_pause_finishes_is_still_discarded(monkeypatch):
    async def run():
        s, a = await opened(monkeypatch)
        a.backend.transcribe = AsyncMock(return_value="取消")
        try:
            await microphone(s, tone(120))
            await s.stop()
            frame(s)
            await microphone(s, span(697) + tone(20, 340) + tone(240) + span(800))
            if a.turn is not None:
                await a.turn
            a.backend.transcribe.assert_not_awaited()
        finally:
            await s.close()
    asyncio.run(run())


def test_cut_at_max_duration_counts_silence_inside_the_final_packet(monkeypatch):
    async def run():
        s, a = await opened(monkeypatch)
        a.backend.transcribe = AsyncMock(return_value="取消")
        try:
            long_audio = tone(29980) + span(700) + VOICE * 10 + span(880)
            for i in range(0, len(long_audio), 96000):
                await microphone(s, long_audio[i:i + 96000])
            assert a.turn is not None
            await a.turn
            a.backend.transcribe.assert_awaited_once()
            assert VOICE * 10 in a.backend.transcribe.await_args.args[0]
        finally:
            await s.close()
    asyncio.run(run())


def room_tone(kind, ms):
    rng = random.Random(6)
    level = 0.0
    pcm = bytearray()
    for i in range(ms * 24):
        if kind == "hum":
            level = 220 * math.sin(math.tau * i / 240)
        elif kind == "fan":
            level = .85 * level + rng.gauss(0, 86)
        else:
            level = rng.gauss(0, 150)
        pcm.extend(struct.pack("<h", round(level)))
    return bytes(pcm)


@pytest.mark.parametrize("kind", ["hum", "fan", "white"])
@pytest.mark.parametrize("lead_ms,tail_ms", [(0, 40), (2000, 40), (0, 20)])
def test_low_room_noise_does_not_keep_restarting_the_pause(monkeypatch, kind, lead_ms, tail_ms):
    async def run():
        s, a = await opened(monkeypatch)
        a.backend.transcribe = AsyncMock(return_value="取消")
        try:
            await microphone(s, span(lead_ms))
            await microphone(s, tone(20))
            await s.stop()
            frame(s)
            await microphone(s, span(tail_ms, 4096) + room_tone(kind, 700) + VOICE * 10 + span(800))
            assert a.turn is not None
            await a.turn
            a.backend.transcribe.assert_awaited_once()
            pcm = a.backend.transcribe.await_args.args[0]
            assert VOICE * 10 in pcm and span(1, 4096) not in pcm
        finally:
            await s.close()
    asyncio.run(run())


@pytest.mark.parametrize("kind", ["hum", "fan", "white"])
def test_room_noise_does_not_let_through_an_interrupted_command(monkeypatch, kind):
    async def run():
        s, a = await opened(monkeypatch)
        a.backend.transcribe = AsyncMock(return_value="取消")
        try:
            await microphone(s, tone(120))
            await s.stop()
            frame(s)
            # A short, audible onset just inside the boundary is still part of
            # the cancelled command, even with a quiet fan in the background.
            await microphone(s, room_tone(kind, 697) + tone(20, 1200) + VOICE * 10 + span(800))
            if a.turn is not None:
                await a.turn
            a.backend.transcribe.assert_not_awaited()
            phrase(a)
            await a.turn
            a.backend.transcribe.assert_awaited_once()
        finally:
            await s.close()
    asyncio.run(run())


@pytest.mark.parametrize("setup", ["rising", "falling", "silent"])
def test_soft_speech_during_a_change_in_room_tone_is_not_a_new_command(monkeypatch, setup):
    async def run():
        s, a = await opened(monkeypatch)
        a.backend.transcribe = AsyncMock(return_value="取消")
        try:
            if setup == "rising":
                await microphone(s, tone(20, 120) + tone(20, 340))
                pending = b""
            else:
                await microphone(s, tone(120))
                if setup == "falling":
                    pending = room_tone("white", 600) + tone(97, 40)
                else:
                    pending = room_tone("hum", 657) + span(40)
                pending += tone(20, 340)
            await s.stop()
            frame(s)
            await microphone(s, pending + tone(240) + span(800))
            if a.turn is not None:
                await a.turn
            a.backend.transcribe.assert_not_awaited()
            assert not a.discard
        finally:
            await s.close()
    asyncio.run(run())


@pytest.mark.parametrize("offset_ms", [5, 10, 20, 697])
def test_another_stop_during_room_tone_does_not_move_the_boundary(monkeypatch, offset_ms):
    async def run():
        s, a = await opened(monkeypatch)
        a.backend.transcribe = AsyncMock(return_value="取消")
        try:
            await microphone(s, tone(120))
            await s.stop()
            room = room_tone("hum", 700)
            await microphone(s, room[:48 * offset_ms])
            await s.stop()
            frame(s)
            await microphone(s, room[48 * offset_ms:] + VOICE * 10 + span(800))
            assert a.turn is not None
            await a.turn
            a.backend.transcribe.assert_awaited_once()
            assert VOICE * 10 in a.backend.transcribe.await_args.args[0]
        finally:
            await s.close()
    asyncio.run(run())


@pytest.mark.parametrize("first_ms", [400, 410])
def test_normal_pause_finishes_without_another_packet(monkeypatch, first_ms):
    async def run():
        s, a = await opened(monkeypatch)
        a.backend.transcribe = AsyncMock(return_value="取消")
        try:
            first = span(first_ms, 8192)
            pause = span(700)
            await microphone(s, first + pause[:-2])
            assert a.turn is None
            await microphone(s, pause[-2:])
            assert a.turn is not None
            await a.turn
            assert a.backend.transcribe.await_args.args[0] == first + pause
        finally:
            await s.close()
    asyncio.run(run())


@pytest.mark.parametrize("interrupted", [False, True])
@pytest.mark.parametrize("silence", [16_799, 16_800, 16_801])
@pytest.mark.parametrize("edge", ["soft-tail", "zero-crossing", "soft-start"])
def test_sample_at_the_pause_boundary(monkeypatch, interrupted, silence, edge):
    async def run():
        s, a = await opened(monkeypatch)
        a.backend.transcribe = AsyncMock(return_value="取消")
        try:
            # 20.5 ms ends 12 samples past the 200 Hz zero crossing.
            tail = struct.pack("<h", 240 if edge == "soft-tail" else 4096) * 492
            if edge == "zero-crossing":
                tail = tone(21, 400)[:492 * 2]
            first = span(240, 8192)
            fresh = span(240, 240 if edge == "soft-start" else 9216)
            pause = span(700)
            await microphone(s, first)
            if interrupted:
                await s.stop()
                frame(s)
            # The new phrase starts before the first transcription can run.
            data = tail + bytes(2 * silence) + fresh + pause
            await microphone(s, data)
            if a.turn is not None:
                await a.turn
            if interrupted and silence < 16_800:
                a.backend.transcribe.assert_not_awaited()
            else:
                a.backend.transcribe.assert_awaited_once()
                expected = first + data if silence < 16_800 else bytes(2 * (silence - 16_800)) + fresh + pause
                assert a.backend.transcribe.await_args.args[0] == expected
        finally:
            await s.close()
    asyncio.run(run())


def test_isolated_quiet_peaks_do_not_delay_the_next_phrase(monkeypatch):
    async def run():
        s, a = await opened(monkeypatch)
        a.backend.transcribe = AsyncMock(return_value="取消")
        try:
            await microphone(s, span(20, 8192))
            await s.stop()
            frame(s)
            room = (bytes(46) + struct.pack("<h", 240)) * 700
            fresh = span(240, 4096) + span(700)
            await microphone(s, room + fresh)
            assert a.turn is not None
            await a.turn
            assert a.backend.transcribe.await_args.args[0] == fresh
        finally:
            await s.close()
    asyncio.run(run())


@pytest.mark.parametrize("kind", ["white", "fan", "hum"])
def test_normal_pause_in_room_noise_separates_both_phrases(monkeypatch, kind):
    async def run():
        s, a = await opened(monkeypatch)
        a.backend.transcribe = AsyncMock(return_value="取消")
        try:
            first = span(240, 8192) + tone(21)[:492 * 2]
            gap = room_tone(kind, 700)
            fresh = span(240, 4096) + span(700)
            await microphone(s, first + gap + fresh)
            assert a.turn is not None
            await a.turn
            a.backend.transcribe.assert_awaited_once()
            assert a.backend.transcribe.await_args.args[0] == fresh
        finally:
            await s.close()
    asyncio.run(run())
