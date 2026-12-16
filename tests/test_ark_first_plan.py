"""Offline checks for a single Ark utterance, from PCM through the normal gate."""
import asyncio
import json
import struct
from unittest.mock import AsyncMock

import pytest

from freefall.commands import parse_line
from freefall.config import Config
from freefall.decide import base as dq, get_decider
from freefall.elements import ElementTable
from freefall.providers import ark
from freefall.providers.base import ProviderError
from freefall.safety.gate import SafetyGate
from freefall.server.session import HEADER, Session
from freefall.types import DisplayGeometry, Frame


SPEC = "ark:" + ark.MODEL
FAKE = "test-only-not-a-real-credential"
VOICE = b"\x00\x21" * 960
DONE = {"type": "response.completed", "response": {"status": "completed"}}


@pytest.fixture
def cfg(monkeypatch):
    monkeypatch.setenv("ARK_API_KEY", FAKE)
    # No live HTTP client may be created, even on regressions.
    def no_network(*args, **kwargs):
        raise AssertionError("unexpected HTTP request")
    monkeypatch.setattr(ark, "sse_json", no_network)
    return Config(provider=SPEC, stt=SPEC, live_provider=SPEC, decider="local",
                  max_turns=1, app_response_timeout_s=.001, live_silence_ms=300)


def picture(t=0):
    return Frame(b"frame", 800, 400, t, seq=1, display=DisplayGeometry(1, 0, 0, 800, 400),
                 meta={"display": 1, "region": [0, 0, 800, 400], "scale": 2.0})


def controls():
    return ElementTable("t1", 1, 800, 400, {
        1: {"role": "AXButton", "label": "搜索", "x": 100, "y": 100, "w": 50, "h": 20}
    })


def opened(cfg):
    s = Session(cfg, ws=AsyncMock())
    s.emit = AsyncMock()
    s.request = AsyncMock(return_value={"ok": True})
    s.ring.push(picture(s.clock.now()))
    return s


def speak(a):
    a.feed_audio(VOICE * 10)
    a.feed_audio(bytes(1920 * 10))


def event(kind, **kwargs):
    return json.dumps({"type": kind, "data": kwargs})


def lines(s):
    return [c.kwargs["cmds"][0]["line"] for c in s.request.await_args_list if c.args[1] == "computer.commands"]


@pytest.mark.parametrize("changed", ["jpeg", "width", "height", "display", "region", "scale",
                                     "geometry", "ax", "new-table", "old-table", "mode"])
def test_snapshot_rejects_in_place_mutations(changed):
    f, table, mode = picture(), controls(), "background"
    p = ark.FirstPlan(f, table, mode, [])
    p.prepare(["press #1"])
    assert p.matches(f, table, mode)
    if changed == "jpeg":
        f.jpeg = b"other"
    elif changed in ("width", "height"):
        setattr(f, changed, 200)
    elif changed == "region":
        f.meta["region"][0] += 10
    elif changed in ("display", "scale"):
        f.meta[changed] += 1
    elif changed == "geometry":
        f.display.x = 500
    elif changed == "ax":
        table.elements[1]["label"] = "发送"
    elif changed == "new-table":
        table = controls()
    elif changed == "old-table":
        f.seq += 1
    else:
        mode = "drive"
    assert not p.matches(f, table, mode)


def test_same_heartbeat_may_use_unchanged_controls_exactly_once():
    f, table = picture(), controls()
    p = ark.FirstPlan(f, table, "guide", [])
    p.prepare(['point #1 "搜索"'])
    f.seq = table.frame_seq = 2
    f.meta["client_ts"] = 5
    assert p.matches(f, table, "guide")
    async def run():
        assert [c async for c in p.stream()] == ['point #1 "搜索"\n']
        p.prepare(['point #1 "不能重放"'])
        assert not p.matches(f, table, "guide")
        assert not [c async for c in p.stream()]
    asyncio.run(run())


