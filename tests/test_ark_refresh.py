"""Offline Ark batch invalidation with synthetic frames, AX and wire acknowledgements."""
import asyncio
from unittest.mock import AsyncMock

import pytest

from freefall.config import Config
from freefall.decide.base import Answer
from freefall.elements import ElementTable
from freefall.providers import ark
from freefall.server.session import Session
from freefall.types import Frame

SPEC = "ark:" + ark.MODEL
AUDIO = b"\x80\x21" * 9600 + bytes(1920 * 19)
ENTER = 'type #1 "苹果"'
PRESS = "press #2"
DONE = 'done "搜索完成"'
ASK = "在搜索框输入苹果并点击搜索按钮"


class Scenario:
    def __init__(self, monkeypatch, change):
        config = Config(provider=SPEC, stt=SPEC, live_provider=SPEC, decider="local",
                        live_silence_ms=700, max_turns=3, app_response_timeout_s=.002)
        config.api_key = lambda vendor: "test-placeholder"
        self.s = s = Session(config, ws=AsyncMock())
        s.target_app, s.capture_mode = "test.fixture", "app"
        s.modes.add("background")
        s.mode = "background"
        self.sent, self.checks, self.plans = [], [], []
        self.change = change
        self.request = ASK
        self.first = [ENTER, PRESS, DONE]
        self.fresh = [PRESS, DONE]
        self.confirm = False
        self.approvals = 0
        self.view("original")
        s.emit = self.emit
        monkeypatch.setattr("freefall.server.session.get_decider", lambda *_: self)
        monkeypatch.setattr(ark.ArkProvider, "stream", self.stream)
        monkeypatch.setattr(ark, "sse_json", self.no_network)

    @staticmethod
    def no_network(*args, **kwargs):
        raise AssertionError("unexpected provider access")

    def view(self, tag, *, old_table=False, value="", moved=False):
        f = self.s.ring.push(Frame(tag.encode(), 800, 400, self.s.clock.now(),
                                   meta={"display": 1, "region": [10 if moved else 0, 0, 800, 400],
                                         "windows": 1, "scale": 2}))
        if old_table:
            self.s.elements.latest.frame_seq = f.seq
            return
        self.s.elements.put(ElementTable(f"table-{f.seq}", f.seq, 800, 400, {
            1: dict(role="AXTextField", id="search-field", value=value, x=100, y=100, w=140, h=28),
            2: dict(role="AXButton", id="search-button", title="Search", x=260, y=100, w=60, h=28),
        }))

    async def transcribe(self, *args, **kw):
        kw["plan"].prepare(self.first)
        return self.request

    async def stream(self, messages, *, images=(), **kw):
        self.plans.append((images[-1].jpeg, messages[-1].content))
        yield "\n".join(self.fresh) + "\n"

    async def decide(self, questions, *, text="", **kw):
        answers = []
        for q in questions:
            if q.name == "risk":
                self.checks.append(text)
                if self.change == "risk" and PRESS in text and not self.plans:
                    while not self.sent:
                        await asyncio.sleep(.001)
                    self.view("typed", value="苹果")
                score = 4 if self.confirm and PRESS in text else 0
                answers.append(Answer(q.name, q.kind, score=score))
            else:
                answers.append(Answer(q.name, q.kind, probability=1 if q.name == "step_done" and
                                      any(c.startswith("press") for c in self.sent) else 0))
        return answers

    async def emit(self, kind, **d):
        s = self.s
        if kind == "confirm.request":
            self.approvals += 1
            self.view("changed-during-confirmation", value="苹果")
            s.resolve(d["confirm_id"], True)
        if self.change == "late" and kind == "computer.safety.finished" and self.sent == [ENTER] and not self.plans:
            self.view("typed", value="苹果")
        if kind != "computer.commands":
            return
        item, = d["cmds"]
        self.sent.append(item["line"])
        if len(self.sent) == 1:
            if self.change in ("image", "table", "both", "renumber", "geometry"):
                self.view("original" if self.change == "table" else "typed", old_table=self.change == "image",
                          value="苹果", moved=self.change == "geometry")
                if self.change == "renumber":
                    controls = s.elements.latest.elements
                    controls[3] = controls[2]
                    controls[2] = dict(controls[2], id="send", title="Send")
            if self.change == "heartbeat":
                self.view("original", old_table=True)
            if self.change == "mode":
                s.mode = "guide"
            if self.change == "target":
                s.target_app = "other.test"
            if self.change == "scope":
                s.capture_mode = "screen"
            if self.change == "interruption":
                asyncio.get_running_loop().call_soon(s.live.feed_audio, AUDIO[:6*1920])
                await asyncio.sleep(0)  # other websocket input while waiting for the acknowledgement
        s.resolve(item["cmd_id"], {"ok": True, "observed": {"via": "mock"}})

    async def run(self):
        try:
            await self.s.live_start()
            live = self.s.live
            live.backend.transcribe = self.transcribe
            live.feed_audio(AUDIO)
            try:
                await asyncio.wait_for(live.turn, 2)
            except asyncio.CancelledError:
                assert self.change == "interruption"
            await live.ready
            assert self.s.current is None and not self.s.pending
            task, = await self.s.call("tasks")
            return task["state"]
        finally:
            await self.s.close()


