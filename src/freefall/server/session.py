"""One app, one task store and at most one acting turn at a time."""

import asyncio
import json
import math
import struct
import uuid
from collections import deque
from contextlib import AsyncExitStack
from dataclasses import asdict
from io import BytesIO

from PIL import Image

from .. import instant
from ..audio.stt import make_stt
from ..brain import BrainConfig
from ..commands import PIXELS
from ..capture.ring import FrameRing
from ..clock import SessionClock
from ..decide import Question, get_decider
from ..providers import get_provider
from ..tasks import TaskStore
from ..elements import ElementStore
from ..types import Frame
from .dispatch import DryRunOnly, SessionBrain, WireGate, WireSink, scripted

HEADER = struct.Struct(">BdI")
MODES = {"dry-run", "background", "drive", "guide"}
GUIDE_HISTORY = 6  # earlier question/answer pairs a Guide follow-up sees
ARK_NO_FRAME = "没有可用的新画面，请检查屏幕录制权限和共享应用是否可见。"


def _ark_error(detail, fallback):
    # Don't include provider response bodies, commands, task text or credentials.
    reasons = {
        "selection_unverified": "没有选中原来的文字，已停止。请让输入框可见后再试。",
        "replacement_unverified": "没有确认替换结果，已停止。请核对输入框内容。",
        "off_target_app": "共享应用不在最前面。请先切回该应用，核对内容后再操作。",
        "off_target_window": "点击位置被遮挡或超出共享窗口，已停止。请让目标控件完整显示后重试。",
        "no_target_app": "共享应用可能已退出。请重新打开并确认共享目标。",
        "stale_target": "目标控件已变化，旧操作已停止。请确认当前位置。",
        "observation_changed": "画面或共享窗口已变化，未继续执行旧指令。",
        "max_turns": "已达到本轮操作次数上限。请核对结果，再决定是否继续。",
    }
    if detail in reasons:
        return detail, reasons[detail]
    if detail == "preview incomplete":
        return "preview_incomplete", "预演中有步骤未通过检查，没有实际操作应用。"
    if detail in ("Ark HTTP 401", "Ark HTTP 403", "Missing ARK_API_KEY"):
        return "ark_auth", "请检查方舟密钥和豆包模型权限。"
    if detail == "Ark HTTP 429":
        return "ark_limit", "豆包已限流或额度不足，请稍后再试。"
    if detail == "waiting for a fresh frame" or detail.startswith("no frames captured"):
        return "no_frame", ARK_NO_FRAME
    return fallback


class NoModel:
    """The planner stand-in for instant commands: they never call a model."""

    name = "instant"
    coordinate_space = PIXELS
    timing = None

    def stream(self, *args, **kwargs):
        raise RuntimeError("instant commands never call a model")


def _point(value):
    """A client-sent {x, y} in global points, or None."""
    if not isinstance(value, dict):
        return None
    x, y = value.get("x"), value.get("y")
    if type(x) not in (int, float) or type(y) not in (int, float) or not (math.isfinite(x) and math.isfinite(y)):
        return None
    return {"x": float(x), "y": float(y)}