@pytest.mark.parametrize("bad", [None, [], "click 5 5", [False], ["hold cmd"], ["release cmd"],
                                 ["note \"old\""], ["click 1 2\ntype \"x\""], ["press #2"],
                                 ["click 3 2"] * 6, ["click 1 2", "not a command"]])
def test_invalid_plan_discards_all_lines(bad):
    p = ark.FirstPlan(picture(), controls(), "background", [])
    p.prepare(["click 1 2"])
    p.prepare(bad)
    assert not p.lines
    guide = ark.FirstPlan(picture(), controls(), "guide", [])
    guide.prepare(['say "只看"', "click 1 1"])
    assert not guide.lines


@pytest.mark.parametrize("mismatch", ["done", "output", "missing", "none"])
def test_speech_requires_matching_final_copy(monkeypatch, cfg, mismatch):
    delta = json.dumps({"addressed": True, "transcript": "open Safari", "lines": ['open "Safari"']})
    full = delta.replace("open Safari", "do not open Safari")
    async def events(*args, **kwargs):
        yield {"type": "response.output_text.delta", "delta": delta}
        if mismatch != "missing":
            yield {"type": "response.output_text.done", "text": full if mismatch == "done" else delta}
            yield {"type": "response.completed", "response": {"status": "completed", "output": [
                {"type": "message", "content": [{"type": "output_text", "text": full if mismatch == "output" else delta}]}
            ]}}
        else:
            yield DONE
    monkeypatch.setattr(ark, "sse_json", events)
    async def run():
        p = ark.FirstPlan(picture(), None, "background", [])
        stt = ark.ArkProvider(ark.MODEL, cfg)
        task = stt.transcribe(VOICE, 24000, hands_free=True, frame=p.frame, plan=p)
        if mismatch == "none":
            assert await task == "open Safari"
            assert p.lines == 'open "Safari"\n'
        else:
            with pytest.raises(ProviderError):
                await task
            assert not p.lines
    asyncio.run(run())


@pytest.mark.parametrize("bad", [
    {"type": "response.output_text.delta", "delta": None},
    {"type": "response.completed", "response": [FAKE]},
    {"type": "response.completed", "response": {"usage": FAKE}},
    {"type": "response.completed", "response": {"usage": {"output_tokens": []}}},
    {"type": "response.completed", "response": {"output": [{"type": "message", "content": [FAKE]}]}},
])
def test_invalid_stream_fields_do_not_expose_response(monkeypatch, cfg, bad):
    async def events(*args, **kwargs):
        yield {"type": "response.output_text.delta", "delta": '{"transcript":"打开"}'}
        yield bad
        yield DONE
    monkeypatch.setattr(ark, "sse_json", events)
    with pytest.raises(ProviderError) as err:
        asyncio.run(ark.ArkProvider(ark.MODEL, cfg).transcribe(VOICE, 24000))
    assert FAKE not in str(err.value)


def test_parallel_safety_assessment_uses_its_own_stream_clock(monkeypatch, cfg):
    async def run():
        started, overlap, release = asyncio.Event(), asyncio.Event(), asyncio.Event()
        gate = SafetyGate(get_decider("structured:" + SPEC, cfg))
        async def events(*args, **kwargs):
            first = not started.is_set()
            if not first:
                overlap.set()
                await release.wait()
            yield {"type": "response.output_text.delta", "delta": '{"answers":[{"name":"risk","score":4}]}'}
            if first:
                started.set()
                await overlap.wait()
            yield DONE
        monkeypatch.setattr(ark, "sse_json", events)
        a = asyncio.create_task(gate.assess(parse_line("click 1 2")))
        await started.wait()
        b = asyncio.create_task(gate.assess(parse_line("click 3 4")))
        one = await a
        release.set()
        two = await b
        assert one.action == two.action == "confirm"
        assert one.backend == two.backend == "structured:" + SPEC
    asyncio.run(asyncio.wait_for(run(), 3))