@pytest.mark.parametrize("change", ["image", "table", "both", "risk", "late", "renumber"])
def test_new_view_replans_only_the_unfinished_work(monkeypatch, change):
    trial = Scenario(monkeypatch, change)
    button = "press #3" if change == "renumber" else PRESS
    trial.fresh = [ENTER, button, DONE]  # the new planner tries to type twice
    assert asyncio.run(trial.run()) == "done"
    assert trial.sent == [ENTER, button, DONE]
    (pixels, prompt), = trial.plans
    assert pixels == (b"original" if change == "table" else b"typed")
    assert ENTER in prompt and "苹果" in prompt
    assert any(button in decision for decision in trial.checks)


@pytest.mark.parametrize("change", ["none", "heartbeat"])
def test_identical_observation_keeps_fast_path(monkeypatch, change):
    trial = Scenario(monkeypatch, change)
    assert asyncio.run(trial.run()) == "done"
    assert not trial.plans and trial.sent == [ENTER, PRESS, DONE]


@pytest.mark.parametrize("change", ["none", "both"])
def test_stale_confirmation_cannot_be_used_on_cached_or_fresh_turn(monkeypatch, change):
    trial = Scenario(monkeypatch, change)
    trial.confirm = True
    assert asyncio.run(trial.run()) == "stopped"
    assert trial.sent == [ENTER] and trial.approvals == 1
    assert len(trial.plans) == int(change == "both")


@pytest.mark.parametrize("change", ["target", "mode", "scope", "geometry", "interruption"])
def test_changed_scope_and_interruption_stop_instead_of_refresh(monkeypatch, change):
    trial = Scenario(monkeypatch, change)
    assert asyncio.run(trial.run()) == "stopped"
    assert trial.sent == [ENTER] and not trial.plans


@pytest.mark.parametrize("repeat", [False, True])
def test_repeated_submit_limited_to_same_intent_after_refresh(monkeypatch, repeat):
    trial = Scenario(monkeypatch, "both")
    if repeat:
        trial.request = "输入苹果，连续点击搜索两次"
    trial.fresh = [ENTER, PRESS, PRESS, DONE]
    assert asyncio.run(trial.run()) == "done"
    assert trial.sent == [ENTER, PRESS] + ([PRESS] if repeat else []) + [DONE]


def test_same_label_on_another_button_is_not_a_duplicate(monkeypatch):
    trial = Scenario(monkeypatch, "both")
    original = trial.view

    def view(*args, **kw):
        original(*args, **kw)
        elements = trial.s.elements.latest.elements
        elements[3] = dict(elements[2], x=400, id="another-search-button")

    trial.view = view
    trial.fresh = [PRESS, "press #3", DONE]
    assert asyncio.run(trial.run()) == "done"
    assert trial.sent == [ENTER, PRESS, "press #3", DONE]


REPLACE = "把搜索框中的原内容替换为“新月”，再点击一次 Search 搜索。"
SELECT = ["press #2", "press cmd+a"]
WRITE = 'type "新月"'
SUBMIT = "press #3"