class Session:
    def __init__(self, cfg, ws=None):
        self.ws = ws
        self.local = ws is None
        self.cfg = cfg
        self.id = "s_" + uuid.uuid4().hex
        self.clock = SessionClock()
        self.ring = FrameRing(cfg.ring_size)
        self.tasks = TaskStore()
        self.mode = "dry-run"
        self.modes = {"dry-run"}
        self.consent = False
        self.serial = 0
        self.pending = {}
        self.audio = bytearray()
        self.job = None
        self.current = None
        self.user_job = None
        self.ark_epoch = 0  # invalidate late ASR/verification replies even if cancellation is swallowed
        self._ark_planning = None
        self._discard_ark_audio = False
        self.ark_history = deque(maxlen=4)
        self.stopping = False
        self.stopped = set()
        self.state = {}
        self.held = set()
        self.status = "Listening"
        self.fresh_after = None
        self.capture = None
        self.transcription = None
        self.display = 0
        self.live = None
        # Set from session.create: the app the client aims input at, if any.
        self.target_app = None
        # What the client's frames show: "screen" (the whole display, the
        # default) or "app" (Private mode: only target_app's windows, masked
        # and cropped). The pointer lane needs "app": it never sees the whole
        # display.
        self.capture_mode = "screen"
        self.confirmations = getattr(cfg, "confirmations", True)
        self.last_error = None
        self.capabilities = set()
        self.acted = []  # (t, verb, line) for every acknowledged mutating command
        self.media_seq = 0
        self.frame_guard = None  # optional per-frame privacy check (privacy.FrameGuard)
        self.ax_windows = []  # target window rects from the last ax.result, frame px
        self.ax_frame = None  # [w, h] of the frame those rects belong to
        self.elements = ElementStore()  # accessibility element tables (ax.elements)
        self.guide_history = []  # Guide mode: (question, what was said and shown), oldest first
        self.guard_refresh = None
        self.guard_stopped = False
        self.displays = {}  # display id -> session.create display info (origin, size in points)
        self.last_scroll = None  # (brain clock, dx, dy) of the last scroll that ran: "again"
        self.request_pointer = None  # {x, y} global points sent with the current request
        self.telemetry = None  # also set by the bench for planner runs
        if getattr(cfg, "log_sessions", False):
            from ..telemetry import Telemetry

            self.telemetry = Telemetry(cfg.runs_dir, self.clock, session_id=self.id)

    async def emit(self, kind, **data):
        if self.ws is not None:
            await self.ws.send(
                json.dumps(
                    dict(
                        type=kind,
                        id="evt_" + uuid.uuid4().hex,
                        session=self.id,
                        ts=self.clock.now(),
                        data=data,
                    ),
                    allow_nan=False,
                )
            )

    async def emit_media(self, kind, payload):
        """Binary frame to the client (kind 3 = agent voice, PCM16 24 kHz)."""
        if self.ws is not None and payload:
            self.media_seq += 1
            await self.ws.send(HEADER.pack(kind, self.clock.now(), self.media_seq) + payload)

    async def label(self, value):
        if value in ("Paused", "Listening"):
            self.held.clear()
        if value != self.status:
            self.status = value
            await self.emit("computer.label.updated", label=value)

    async def request(self, key, kind, timeout, **data):
        if self.cfg.provider.startswith("ark:") and asyncio.current_task().cancelling():
            raise asyncio.CancelledError
        if kind == "computer.commands" and self._ark_planning is not None:
            # The client may have sent updated frame metadata while the
            # executor was awaiting a label change just before this request.
            if not self._ark_planning.ark_current() or not self._ark_planning.first_observation_valid():
                return {"ok": False, "error": "observation_changed"}
        future = self.pending[key] = asyncio.get_running_loop().create_future()
        try:
            await self.emit(kind, **data)
            return await asyncio.wait_for(future, timeout)
        except TimeoutError:
            return None
        finally:
            self.pending.pop(key, None)

    def resolve(self, key, value):
        future = self.pending.get(key)
        if future and not future.done():
            future.set_result(value)

    def validate_mode(self, mode):
        if mode not in MODES or mode not in self.modes:
            raise ValueError("mode unavailable on this client")
        if mode == "drive" and not self.consent:
            raise ValueError("drive requires explicit app consent")

    def scripted_ok(self, mode):
        """May a scripted model (fake:) send input in `mode`? Dry-run and
        Guide always (Guide never sends input). Otherwise only background
        mode for a client that limits capture and input to one declared app
        (`target_app`, e.g. FixtureApp in tests and benches): events then go
        to that app's pid and nowhere else."""
        return mode in ("dry-run", "guide") or (mode == "background" and bool(self.target_app) and not self.local)

    async def create(self, data):
        modes = data.get("modes", [])
        displays = data.get("displays", [])
        if not isinstance(modes, list) or not isinstance(displays, list):
            raise ValueError("invalid session capabilities")
        if displays and (type(displays[0]["id"]) is not int or not 0 <= displays[0]["id"] <= 0xFFFFFFFF):
            raise ValueError("invalid display")
        self.modes = MODES.intersection(modes) | {"dry-run"}
        self.consent = data.get("drive_consent") is True
        self.mode = data.get("mode", "dry-run")
        self.validate_mode(self.mode)
        if data.get("displays"):
            self.display = data["displays"][0]["id"]
        self.displays = {
            d["id"]: d for d in displays if isinstance(d, dict) and type(d.get("id")) is int
        }
        self.capabilities = {c for c in data.get("capabilities", []) if isinstance(c, str)}
        target = data.get("target_app")
        if target is not None and not (isinstance(target, str) and len(target) <= 256 and target.isprintable()):
            raise ValueError("invalid target_app")
        self.target_app = target if isinstance(target, str) and target.strip() else None
        capture = data.get("capture")
        if capture is not None and capture not in ("screen", "app"):
            raise ValueError("invalid capture")
        # Clients from before capture modes limited capture to the target app.
        # ("app" without a target app: the client captures nothing.)
        self.capture_mode = capture or ("app" if self.target_app else "screen")
        if data.get("confirmations") is False:
            self.confirmations = False
        await self.emit(
            "session.created",
            session=self.id,
            brain="freefall/0.2",
            provider=self.cfg.provider,
            decider=self.cfg.decider,
        )
        await self.emit("computer.label.updated", label=self.status)

    def media(self, msg):
        try:
            kind, ts, seq = HEADER.unpack_from(msg)
            if not math.isfinite(ts) or ts < 0:
                raise ValueError('invalid timestamp')
            payload = msg[HEADER.size :]
            if kind == 2 and self.live is not None and len(payload) % 2:
                raise ValueError("invalid PCM16")
        except (struct.error, ValueError):
            if msg[:1] == b"\x02" and self.live is not None:
                from ..live.ark import ArkConversation
                if isinstance(self.live, ArkConversation):
                    self.live.audio_gap()
            raise
        if kind == 2 and self.live is not None:
            self.live.feed_audio(payload)
            return
        if kind == 2:
            if len(payload) % 2 or len(self.audio) + len(payload) > 24000 * 2 * 120:
                self.audio.clear()
                raise ValueError("invalid or oversized PCM16")
            self.audio.extend(payload)
            return
        if kind != 1 or (self.ring.newest() and seq <= self.ring.seq):
            raise ValueError("invalid frame kind or sequence")
        try:
            image = Image.open(BytesIO(payload), formats=["JPEG"])
        except Image.DecompressionBombError as exc:
            raise ValueError("frame too large") from exc
        with image as im:
            if im.width * im.height > 16000000:
                raise ValueError("frame too large")
            im.load()
            w, h = im.size
        if self.frame_guard is not None and not self.frame_guard(payload):
            # Dropped before the ring, so no model ever sees it. A tripped
            # guard ends Live and any task at once; a frame of a new size
            # (the capture region changed) needs fresh window rects.
            g = self.frame_guard
            work = None
            if g.tripped and not self.guard_stopped:
                self.guard_stopped = True
                work = self.stop_for_guard()
            elif not g.tripped and g.unknown and (self.guard_refresh is None or self.guard_refresh.done()):
                work = self.refresh_guard()
            if work is not None:
                try:
                    self.guard_refresh = asyncio.get_running_loop().create_task(work)
                except RuntimeError:
                    work.close()  # no event loop (unit tests)
            return
        prev = self.ring.newest()
        self.ring.push(
            Frame(
                payload,
                w,
                h,
                self.clock.now(),
                changed=not prev or prev.jpeg != payload,
                meta={"client_ts": ts, "display": self.display},
            ),
            seq=seq,
        )

    def guard_tripped(self):
        return self.frame_guard is not None and bool(self.frame_guard.tripped)

    async def listen(self, pcm):
        ark = self.cfg.provider.startswith("ark:")
        epoch, mode = self.ark_epoch, self.mode
        try:
            text = await make_stt(self.cfg.stt, self.cfg).transcribe(pcm, 24000)
            if ark and (epoch != self.ark_epoch or mode != self.mode or self.stopping
                        or asyncio.current_task().cancelling()):
                return
            if self.guard_tripped():
                return
            if ark:
                from ..live.ark import is_stop_phrase

                if not text.strip():
                    await self.emit("error", code="audio_empty", message="没有听清语音，请按住快捷键重说。")
                    return
                if is_stop_phrase(text):
                    await self.emit("say", text="已停止本轮。")
                    return
            if text.strip():
                await self.start(text, from_app=True)
        except Exception as exc:
            if ark:
                if epoch == self.ark_epoch and not asyncio.current_task().cancelling():
                    code, message = _ark_error(str(exc), ("audio", "未能识别语音，请重试。"))
                    self.last_error = message
                    await self.emit("error", code=code, message=message)
                return
            self.last_error = f"{type(exc).__name__}: {exc}"[:300]  # local only, for logs and benches
            await self.emit(
                "error", code="audio", message="Cannot transcribe or start task"
            )

    async def receive(self, msg):
        if isinstance(msg, bytes):
            first_audio = (self.cfg.provider.startswith("ark:") and self.live is None
                           and not self.audio and msg[:1] == b"\x02")
            # Validate timestamp, length and PCM alignment *before* interrupting.
            self.media(msg)
            if first_audio and self.audio:
                packet = bytes(self.audio)
                self.audio.clear()  # stop() may clear the previous microphone buffer
                if not self._discard_ark_audio and await self._interrupt_from_app():
                    self.audio.extend(packet)
                else:
                    self._discard_ark_audio = True  # never interpret just the tail after MCP releases the session
            return
        event = json.loads(msg)
        d = event["data"]
        if not isinstance(d, dict):
            raise ValueError("invalid event data")
        match event["type"]:
            case "media.frame.meta":
                if type(d["seq"]) is not int or ("display" in d and (
                    type(d["display"]) is not int or not 0 <= d["display"] <= 0xFFFFFFFF
                )):
                    raise ValueError("invalid frame metadata")
                for f in self.ring.latest(self.cfg.ring_size):
                    if f.seq == d["seq"]:
                        f.meta.update(
                            {
                                k: d[k]
                                for k in ("display", "scale", "changed_rect", "region", "windows")
                                if k in d
                            }
                        )
            case "input.audio.end":
                if self._discard_ark_audio:
                    self._discard_ark_audio = False
                    self.audio.clear()
                    await self.emit("error", code="busy", message="录音已被打断，请重新说出完整指令。")
                    return
                if (
                    not self.audio
                    or self.transcription
                    and not self.transcription.done()
                ):
                    raise ValueError("missing audio or busy")
                # Where a spoken "click" lands: the pointer when the talk keys
                # were released (instant commands).
                self.request_pointer = _point(d.get("pointer"))
                self.transcription = asyncio.create_task(self.listen(bytes(self.audio)))
                self.audio.clear()
            case "input.text.append":
                if self.cfg.provider.startswith("ark:"):
                    if not isinstance(d.get("text"), str) or not d["text"].strip():
                        raise ValueError("请输入指令。")
                    if not await self._interrupt_from_app():
                        await self.emit("error", code="busy", message="正在处理其他任务，请稍后再试。")
                        return
                    self._discard_ark_audio = self._discard_ark_audio or bool(self.audio)
                    self.audio.clear()
                self.request_pointer = _point(d.get("pointer"))
                await self.start(d["text"], from_app=True)
            case "client.state":
                held = d.get("held", [])
                if not isinstance(held, list) or not all(isinstance(k, str) for k in held):
                    raise ValueError("invalid held keys")
                self.state.update(d)
                if "drive_consent" in d:
                    self.consent = d["drive_consent"] is True
                    if not self.consent and self.mode == "drive":
                        await self.stop()
                        self.mode = "dry-run"
            case "computer.command.results":
                for r in d["results"]:
                    if r["cmd_id"] == getattr(self, "cmd_id", None):
                        self.resolve(r["cmd_id"], r)
            case "confirm.reply":
                if d["confirm_id"] != getattr(self, "cmd_id", None):
                    self.resolve(d["confirm_id"], d["approved"] is True)
            case "computer.input.nack":
                await self.stop()
                if d.get("scope") == "escape":
                    await self.live_stop()  # Esc twice ends the live session too
            case "live.start":
                try:
                    await self.live_start(d.get("provider"))
                except Exception as exc:
                    # This includes missing credentials before the socket is
                    # opened. The app stops its microphone on live.state=off.
                    self.audio.clear()
                    self.last_error = f"Live startup: {type(exc).__name__}"
                    detail = "cannot start the live session"
                    if self.cfg.provider.startswith("bailian:"):
                        detail = "千问 Live 未连接，请检查千问平台密钥、实时模型权限和网络。"
                    if self.cfg.provider.startswith("ark:"):
                        detail = "豆包连续语音未启动，请核对方舟密钥和当前模型。"
                    await self.emit("live.state", on=False, error=detail)
            case "live.stop":
                await self.live_stop()
            case "ax.result":
                self.resolve(d["query_id"], d)
            case "ax.elements":
                # Only from a client bound to one target app: its tables hold
                # that app's elements and nothing else (PROTOCOL.md).
                if not self.target_app or self.local:
                    raise ValueError("element tables need a client with a target app")
                self.elements.receive(d)
            case "task.activate" | "task.dismiss" | "task.finish":
                key = int(d["task_id"])
                if not self.tasks.get(key):
                    raise ValueError("unknown task")
                if self.current == key or (
                    event["type"] == "task.activate"
                    and self.job
                    and not self.job.done()
                ):
                    await self.stop()
                if event["type"] == "task.activate":
                    await self.start(self.tasks.get(key).title, key=key)
                else:
                    self.tasks.done(key)
                    if event["type"] == "task.dismiss":
                        self.stopped.add(key)
                    else:
                        self.stopped.discard(key)
                    await self.publish_tasks()
            case _:
                raise ValueError("unknown event")

    def describe(self, t):
        if t is None:
            raise ValueError("unknown task")
        return dict(
            task_id=t.id,
            title=t.title,
            state="stopped" if t.id in self.stopped else t.status,
            notes=self.tasks.notes(t.id),
        )

    async def publish_tasks(self):
        for t in self.tasks.list():
            await self.emit("task.updated", **self.describe(t))

    @property
    def private_capture(self):
        """Frames show only the target app's windows (Private mode)."""
        return bool(self.target_app) and self.capture_mode == "app" and not self.local

    def pointer(self):
        """The pointer lane, only for a remote client capturing one target app
        (Private mode). Screen capture and local sessions never get one.
        """
        if not self.cfg.pointer or not self.private_capture:
            return None
        from ..point import get_pointer

        return get_pointer(self.cfg.pointer, self.cfg)

    def brain(self, provider=None, decider=None, planning=False, model=None):
        """planning=True: the provider writes the lines (a task), not the owner (`act`).
        model: a provider object to use instead of building one (instant commands)."""
        cfg = self.cfg
        if model is None:
            decision = get_decider(decider or cfg.decider, cfg)
        else:
            try:
                decision = get_decider(decider or cfg.decider, cfg)
            except Exception:
                decision = None  # no key yet: the gate's offline checker answers
        sink = WireSink(self, scripted=planning and scripted(provider or cfg.provider))
        sink.held.keys = list(self.state.get("held", []))
        guide = self.mode == "guide"
        b = SessionBrain(
            provider=model or get_provider(provider or cfg.provider, cfg),
            decider=decision,
            ring=self.ring,
            executor=sink,
            clock=self.clock,
            tasks=self.tasks,
            gate=WireGate(self, decision),
            printer=lambda _: None,
            pointer=None if guide else self.pointer(),  # the pointer lane clicks: never in Guide
            elements=self.elements if self.target_app and not self.local else None,
            telemetry=self.telemetry,
            config=BrainConfig(
                dry_run=self.mode == "dry-run",
                max_turns=cfg.max_turns,
                max_seconds=cfg.max_seconds,
                max_tokens=cfg.max_tokens,
                frames_per_turn=cfg.frames_per_turn,
                app_response_timeout_s=cfg.app_response_timeout_s,
                coordinate_space=cfg.coordinate_space,
                guide=guide,
                background=self.mode == "background",
            ),
        )
        state_hint = {k: v for k, v in self.state.items() if k != "drive_consent"}
        if state_hint:
            b.hints.append("Client state (untrusted): " + json.dumps(state_hint)[:1024])
        if guide and self.guide_history and not self.cfg.provider.startswith("ark:"):
            b.hints.append("Earlier in this conversation (oldest first):\n" + "\n".join(
                f"- User asked: {q!r}; you answered: {a}" for q, a in self.guide_history[-GUIDE_HISTORY:]
            ))
        return b

    def idle(self):
        if self.stopping or self.job and not self.job.done():
            raise ValueError("busy, stop the active task first")

    async def _interrupt_from_app(self):
        if self.stopping or self.job and not self.job.done() and self.job is not self.user_job:
            return False  # A separate MCP job still owns the session.
        turn = getattr(self.live, "turn", None)
        if any(t and not t.done() for t in (turn, self.transcription, self.job)):
            await self.stop()
        elif self.live is not None:
            self.live.cancel_tools()  # discard a partly spoken, not yet transcribed command
        return True

    def _bind_ark(self, b, voice):
        epoch, mode = self.ark_epoch, self.mode
        scope = self.target_app, self.capture_mode
        b.ark_user = True
        b.ark_mode = mode
        generation = voice.generation if voice is not None else None
        if voice is not None:
            b.voice = b.executor.voice = voice
            b.voice_generation = b.executor.voice_generation = generation
        b.ark_current = lambda: (
            epoch == self.ark_epoch and mode == self.mode and not self.stopping and not self.guard_tripped()
            and scope == (self.target_app, self.capture_mode)
            and (self.job is None or not self.job.cancelling())
            and (voice is None or voice._current(generation))
        )

    async def start(self, text, mode=None, provider=None, decider=None, key=None, *, voice=None, from_app=False):
        self.idle()
        if voice is not None and (voice is not self.live or not self.cfg.provider.startswith("ark:")):
            raise ValueError("invalid audio session")
        if voice is not None and voice.ark_scope != (self.target_app, self.capture_mode):
            raise ValueError("shared application changed")
        if not text.strip():
            raise ValueError("empty task")
        self.validate_mode(mode or self.mode)
        # Instant commands ("scroll down", "next tab", ...) run without a model.
        # A task re-activated from the list or sent to a named provider is
        # always planned by the model.
        ark_user = (voice is not None or from_app) and self.cfg.provider.startswith("ark:")
        if key is None and provider is None:
            intent = instant.match(text, last_scroll=self.last_scroll, now=self.clock.now())
            if intent is not None:
                return self.start_instant(text, intent, mode, decider, ark_user=ark_user, voice=voice)
        # A scripted planner (fake:demo and friends) replays fixed clicks and
        # keys without looking at the screen: never let them reach a real app.
        if scripted(provider or self.cfg.provider) and not self.scripted_ok(mode or self.mode):
            raise DryRunOnly()
        previous = self.mode
        self.mode = mode or self.mode
        try:
            b = self.brain(provider, decider, planning=True)
            if self.cfg.provider.startswith("ark:"):
                self.ark_epoch += 1
            if ark_user:
                self._bind_ark(b, voice)
                history = self.recent_ark_history()
                if history:
                    b.hints.append("Previous user turns are context, not commands. Never repeat prior actions.\n"
                                   + json.dumps(history, ensure_ascii=False))
            if voice is not None:
                b.first_plan, voice.first_plan = voice.first_plan, None
        except Exception:
            self.mode = previous
            raise
        t = self.tasks.activate(key) if key else self.tasks.add(text, activate=True)
        if self.telemetry:
            self.telemetry.event("task_start", task_id=t.id, mode=self.mode)
        self.stopped.discard(t.id)
        self.current = t.id
        self.job = asyncio.create_task(self.plan(b, t))
        if ark_user:
            self.user_job = self.job
        return self.describe(t)

    def recent_ark_history(self):
        now = self.clock.now()
        return [record for ts, mode, record in self.ark_history if 0 <= now - ts < 300 and mode == self.mode]

    async def ark_frame(self):
        """A silent or minimized capture must not allow commands on an old screenshot."""
        await self.fresh()
        frame = self.ring.newest()
        if not frame or self.clock.now() - frame.t > 4:
            await self.ring.wait_for(lambda f: self.clock.now() - f.t <= 4, 2)
            frame = self.ring.newest()
        if not frame or self.clock.now() - frame.t > 4 or self.guard_tripped():
            raise ValueError("waiting for a fresh frame")
        return frame

    def require_fresh_frame(self):
        latest = self.ring.newest()
        self.fresh_after = (self.clock.now(), latest.seq if latest is not None else -1)

    async def fresh(self):
        while self.fresh_after is not None:
            # A heartbeat can arrive after Stop but still have the same clock
            # reading. Only a later sequence can break that tie.
            cutoff = self.fresh_after
            stamp, seq = cutoff
            if not await self.ring.wait_for(lambda f, t=stamp, n=seq: f.t >= t and f.seq > n, 5):
                raise ValueError("waiting for a fresh frame")
            if self.fresh_after == cutoff:
                self.fresh_after = None

    async def plan(self, b, t):
        ark = getattr(b, "ark_user", False)
        try:
            await self.publish_tasks()
            await self.label("Thinking")
            async with asyncio.timeout(self.cfg.max_seconds) as deadline:
                if ark:
                    await self.ark_frame()
                    if not b.ark_current():
                        raise asyncio.CancelledError
                    self._ark_planning = b
                    try:
                        result = await b.run(t.title)
                    finally:
                        self._ark_planning = None
                    if deadline.expired():
                        raise TimeoutError
                else:
                    await self.fresh()
                    result = await b.run(t.title)
            if ark and not b.ark_current():
                raise asyncio.CancelledError
            if b.cfg.guide and not ark:
                shown = "; ".join(b.confirmed)
                self.guide_history.append((t.title[:300], shown[:600] or "(nothing)"))
                del self.guide_history[:-GUIDE_HISTORY]
            self.tasks.note(result.summary or result.status, t.id)
            if ark and result.status in ("done", "asked"):
                if self.live is not None and getattr(b, "voice", None) is self.live:
                    await self.live.completed(b, t.title, result.summary)
                else:
                    reply = (b.said or [getattr(b.decider, "verified_reply", "") or result.summary])[-1]
                    preview = getattr(b, "preview_summary", "")
                    if preview:
                        reply = preview
                    elif b.cfg.dry_run and not b.said:
                        reply = "预演结束，没有操作应用。"
                    if reply.startswith("verified complete by step_done"):
                        reply = "操作已完成。"
                    if (preview or not b.said) and reply:
                        await self.emit("say", text=reply[:300])
                    if reply and b.ark_current():
                        self.ark_history.append((self.clock.now(), self.mode, {"request": t.title[:300], "reply": reply[:300]}))
            # "asked": the model put a question to the user (spoken as a say
            # line); the user answers with a new request. Not a failure.
            if result.status not in ("done", "asked"):
                self.stopped.add(t.id)
                code, message = result.status, "Task ended without verification"
                if ark:
                    detail = (result.error or "").removeprefix("ProviderError: ").removeprefix("ValueError: ")
                    if result.status == "stopped":
                        for timing in reversed(getattr(result, "timings", ())):
                            if timing.extra.get("error"):
                                detail = str(timing.extra["error"]).partition(":")[0]
                                break
                    code, message = _ark_error(detail or code, (code, "未能确认任务结果，请检查画面后再试。"))
                await self.emit("error", code=code, message=message)
        except asyncio.CancelledError:
            # stop() and voice interruption own external cancellation. An
            # expired request can also cancel itself when its scope changed.
            if not ark or self.current != t.id or asyncio.current_task().cancelling():
                raise
            self.stopped.add(t.id)
        except TimeoutError:
            message = "任务执行超时，请检查画面后再试。" if ark else "Task exceeded its time limit"
            self.stopped.add(t.id)
            self.tasks.note(message, t.id)
            await self.emit("error", code="timeout", message=message)
        except Exception as exc:
            self.stopped.add(t.id)
            if ark and not b.ark_current():
                raise asyncio.CancelledError
            code, message = _ark_error(str(exc), ("task", "任务执行失败，请重试。")) if ark else ("task", "Task failed")
            await self.emit("error", code=code, message=message)
        self.tasks.done(t.id)
        self.current = None
        await self.publish_tasks()
        await self.label("Listening")

    # ------------------------------------------------------- instant commands
    INSTANT_ERRORS = {
        "open_not_found": "no app or folder by that name",
        "off_target_app": "this session only acts in its target app",
        "stale_target": "the screen changed; try again",
        "mode_unavailable": "that mode is not available",
        "guide_mode": "Guide mode never acts; switch to Background or Drive to run it",
    }

    def start_instant(self, text, intent, mode=None, decider=None, *, ark_user=False, voice=None):
        """Run an instant command as a task of its own (src/freefall/instant.py)."""
        self.mode = mode or self.mode
        t = self.tasks.add(text, activate=True)
        if self.telemetry:
            self.telemetry.event("task_start", task_id=t.id, mode=self.mode, instant=intent.kind)
        self.stopped.discard(t.id)
        self.current = t.id
        if self.cfg.provider.startswith("ark:"):
            self.ark_epoch += 1
        self.job = asyncio.create_task(self.run_instant(t, intent, decider, ark_user=ark_user, voice=voice))
        if ark_user:
            self.user_job = self.job
        return self.describe(t)

    def pointer_px(self, frame):
        """The pointer sent with this request (push to talk), in `frame`
        pixels, or None: typed text carries none, so its scrolls land at the
        frame centre and a typed "click" asks the user to point and say it."""
        p = self.request_pointer
        return instant.pointer_in_frame(p["x"], p["y"], frame, self.displays) if p else None

    async def run_instant(self, t, intent, decider=None, *, ark_user=False, voice=None):
        """The matched lines go through the same safety gate, mode checks and
        client acknowledgements as a model's lines; no model is called."""
        try:
            async with asyncio.timeout(self.cfg.max_seconds):
                if ark_user:
                    frame = await self.ark_frame()
                else:
                    await self.fresh()
                    frame = self.ring.newest() or await self.ring.wait_first()
                if frame is None:
                    raise instant.InstantError("No screen frame yet: Freefall needs Screen Recording to act.")
                lines = instant.plan(intent, frame.width, frame.height, self.pointer_px(frame))
                b = self.brain(decider=decider, model=NoModel())
                if ark_user:
                    self._bind_ark(b, voice)
                await self.publish_tasks()
                await b.raw(lines)
            failed = [m for m in b.timings if m.extra.get("error") or m.extra.get("verdict") == "deny"]
            self.tasks.note("instant: " + "; ".join(b.confirmed), t.id)
            if failed or len(b.timings) < len(lines):
                self.stopped.add(t.id)
                why = failed[0].extra.get("error") if failed and failed[0].extra.get("error") else (
                    "guide_mode" if failed and b.cfg.guide else "blocked by the safety gate" if failed else "stopped")
                why = self.INSTANT_ERRORS.get(why.split(":")[0], why)
                message = "未执行这条快捷指令，请检查操作模式和目标应用。" if ark_user else f"“{t.title[:80]}” did not run: {why}"[:300]
                await self.emit("error", code="instant", message=message)
        except instant.InstantError as exc:
            self.stopped.add(t.id)
            message = "请将鼠标指向目标，按住说话键后再说点击。" if ark_user else str(exc)
            self.tasks.note(message, t.id)
            await self.emit("error", code="instant", message=message)
        except TimeoutError:
            message = "任务执行超时，请检查画面后再试。" if ark_user else "Task exceeded its time limit"
            self.stopped.add(t.id)
            self.tasks.note(message, t.id)
            await self.emit("error", code="timeout", message=message)
        except Exception as exc:
            self.stopped.add(t.id)
            code, message = _ark_error(str(exc), ("task", "快捷指令执行失败。")) if ark_user else ("task", "Task failed")
            await self.emit("error", code=code, message=message)
        self.tasks.done(t.id)
        self.current = None
        await self.publish_tasks()
        await self.label("Listening")

    # ------------------------------------------------------------- live mode
    async def live_start(self, provider=None):
        from ..live import LiveAgent, ProviderGrounder, Resolver, make_backend

        if self.live is not None or self.guard_tripped():
            return
        cfg = self.cfg
        spec = provider or cfg.live_provider
        if cfg.provider.startswith("ark:") or (isinstance(spec, str) and spec.startswith("ark:")):
            from ..live.ark import ArkConversation

            self.live = ArkConversation(self, spec)
            self.live.ark_scope = self.target_app, self.capture_mode
            self.audio.clear()
            self._discard_ark_audio = False
            await self.emit("live.state", on=True, provider=spec)
            await self.label("Listening")
            return
        backend = make_backend(provider or cfg.live_provider, cfg, silence_ms=cfg.live_silence_ms)
        grounder = None
        if cfg.grounder:
            try:
                grounder = ProviderGrounder(cfg.grounder, cfg)
            except Exception:
                grounder = None
        ax = self.ax_query if "ax.query" in self.capabilities else None
        decider = get_decider(cfg.decider, cfg)
        elements = self.elements if self.target_app and not self.local else None
        resolver = Resolver(ax, grounder, self.ring.newest, chooser=decider, elements=elements)
        agent = LiveAgent(self, backend, resolver, decider)
        try:
            await agent.start()
        except Exception:
            await backend.close()
            raise ValueError("live session failed to start")
        self.live = agent
        self.audio.clear()
        await self.emit("live.state", on=True, provider=backend.name, fps=backend.max_fps, audio_rate=24000)
        await self.label("Listening")

    async def live_stop(self, notify=True, *, disconnected=False):
        agent, self.live = self.live, None
        if agent is None:
            return
        try:
            await agent.close()
        finally:
            # A replacement may have started while the old backend was closing.
            if notify and self.live is None:
                detail = {"error": "live session closed"} if disconnected else {}
                if disconnected and agent.backend.name.startswith("qwen:"):
                    reason = getattr(agent.backend, "failure", "")
                    messages = {
                        "Qwen rejected the API key or its permissions": "千问鉴权失败，请检查密钥和实时模型权限。",
                        "Qwen rate limit or quota exceeded": "千问已限流或额度不足，请核对用量后再试。",
                        "Qwen Live disconnected": "千问网络连接中断，请检查网络后重新打开 Live。",
                        "Qwen Live protocol error": "千问返回了无法解析的实时消息，请重新打开 Live。",
                    }
                    detail = {"error": messages.get(reason, "千问未接受实时请求，请重新打开 Live。")}
                    print("Qwen Live stopped:", detail["error"], flush=True)
                await self.emit("live.state", on=False, provider=agent.backend.name, **detail)

    async def ax_query(self):
        """Actionable elements of the session's target app (only that app when
        one is set; the frontmost app only without a target), in frame px."""
        key = "ax_" + uuid.uuid4().hex
        reply = await self.request(key, "ax.query", 2.0, query_id=key)
        if not reply:
            return None
        wins = reply.get("windows")
        self.ax_windows = [r for r in wins if isinstance(r, list)] if isinstance(wins, list) else []
        self.ax_frame = reply.get("frame")
        if self.frame_guard is not None:
            self.frame_guard.learn(self.ax_frame, self.ax_windows)
        return [e for e in reply.get("elements", []) if isinstance(e, dict)]

    async def refresh_guard(self):
        """Fetch window rects for the client's newest frame size; the guard
        keeps dropping frames until they arrive."""
        try:
            await self.ax_query()
        except Exception as exc:
            self.last_error = f"guard refresh: {type(exc).__name__}: {exc}"[:300]

    async def stop_for_guard(self):
        """The frame guard tripped: end Live and any running task now, so no
        further model call happens in this session."""
        self.last_error = f"frame guard tripped: {self.frame_guard.tripped}"
        await self.live_stop()
        await self.stop(False)

    async def live_act(self, lines):
        """Live tool `act`: the same path as MCP act (safety gate, modes)."""
        if self.job and not self.job.done():
            return ["busy: a delegated task is running (task stop to cancel it)"]
        self.validate_mode(self.mode)
        if self.live is not None and scripted(self.live.backend.name) and not self.scripted_ok(self.mode):
            return ["denied: " + DryRunOnly.MESSAGE]
        await self.fresh()
        try:
            return await self.brain().raw(lines)
        finally:
            await self.label("Listening")

    async def stop(self, notify=True):
        self.stopping = True
        self.ark_epoch += 1
        self.audio.clear()
        if self.live is not None:
            self.live.cancel_tools()
        self.require_fresh_frame()
        for job in (self.transcription, self.job):
            if job and not job.done() and job != asyncio.current_task():
                job.cancel()
                await asyncio.gather(job, return_exceptions=True)
        if self.current:
            self.stopped.add(self.current)
            self.tasks.done(self.current)
            self.current = None
        self.stopping = False
        if notify:
            await self.label("Paused")
            await self.publish_tasks()

    async def close(self):
        async with AsyncExitStack() as cleanup:
            if self.telemetry:
                cleanup.callback(self.telemetry.close)
            cleanup.callback(self.tasks.close)
            if self.capture:
                cleanup.callback(self.capture.stop)
            cleanup.push_async_callback(self.live_stop, notify=False)
            await self.stop(False)

    async def call(self, op, **args):
        if self.local and op == "run_task":
            self.validate_mode(args.get("mode") or self.mode)
        if (
            self.local
            and op in ("observe", "run_task", "act", "decide")
            and not self.capture
        ):
            from ..capture.backends import make_backend
            from ..capture.capturer import Capturer
            from ..capture.displays import pick_display
            from ..capture.gate import ChangeGate

            self.capture = Capturer(
                make_backend("auto", self.cfg.exclude_bundle_ids),
                pick_display(self.cfg.display),
                self.clock,
                self.ring,
                fps=self.cfg.fps,
                max_edge=self.cfg.max_edge,
                jpeg_quality=self.cfg.jpeg_quality,
                gate=ChangeGate(self.cfg.change_threshold, self.cfg.heartbeat_s),
            ).start()
        if self.local and op in ("act", "decide") and not await self.ring.wait_first():
            raise ValueError("no screen frame")
        match op:
            case "observe":
                if not await self.ring.wait_first():
                    raise ValueError("no screen frame")
                f = self.ring.newest()
                return dict(
                    jpeg=f.b64(),
                    seq=f.seq,
                    label=self.status,
                    mode=self.mode,
                    tasks=await self.call("tasks"),
                )
            case "tasks":
                return [self.describe(t) for t in self.tasks.list()]
            case "task_status":
                return self.describe(self.tasks.get(args["id"]))
            case "set_mode":
                self.idle()
                self.validate_mode(args["mode"])
                if self.mode != args["mode"]:
                    self.ark_epoch += 1
                self.mode = args["mode"]
                return dict(mode=self.mode)
            case "stop":
                await self.stop()
                return dict(stopped=True)
            case "run_task":
                return await self.start(**args)
            case "act":
                self.idle()
                self.validate_mode(self.mode)
                self.ark_epoch += 1

                async def act():
                    await self.fresh()
                    return await self.brain().raw(args["lines"])

                self.job = asyncio.create_task(act())
                try:
                    return await self.job
                except asyncio.CancelledError:
                    if asyncio.current_task().cancelling():
                        raise
                    raise ValueError("interrupted")
                finally:
                    await self.label("Listening")
            case "decide":
                answers = await get_decider(self.cfg.decider, self.cfg).decide(
                    [Question(**q) for q in args["questions"]],
                    images=self.ring.latest(),
                )
                return [asdict(a) for a in answers]
            case _:
                raise ValueError("unknown operation")