def test_speech_preview_becomes_normal_gated_commands_not_a_second_planner_call(cfg):
    async def run():
        s = opened(cfg)
        try:
            await s.live_start()
            a = s.live
            async def recognize(*args, **kwargs):
                kwargs["plan"].prepare(["click 500 500", 'done "OK"'])
                return "选择屏幕中央"
            a.backend.transcribe = recognize
            speak(a)
            await a.turn
            assert lines(s) == ["click 400 200 left", 'done "OK"']
            assert sum(c.args[0] == "computer.safety.finished" for c in s.emit.await_args_list) == 2
            assert a.first_plan is None
            assert a.history == [{"request": "选择屏幕中央", "reply": "已预演 1 步（点击），没有实际操作应用。"}]
        finally:
            await s.close()
    asyncio.run(run())


def test_changed_region_during_asr_replans_on_current_frame(monkeypatch, cfg):
    async def run():
        s = opened(cfg)
        requests = []
        async def replanned(self, messages, *, images=(), **kwargs):
            requests.append(images[-1].meta["region"])
            yield 'say "重新查看"\n'
        monkeypatch.setattr(ark.ArkProvider, "stream", replanned)
        await s.live_start()
        try:
            async def recognize(*args, **kwargs):
                kwargs["plan"].prepare(["click 500 500"])
                await s.receive(event("media.frame.meta", seq=1, region=[50, 0, 800, 400]))
                return "点选屏幕中央"
            s.live.backend.transcribe = recognize
            speak(s.live)
            await s.live.turn
            assert requests == [[50, 0, 800, 400]]
            assert lines(s) == ['say "重新查看"']
        finally:
            await s.close()
    asyncio.run(run())


@pytest.mark.parametrize("approve", [True, False])
def test_confirmation_is_required_and_stale_approval_never_clicks(cfg, approve):
    async def run():
        s = opened(cfg)
        s.modes.add("background")
        s.mode = "background"
        async def request(key, kind, timeout, **kwargs):
            if kind == "confirm.request":
                if approve:
                    s.ring.newest().meta["scale"] = 3
                return approve
            return {"ok": True}
        s.request.side_effect = request
        async def recognize(*args, **kwargs):
            kwargs["plan"].prepare(['type "send a payment"'])
            return "send a payment"
        try:
            await s.live_start()
            s.live.backend.transcribe = recognize
            speak(s.live)
            await s.live.turn
            assert any(c.args[1] == "confirm.request" for c in s.request.await_args_list)
            assert not lines(s) and s.stopped and not s.ark_history
        finally:
            await s.close()
    asyncio.run(run())


@pytest.mark.parametrize("invalid", [
    HEADER.pack(2, 0, 1) + b"x",
    HEADER.pack(2, -1, 1) + VOICE,
    HEADER.pack(2, float("nan"), 1) + VOICE,
    HEADER.pack(2, 0, 1) + bytes(24000 * 2 * 120 + 2),
    b"\x02", event("input.text.append", text="   "), event("input.text.append", text=None),
], ids=["odd", "negative-ts", "nan-ts", "too-big", "truncated", "blank-text", "null-text"])
def test_invalid_input_does_not_cancel_a_running_user_task(cfg, invalid):
    async def run():
        s = opened(cfg)
        s.job = s.user_job = asyncio.create_task(asyncio.sleep(10))
        try:
            with pytest.raises((ValueError, struct.error)):
                await s.receive(invalid)
            assert not s.job.done() and not s.job.cancelling()
        finally:
            await s.close()
    asyncio.run(run())