class Form(Scenario):
    """Model a real select-all, text input, submit and failed-verification retry."""
    def __init__(self, monkeypatch, effect="replace", two_fields=False):
        self.values = {2: "海棠"}
        if two_fields:
            self.values[4] = ""
        self.effect = effect
        self.replies = []
        self.focus = 2
        self.scripts = [
            [*SELECT, WRITE, SUBMIT, DONE],
            ["press #2", "press ctrl+a", WRITE, "press return", DONE],
            ['type #2 "新月"', SUBMIT, DONE],
        ]
        super().__init__(monkeypatch, "form")
        self.s.cfg.max_turns = 6
        self.s.cfg.app_response_timeout_s = .04
        self.request = REPLACE

    def view(self, name):
        s = self.s
        f = s.ring.push(Frame(name.encode(), 800, 400, s.clock.now()))
        controls = {n: dict(role="AXTextField", id=f"field-{n}", x=100, y=n*45, w=140, h=28, value=value)
                    for n, value in self.values.items()}
        controls[3] = dict(role="AXButton", id="lookup", title="Search", x=260, y=90, w=60, h=28)
        s.elements.put(ElementTable(f"table-{f.seq}", f.seq, 800, 400, controls))

    async def stream(self, messages, *, images=(), **kw):
        script = self.scripts[min(len(self.plans), len(self.scripts)-1)]
        self.plans.append(script)
        yield "\n".join(script) + "\n"

    async def decide(self, questions, **kw):
        # Force failed checks even after the test client has acknowledged
        # the first submit. The planner then tries the GUI and Return paths.
        return [Answer(q.name, q.kind, score=0, probability=float(len(self.plans) >= len(self.scripts)))
                for q in questions]

    async def emit(self, kind, **d):
        if kind == "say":
            self.replies.append(d["text"])
        if kind != "computer.commands":
            return
        from freefall.commands import parse_line
        item, = d["cmds"]
        line = item["line"]
        self.sent.append(line)
        cmd = parse_line(line, elements=self.s.elements.latest)
        if cmd.verb in ("el_type", "el_focus", "el_press") and cmd.args["el"] in self.values:
            self.focus = cmd.args["el"]
        if cmd.verb in ("type", "el_type"):
            text = cmd.args["text"]
            if self.effect == "append":
                self.values[self.focus] += text
            else:
                self.values[self.focus] = text
            if self.effect == "delayed":
                asyncio.get_running_loop().call_later(.003, self.view, "updated")
            elif self.effect != "missing":
                self.view("updated")
        self.s.resolve(item["cmd_id"], {"ok": True, "observed": {"via": "mock"}})

    async def issue(self, source="text"):
        import json
        from freefall.server.session import HEADER
        if source == "text":
            await self.s.receive(json.dumps({"type": "input.text.append", "data": {"text": self.request}}))
        else:
            await self.s.receive(HEADER.pack(2, 0, 1) + AUDIO)
            await self.s.receive(json.dumps({"type": "input.audio.end", "data": {}}))
            await self.s.transcription
        await asyncio.wait_for(self.s.job, 2)
        assert self.s.current is None
        return (await self.s.call("tasks"))[-1]

    def execute(self, source="text"):
        async def run():
            try:
                return await self.issue(source)
            finally:
                await self.s.close()
        return asyncio.run(run())


@pytest.mark.parametrize("effect", ["append", "missing"])
@pytest.mark.parametrize("source", ["text", "ptt"])
def test_misapplied_replacement_stops_before_submit_or_retry(monkeypatch, effect, source):
    trial = Form(monkeypatch, effect)
    monkeypatch.setattr("freefall.server.session.make_stt", lambda *a: AsyncMock(transcribe=AsyncMock(return_value=REPLACE)))
    task = trial.execute(source)
    assert task["state"] == "stopped" and len(trial.plans) == 1
    assert trial.sent == [*SELECT, WRITE] and SUBMIT not in trial.sent
    assert any("核对" in text for text in trial.replies)
    if effect == "append":
        assert trial.values[2] == "海棠新月"


