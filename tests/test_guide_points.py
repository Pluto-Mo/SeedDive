"""Offline WebSocket requests through to the planner, with synthetic JPEGs and speech."""

import asyncio

import pytest

from brain_host import as_brain_host
from freefall.providers.fake import FakeProvider
from freefall.server.session import HEADER
from test_draw import answer_all, client
from test_server import frame, send, until

QUESTION = "这两个差在哪"
PAIR = dict(seq=17, points=[dict(x=32, y=24), dict(x=96, y=48)])
AUDIO = HEADER.pack(2, 0, 1) + b"\x00\x10\x00\xf0" * 40


@pytest.fixture
def planner(monkeypatch):
    as_brain_host(monkeypatch, "macos")

    class Planner(FakeProvider):
        async def stream(self, messages, *, images, **kwargs):
            self.calls.append((messages[-1].content, [(f.seq, f.jpeg) for f in images]))
            yield 'done "Shown"\n'

    provider = Planner()
    monkeypatch.setattr("freefall.server.session.get_provider", lambda *_: provider)
    return provider


async def finish(ws):
    await answer_all(ws, 1)
    await until(ws, "task.updated", state="done")


@pytest.mark.parametrize("switch", [False, True])
def test_audio_binds_before_transcription_and_never_crosses_displays(planner, switch):
    planner.coordinate_space = "norm1000"

    async def run():
        async with client(target=None) as (ws, s):
            started, release = asyncio.Event(), asyncio.Event()

            async def transcribe(pcm):
                started.set()
                await release.wait()
                return QUESTION

            s.transcribe = transcribe
            await ws.send(AUDIO)
            await send(ws, "input.audio.end", pointer=dict(x=-20, y=2), guide_points=PAIR)
            async with asyncio.timeout(3):
                await started.wait()
            await ws.send(frame(18, "blue"))
            await send(ws, "media.frame.meta", seq=18, display=8 if switch else 7)
            await ws.send(frame(19, "red"))
            await send(ws, "media.frame.meta", seq=19, display=7)
            assert await s.ring.wait_for(lambda f: f.seq == 19 and f.meta.get("meta_received"), timeout=2)
            release.set()
            await finish(ws)
            ((prompt, images),) = planner.calls
            assert f"User asks: {QUESTION}\n" in prompt
            assert s.guide_history[-1][0] == QUESTION
            if switch:
                assert "selected locations expired" in prompt and "Cursor at:" not in prompt
                assert "User pointed" not in prompt
                assert images == [(19, frame(19, "red")[HEADER.size :])]
            else:
                assert "0-1000 grid, top-left origin): A: 250 250, B: 750 500" in prompt
                assert images == [(17, frame()[HEADER.size :])]
            await send(ws, "input.text.append", text="再看看")
            await finish(ws)
            assert "User pointed" not in planner.calls[1][0]
            assert "250 250" not in planner.calls[1][0]
            assert "selected locations expired" not in planner.calls[1][0]

    asyncio.run(run())


@pytest.mark.parametrize("case", ["single", "expired", "evicted", "held", "dry-run", "spoken", "replay"])
def test_typed_selection_scope(planner, case):
    async def run():
        async with client(mode="dry-run" if case == "dry-run" else "guide", target=None) as (ws, s):
            if case == "expired":
                s.ring.newest().t -= 10
            if case == "evicted":
                for seq in range(18, 18 + s.cfg.ring_size):
                    await ws.send(frame(seq))
                    await send(ws, "media.frame.meta", seq=seq, display=7)
            if case == "held":
                s.note_frames_held("private")
                s.note_frames_held(None)
                await ws.send(frame(18))
                await send(ws, "media.frame.meta", seq=18, display=7)
            await send(
                ws,
                "input.text.append",
                text=QUESTION,
                replay=case == "replay",
                spoken=case == "spoken",
                guide_points=dict(seq=17, points=[dict(x=127, y=95)]),
            )
            await finish(ws)
            prompt = planner.calls[0][0]
            if case == "single":
                assert "px, top-left origin): A: 127 95" in prompt and "B:" not in prompt
            else:
                assert "User pointed" not in prompt

    asyncio.run(run())


@pytest.mark.parametrize(
    "selection",
    [
        dict(PAIR, seq=True),
        dict(PAIR, seq=99),
        dict(PAIR, points=[]),
        dict(PAIR, points=PAIR["points"] * 2),
        *(
            dict(PAIR, points=[PAIR["points"][0], dict(x=x, y=y)])
            for x, y in [(128, 0), (0, 96), (-1, 0), (True, 0), (0, 1.5)]
        ),
    ],
)
def test_invalid_selection_is_dropped_as_a_unit(planner, selection):
    async def run():
        async with client(target=None) as (ws, _):
            await send(ws, "input.text.append", text=QUESTION, guide_points=selection)
            await finish(ws)
            assert "User pointed" not in planner.calls[0][0]

    asyncio.run(run())


@pytest.mark.parametrize("event", ["stop", "mode", "fallback", "disconnect"])
def test_interrupted_transcription_cannot_pass_on_its_selection(planner, event):
    async def run():
        async with client(target=None) as (ws, s):
            started, release = asyncio.Event(), asyncio.Event()

            async def transcribe(pcm):
                started.set()
                await release.wait()
                if event == "fallback":
                    raise OSError("offline")
                return QUESTION

            s.transcribe = transcribe
            await ws.send(AUDIO)
            await send(ws, "input.audio.end", guide_points=PAIR)
            async with asyncio.timeout(3):
                await started.wait()
            if event == "disconnect":
                await ws.close()
                async with asyncio.timeout(3):
                    await asyncio.gather(s.transcription, return_exceptions=True)
                assert s.transcription.cancelled() and not planner.calls
                return
            if event == "stop":
                await s.stop()
                await ws.send(frame(18))
                await send(ws, "media.frame.meta", seq=18, display=7)
            else:
                if event == "mode":
                    s.mode = "dry-run"
                release.set()
                error = await until(ws, "error", code="audio")
                assert bool(error.get("speech_fallback")) == (event == "fallback")
                s.mode = "guide"
            assert not planner.calls
            await send(ws, "input.text.append", text=QUESTION, spoken=event == "fallback")
            await finish(ws)
            assert "User pointed" not in planner.calls[0][0]

    asyncio.run(run())


def test_pointed_question_skips_instant_commands(planner):
    async def run():
        async with client(target=None) as (ws, _):
            await send(ws, "input.text.append", text="click", guide_points=PAIR)
            await finish(ws)
            assert "A: 32 24, B: 96 48" in planner.calls[0][0]

    asyncio.run(run())


def test_discard_at_approval_drops_only_that_utterance(planner):
    async def run():
        async with client(target=None) as (ws, s):
            recordings = []

            async def transcribe(pcm):
                recordings.append(pcm)
                return QUESTION

            s.transcribe = transcribe
            await ws.send(AUDIO)
            await send(ws, "input.audio.end", discard=True)
            second = HEADER.pack(2, 1, 2) + b"\x00\x20\x00\xe0" * 40
            await ws.send(second)
            await send(ws, "input.audio.end")
            await finish(ws)
            assert recordings == [second[HEADER.size :]]
            assert len(planner.calls) == 1

    asyncio.run(run())