def test_user_interrupts_user_but_neither_text_nor_speech_cancels_mcp(cfg):
    async def run():
        s = opened(cfg)
        async def pending(brain, task):
            await asyncio.Event().wait()
        s.plan = pending
        try:
            await s.receive(event("input.text.append", text="找到导出"))
            original = s.job
            await s.receive(event("input.text.append", text="改成打印"))
            assert original.cancelled() and s.job is s.user_job
            replacement = s.job
            await s.receive(HEADER.pack(2, 0, 2) + VOICE)
            assert replacement.cancelled() and s.audio == VOICE
            s.audio.clear()
            await s.call("run_task", text="外部任务")
            mcp = s.job
            await s.receive(event("input.text.append", text="不能覆盖"))
            await s.receive(HEADER.pack(2, 0, 3) + VOICE)
            assert not s.audio
            await s.live_start()
            s.live.backend.transcribe = AsyncMock()
            speak(s.live)
            await s.live_stop()
            assert s.job is mcp and not mcp.cancelling() and not mcp.done()
        finally:
            await s.close()
    asyncio.run(run())


@pytest.mark.parametrize("source", ["text", "voice"])
def test_local_instant_command_preserved_and_owned(cfg, source):
    async def run():
        s = opened(cfg)
        try:
            if source == "voice":
                await s.live_start()
                s.live.backend.transcribe = AsyncMock(return_value="scroll down")
                speak(s.live)
                await s.live.turn
            else:
                await s.receive(event("input.text.append", text="scroll down"))
            await s.job
            assert s.user_job is s.job and lines(s) == ["scroll 400 200 0 360"]
            assert any(c.args[0] == "computer.safety.finished" for c in s.emit.await_args_list)
        finally:
            await s.close()
    asyncio.run(run())


def test_slow_ptt_reply_after_text_interrupt_is_discarded(monkeypatch, cfg):
    async def run():
        s = opened(cfg)
        pending = asyncio.Event()
        async def slow(*args):
            pending.set()
            try:
                await asyncio.sleep(60)
            except asyncio.CancelledError:
                return "scroll down"
        monkeypatch.setattr("freefall.server.session.make_stt", lambda *args: AsyncMock(transcribe=slow))
        try:
            await s.receive(HEADER.pack(2, 0, 7) + VOICE)
            await s.receive(event("input.audio.end"))
            await asyncio.wait_for(pending.wait(), 1)
            await s.receive(event("input.text.append", text="scroll up"))
            s.ring.push(picture(s.clock.now()))
            await s.job
            assert lines(s) == ["scroll 400 200 0 -360"]
            assert [t.title for t in s.tasks.list()] == ["scroll up"]
        finally:
            await s.close()
    asyncio.run(run())


def test_late_voice_does_not_run_after_mode_or_external_task_change(cfg):
    async def run():
        s = opened(cfg)
        s.modes.add("guide")
        try:
            await s.live_start()
            async def recognize(*args, **kw):
                kw["plan"].prepare(["click 200 100"])
                await s.call("set_mode", mode="guide")
                await s.call("set_mode", mode="dry-run")
                return "scroll down"
            s.live.backend.transcribe = recognize
            speak(s.live)
            await s.live.turn
            assert not s.job and not lines(s)
        finally:
            await s.close()
    asyncio.run(run())


def test_ark_verified_reply_shared_by_voice_and_text_expires(monkeypatch, cfg):
    async def run():
        s = opened(cfg)
        cfg.decider = "structured:" + SPEC
        s.mode = "background"
        s.modes.add("background")
        prompts = []
        async def respond(self, messages, **kwargs):
            if "top-level JSON string 'reply'" in messages[0].content:
                yield '{"answers":[{"name":"step_done","probability":0.98}],"reply":"已显示第三项。"}'
            else:
                prompts.append(messages[-1].content)
                yield 'done "选择结果"\n'
        monkeypatch.setattr(ark.ArkProvider, "stream", respond)
        try:
            await s.live_start()
            s.live.backend.transcribe = AsyncMock(return_value="第三项是什么")
            speak(s.live)
            await s.live.turn
            assert s.recent_ark_history() == [{"request": "第三项是什么", "reply": "已显示第三项。"}]
            assert [c.kwargs["text"] for c in s.emit.await_args_list if c.args[0] == "say"] == ["已显示第三项。"]
            await s.live_stop()
            await s.receive(event("input.text.append", text="再确认一次"))
            await s.job
            assert "已显示第三项。" in prompts[-1]
            s.mode = "dry-run"
            assert s.recent_ark_history() == []
            s.mode = "background"
            now = s.clock.now()
            s.clock.now = lambda: now + 301
            assert s.recent_ark_history() == []
        finally:
            await s.close()
    asyncio.run(run())


