"""Offline tests for Beijing Ark Responses, key separation, and hands-free input."""

import asyncio
import base64
import json
from unittest.mock import AsyncMock

import httpx
import pytest

from freefall.audio.stt import make_stt
from freefall.cli import build_parser, _config_from_args
from freefall.commands import NORM1000
from freefall.config import Config
from freefall.decide import get_decider, base as dq
from freefall.providers import Message, ProviderError, _http, get_provider
from freefall.providers.ark import MODEL
from freefall.server.session import Session
from freefall.types import Frame

SPEC = "ark:" + MODEL
FAKE = "local-ark-only-not-a-credential"
SAMPLE = Frame(b"jpeg-test", 160, 90, 0)


def profile():
    return _config_from_args(build_parser().parse_args(["serve", "--provider", SPEC]))


@pytest.fixture
def ark(monkeypatch):
    monkeypatch.setenv("ARK_API_KEY", FAKE)
    monkeypatch.setenv("FREEFALL_EXIT_WITH_APP", "1")
    monkeypatch.setenv("FREEFALL_ARK_BASE_URL", "https://unauthorized.invalid")
    monkeypatch.setenv("FREEFALL_LIVE_PROVIDER", "qwen:unrelated")
    monkeypatch.setenv("FREEFALL_STT", "openai:unrelated")
    cfg = profile()
    assert cfg.provider == cfg.stt == cfg.live_provider == cfg.grounder == SPEC
    assert cfg.decider == "structured:" + SPEC
    assert cfg.confirmations and not cfg.pointer
    return cfg


def mock_response(monkeypatch, reply, completed=True, status=200):
    requests = []

    async def respond(req):
        requests.append(json.loads(req.content))
        assert str(req.url) == "https://ark.cn-beijing.volces.com/api/v3/responses"
        assert req.headers["Authorization"] == "Bearer " + FAKE
        if status != 200:
            return httpx.Response(status, json={"error": {"message": FAKE}})
        steps = [{"type": "response.output_text.delta", "delta": reply[:8]},
                 {"type": "response.output_text.delta", "delta": reply[8:]}]
        if completed:
            steps.append({"type": "response.output_text.done", "text": reply})
            steps.append({"type": "response.completed", "response": {"status": "completed"}})
        return httpx.Response(200, text="".join("data: " + json.dumps(e) + "\n\n" for e in steps))

    http = httpx.AsyncClient(transport=httpx.MockTransport(respond))
    monkeypatch.setattr(_http, "client", lambda *_: http)
    return http, requests


def test_ark_stream(monkeypatch, ark):
    async def run():
        http, reqs = mock_response(monkeypatch, 'say "OK"\ndone "OK"')
        p = get_provider(SPEC, ark)
        async with http:
            out = [c async for c in p.stream([Message("user", "Find Search")], images=[SAMPLE])]
        assert len(out) == 2 and p.coordinate_space == NORM1000
        assert reqs[0]["model"] == MODEL and not reqs[0]["store"] and reqs[0]["stream"]
        assert "tools" not in reqs[0]
        assert reqs[0]["input"][0]["content"][-1]["image_url"].startswith("data:image/jpeg;base64,")
    asyncio.run(run())


def test_ark_risk_check(monkeypatch, ark):
    async def run():
        http, reqs = mock_response(monkeypatch, '{"answers":[{"name":"risk","type":"score","score":4}]}')
        async with http:
            result = await get_decider(ark.decider, ark).decide([dq.risk()], text="Send", images=[SAMPLE])
        assert result[0].score == 4
        assert reqs[0]["text"]["format"]["type"] == "json_object"
    asyncio.run(run())


@pytest.mark.parametrize("addressed", [True, False, "false", None])
def test_ark_only_unambiguous_speech(monkeypatch, ark, addressed):
    async def run():
        http, reqs = mock_response(monkeypatch, json.dumps({"transcript": "搜索苹果", "addressed": addressed}))
        stt = make_stt(ark.stt, ark)
        async with http:
            value = await stt.transcribe(bytes(1920), 24000, hands_free=True, frame=SAMPLE)
            assert value == ("搜索苹果" if addressed is True else "")
            assert await stt.transcribe(bytes(1920), 24000) == "搜索苹果"
        parts = reqs[0]["input"][-1]["content"]
        assert len(parts) == 2 and parts[1]["type"] == "input_image"
        assert base64.b64decode(parts[0]["audio_url"].split(",")[-1]).startswith(b"RIFF")
        assert len(reqs[1]["input"][-1]["content"]) == 1
    asyncio.run(run())


@pytest.mark.parametrize("status", [200, 401, 403, 429, 503])
def test_no_partial_speech_no_credentials_no_retries(monkeypatch, ark, status):
    async def run():
        http, reqs = mock_response(monkeypatch, '{"transcript":"go","addressed":true}', False, status)
        async with http:
            with pytest.raises(ProviderError) as err:
                await make_stt(ark.stt, ark).transcribe(bytes(1920), 24000)
        assert FAKE not in str(err.value)
        assert len(reqs) == 1
    asyncio.run(run())


def test_ark_mismatched_provider_rejected(ark):
    async def run():
        s = Session(ark)
        with pytest.raises(ValueError):
            await s.live_start("qwen:other")
        assert s.live is None
        await s.close()
    asyncio.run(run())


def test_ark_silence_and_stopped_utterance_never_upload(ark):
    async def run():
        s = Session(ark)
        await s.live_start()
        a = s.live
        a.backend.transcribe = AsyncMock()
        for _ in range(50):
            a.feed_audio(bytes(1920))
        a.feed_audio(b"\x80\x22"*4800)
        await s.live_stop()
        await asyncio.sleep(0)
        assert s.live is None and not a.backend.transcribe.called
        await s.close()
    asyncio.run(run())