@pytest.mark.parametrize("effect", ["replace", "delayed"])
@pytest.mark.parametrize("first", [SUBMIT, "press return", "click 272 100 left"])
def test_verified_replacement_is_not_repeated_after_failed_checks(monkeypatch, effect, first):
    trial = Form(monkeypatch, effect)
    # Ark writes on a 0–1000 grid. The wire frame is 800 x 400.
    trial.scripts[0][-2] = "click 340 250 left" if first.startswith("click") else first
    result = trial.execute()
    assert result["state"] == "done" and len(trial.plans) == 3
    assert trial.values[2] == "新月"
    assert [line for line in trial.sent if line.startswith("type")] == [WRITE]
    assert [line for line in trial.sent if line in {SUBMIT, "press return", "click 272 100 left"}] == [first]


def test_different_values_and_fields_are_independent(monkeypatch):
    trial = Form(monkeypatch, two_fields=True)
    trial.request = "填写两个输入框"
    trial.scripts = [
        ['type #2 "新月"', 'type #4 "新月"', SUBMIT, DONE],
        ['type #2 "明月"', SUBMIT, DONE],
    ]
    assert trial.execute()["state"] == "done"
    assert trial.values == {2: "明月", 4: "新月"}
    assert trial.sent.count(SUBMIT) == 2


def test_new_request_and_explicit_repetition_stay_available(monkeypatch):
    trial = Form(monkeypatch, "append")
    trial.request = "连续输入两次新月，再连续点击两次搜索"
    trial.scripts = [[WRITE, WRITE, SUBMIT, SUBMIT, DONE]]
    async def run():
        try:
            for _ in range(2):
                assert (await trial.issue())["state"] == "done"
            assert trial.sent.count(WRITE) == trial.sent.count(SUBMIT) == 4
        finally:
            await trial.s.close()
    asyncio.run(run())


def test_independent_plain_instructions_can_request_the_same_action(monkeypatch):
    trial = Form(monkeypatch)
    trial.request = "输入新月，再点击一次搜索"
    trial.scripts = [[WRITE, SUBMIT, DONE]]
    async def run():
        try:
            for _ in range(2):
                assert (await trial.issue())["state"] == "done"
            assert trial.sent.count(WRITE) == trial.sent.count(SUBMIT) == 2
        finally:
            await trial.s.close()
    asyncio.run(run())


@pytest.mark.parametrize("request_text", [
    "输入新月，再点击一次搜索。",
    "输入新月，再点击1次搜索。",
    "输入新月并点一下搜索，不要重复点击。",
    "Enter the query and click Search. Do not retry or repeat the click.",
])
def test_sequencing_one_click_is_not_permission_to_repeat_it(monkeypatch, request_text):
    trial = Form(monkeypatch)
    trial.request = request_text
    assert trial.execute()["state"] == "done"
    assert trial.sent.count(WRITE) == trial.sent.count(SUBMIT) == 1
    assert "press return" not in trial.sent


def test_bare_typing_resolves_the_selected_field_even_with_another_visible_field(monkeypatch):
    trial = Form(monkeypatch, "append", two_fields=True)
    assert trial.execute()["state"] == "stopped"
    assert trial.values == {2: "海棠新月", 4: ""}
    assert trial.sent == [*SELECT, WRITE]


def test_replacement_by_element_id_also_needs_a_matching_readback(monkeypatch):
    trial = Form(monkeypatch, "append")
    trial.scripts = [['type #2 "新月"', "press return", DONE]]
    assert trial.execute()["state"] == "stopped"
    assert trial.sent == ['type #2 "新月"']
    assert trial.replies and "核对" in trial.replies[-1]


def test_same_button_with_a_different_form_value_remains_available(monkeypatch):
    trial = Form(monkeypatch)
    trial.request = "在两个查询条件下使用搜索按钮"
    trial.scripts = [[SUBMIT, DONE], [SUBMIT, DONE]]
    original = trial.emit

    async def change_value(kind, **d):
        await original(kind, **d)
        if kind == "computer.commands" and trial.sent == [SUBMIT]:
            trial.values[2] = "明月"
            trial.view("new-query")

    trial.s.emit = change_value
    assert trial.execute()["state"] == "done"
    assert trial.sent.count(SUBMIT) == 2