def test_late_verification_cannot_overwrite_newer_low_confidence_result(monkeypatch, cfg):
    async def run():
        checker = get_decider("structured:" + SPEC, cfg)
        t1, t2 = asyncio.Event(), asyncio.Event()
        async def decider(*args, **kwargs):
            if not t1.is_set():
                t1.set()
                await t2.wait()
                yield '{"answers":[{"name":"step_done","probability":0.9}],"reply":"旧答案"}'
            else:
                yield '{"answers":[{"name":"step_done","probability":0.2}],"reply":"不确定"}'
        monkeypatch.setattr(checker.provider, "stream", decider)
        old = asyncio.create_task(checker.decide([dq.step_done()]))
        await t1.wait()
        await checker.decide([dq.step_done()])
        t2.set()
        await old
        assert not checker.verified_reply
    asyncio.run(asyncio.wait_for(run(), 1))


def test_missing_frames_or_failed_asr_only_emit_safe_chinese_errors(cfg):
    async def run():
        s = opened(cfg)
        try:
            await s.live_start()
            s.live.backend.transcribe = AsyncMock(side_effect=ProviderError(FAKE))
            speak(s.live)
            await s.live.turn
            s.ring.newest().t = -10
            s.ring.wait_for = AsyncMock(return_value=None)
            speak(s.live)
            await s.live.turn
            assert s.live.backend.transcribe.await_count == 1
            errors = [c.kwargs for c in s.emit.await_args_list if c.args[0] == "error"]
            assert [e["code"] for e in errors] == ["ark_audio", "no_frame"]
            assert all(FAKE not in e["message"] and "请" in e["message"] for e in errors)
            assert not lines(s)
        finally:
            await s.close()
    asyncio.run(run())


def test_late_geometry_update_after_working_label_never_posts_command(cfg):
    async def run():
        s = opened(cfg)
        # Use the actual Session.request to exercise the last await before send.
        del s.request
        original = s.label
        async def label(value):
            if value == "Working":
                s.ring.newest().meta["region"][0] = 20
            await original(value)
        s.label = label
        async def recognize(*args, **kwargs):
            kwargs["plan"].prepare(["click 400 500"])
            return "选择第一个"
        try:
            await s.live_start()
            s.live.backend.transcribe = recognize
            speak(s.live)
            await asyncio.wait_for(s.live.turn, 1)
            assert not [c for c in s.emit.await_args_list if c.args[0] == "computer.commands"]
            assert s.stopped and not s.pending and s._ark_planning is None
        finally:
            await s.close()
    asyncio.run(run())


def test_mcp_releasing_mid_recording_does_not_rearm_partial_audio(cfg):
    async def run():
        s = opened(cfg)
        try:
            release = asyncio.Event()
            s.job = asyncio.create_task(release.wait())
            await s.receive(HEADER.pack(2, 0, 1) + VOICE)
            release.set()
            await s.job
            await s.receive(HEADER.pack(2, .04, 2) + VOICE)
            await s.receive(event("input.audio.end"))
            assert not s.audio and not s.transcription
            await s.receive(HEADER.pack(2, 1, 3) + VOICE)
            assert s.audio == VOICE
        finally:
            await s.close()
    asyncio.run(run())


def test_typing_discards_the_rest_of_the_previous_spoken_sentence(cfg):
    async def run():
        s = opened(cfg)
        try:
            await s.live_start()
            a = s.live
            a.backend.transcribe = AsyncMock(return_value="scroll down")
            a.feed_audio(VOICE * 4)
            await a.ready
            await s.receive(event("input.text.append", text="scroll up"))
            await s.job
            speak(a)
            await asyncio.sleep(0)
            assert not a.backend.transcribe.called and lines(s) == ["scroll 400 200 0 -360"]
            speak(a)
            await a.turn
            assert a.backend.transcribe.await_count == 1 and lines(s)[-1] == "scroll 400 200 0 360"
        finally:
            await s.close()
    asyncio.run(run())


def test_timeout_insensitive_transcriber_cannot_start_late_action(cfg, monkeypatch):
    timeout = asyncio.timeout
    monkeypatch.setattr(asyncio, "timeout", lambda delay: timeout(.01 if delay == 25 else delay))
    async def run():
        s = opened(cfg)
        async def stale(*args, **kwargs):
            try:
                await asyncio.sleep(2)
            except asyncio.CancelledError:
                return "scroll down"
        try:
            await s.live_start()
            s.live.backend.transcribe = stale
            speak(s.live)
            await asyncio.wait_for(s.live.turn, 1)
            assert not s.job and not lines(s)
            assert any(c.args == ("error",) for c in s.emit.await_args_list)
        finally:
            await s.close()
    asyncio.run(run())


@pytest.mark.parametrize("finish", [True, False])
def test_preview_counts_the_simulated_steps_without_checking_for_a_real_change(monkeypatch, cfg, finish):
    """A simulated search cannot make a real results label appear."""
    async def run():
        from freefall.brain import Brain
        s = opened(cfg)
        calls = []
        async def stream(self, *args, **kwargs):
            calls.append(1)
            yield 'click 200 300\ntype "海棠"\npress enter\n'
            if finish:
                yield 'done "已经提交"\n'
        verify = AsyncMock(return_value=0.0)
        monkeypatch.setattr(ark.ArkProvider, "stream", stream)
        monkeypatch.setattr(Brain, "_verify_done", verify)
        try:
            await s.start("在搜索框输入海棠并搜索", from_app=True)
            await s.job
            assert len(calls) == 1
            assert not verify.called and not s.stopped
            assert len(lines(s)) == 3 + finish
            assert all(c.kwargs["cmds"][0]["mode"] == "dry-run"
                       for c in s.request.await_args_list if c.args[1] == "computer.commands")
            replies = [c.kwargs["text"] for c in s.emit.await_args_list if c.args == ("say",)]
            assert len(replies) == 1 and "预演" in replies[0] and "3 步" in replies[0]
            assert "没有" in replies[0] and "已经提交" not in replies[0]
        finally:
            await s.close()
    asyncio.run(run())


def test_failed_client_ack_cannot_be_described_as_a_successful_preview(monkeypatch, cfg):
    async def run():
        s = opened(cfg)
        async def stream(self, *args, **kwargs):
            yield 'click 200 300\ndone "完成"\n'
        monkeypatch.setattr(ark.ArkProvider, "stream", stream)
        s.request = AsyncMock(return_value={"ok": False, "error": "stale_target"})
        try:
            await s.start("点击搜索", from_app=True)
            await s.job
            assert s.stopped
            assert not s.recent_ark_history()
            assert not any(c.args == ("say",) for c in s.emit.await_args_list)
        finally:
            await s.close()
    asyncio.run(run())


def test_after_stop_even_same_tick_audio_waits_for_a_newer_frame(cfg, monkeypatch):
    async def run():
        s = opened(cfg)
        monkeypatch.setattr(s.clock, "now", lambda: 1.0)
        try:
            s.ring.push(picture(1.0))
            await s.stop(notify=False)
            waiting = asyncio.create_task(s.fresh())
            await asyncio.sleep(0)
            assert not waiting.done()
            s.ring.push(picture(.98))  # even a newer sequence can't move backwards in time
            await asyncio.sleep(.03)
            assert not waiting.done()
            s.ring.push(picture(1.0))
            await asyncio.wait_for(waiting, 1)
            assert s.fresh_after is None
        finally:
            await s.close()
    asyncio.run(run())


@pytest.mark.parametrize("error, hint", [
    ("selection_unverified", "选中"), ("replacement_unverified", "替换"),
    ("off_target_app", "共享应用"), ("observation_changed", "画面"),
    ("off_target_window", "遮挡"), ("no_target_app", "已退出"),
])
def test_failed_input_displays_only_the_safe_reason(monkeypatch, cfg, error, hint):
    async def run():
        s = opened(cfg)
        s.mode = "background"
        s.modes.add(s.mode)
        async def stream(*args, **kwargs):
            yield 'type "test"\n'
        monkeypatch.setattr(ark.ArkProvider, "stream", stream)
        s.request = AsyncMock(return_value={"ok": False, "error": error + ": " + FAKE})
        try:
            await s.start("输入测试内容", from_app=True)
            await s.job
            errors = [c.kwargs for c in s.emit.await_args_list if c.args == ("error",)]
            assert len(errors) == 1 and errors[0]["code"] == error
            assert hint in errors[0]["message"] and FAKE not in str(errors)
        finally:
            await s.close()
    asyncio.run(run())


@pytest.mark.parametrize("spoken", [
    "停", "停一下。", "停下来！", "停下來。", "停一停", "先停一下",
    "请停一下。", "請停一下！", "请停止", "請停止", "别动", "別動",
    "停止", "取消", "STOP!", "cancel.", "豆包，请停一下。", "Freefall, 停止！",
])
@pytest.mark.parametrize("continuous", [False, True], ids=["push-to-talk", "live"])
def test_ark_spoken_stop_never_reaches_the_planner(cfg, monkeypatch, spoken, continuous):
    async def run():
        s = opened(cfg)
        # The first voice packet must cancel the previous user turn. The
        # completed stop phrase must not become a second planning request.
        s.job = s.user_job = asyncio.create_task(asyncio.sleep(10))
        prior = s.job
        s.start = AsyncMock(side_effect=AssertionError("stop should bypass planning"))
        try:
            if continuous:
                await s.live_start()
                live = s.live
                live.backend.transcribe = AsyncMock(return_value=spoken)
                speak(live)
                s.ring.push(picture(s.clock.now()))  # fresh frame after interrupting the old task
                await live.turn
                live.backend.transcribe.assert_awaited_once()
                assert s.live is live
            else:
                stt = AsyncMock()
                stt.transcribe.return_value = spoken
                monkeypatch.setattr("freefall.server.session.make_stt", lambda *_: stt)
                await s.receive(HEADER.pack(2, 0, 1) + VOICE)
                await s.receive(event("input.audio.end"))
                await s.transcription
            assert prior.cancelled()
            s.start.assert_not_called()
            assert any(c.args == ("say",) and c.kwargs.get("text") == "已停止本轮。"
                       for c in s.emit.await_args_list)
            assert not s.request.called
        finally:
            await s.close()
    asyncio.run(run())


@pytest.mark.parametrize("text", [
    "停止播放", "别停止", "请不要停止。", "先停一下音乐", "请点击停止按钮",
    "取消订阅", "输入「停一下」", "stop the timer", "cancel my appointment",
    "豆包，先停一下，然后帮我打开收藏夹", "", "   ",
])
def test_ark_longer_requests_are_not_stop_commands(text):
    from freefall.live.ark import is_stop_phrase
    assert not is_stop_phrase(text)


def test_empty_ark_push_to_talk_finishes_with_a_retry_message(cfg, monkeypatch):
    async def run():
        s = opened(cfg)
        s.start = AsyncMock()
        stt = AsyncMock()
        stt.transcribe.return_value = ""
        monkeypatch.setattr("freefall.server.session.make_stt", lambda *_: stt)
        try:
            await s.listen(VOICE)
            s.start.assert_not_called()
            assert any(c.args == ("error",) and c.kwargs.get("code") == "audio_empty"
                       and "重说" in c.kwargs.get("message", "") for c in s.emit.await_args_list)
        finally:
            await s.close()
    asyncio.run(run())
