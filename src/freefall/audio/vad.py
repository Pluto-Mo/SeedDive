"""Energy VAD with adaptive noise floor and hangover. Pure Python."""
from __future__ import annotations

import array
import math
from dataclasses import dataclass, field


def rms_dbfs(pcm: bytes) -> float:
    s = array.array("h")
    s.frombytes(pcm[: len(pcm) // 2 * 2])
    if not s:
        return -120.0
    acc = sum(x * x for x in s) / len(s)
    if acc <= 0:
        return -120.0
    return 20 * math.log10(math.sqrt(acc) / 32768.0)


@dataclass
class VADEvent:
    kind: str  # start | speech | end
    pcm: bytes = b""  # whole utterance so far (speech) or final (end)
    t: float = 0.0  # seconds since stream start


@dataclass
class EnergyVAD:
    rate: int = 16000
    margin_db: float = 12.0  # above the noise floor
    min_db: float = -45.0  # absolute floor for speech
    start_ms: int = 90  # speech needed to open
    hangover_ms: int = 500  # silence needed to close
    max_utterance_s: float = 20.0
    noise_db: float = -60.0
    _voiced_samples: int = 0
    _silent_samples: int = 0
    _active: bool = False
    _buf: bytearray = field(default_factory=bytearray)
    _pre: list[bytes] = field(default_factory=list)
    _total_samples: int = 0

    @property
    def _t(self) -> float:
        return self._total_samples / self.rate

    @property
    def paused(self) -> bool:
        """A complete pause, even when a length cutoff closed the last utterance."""
        return self._silent_samples * 1000 >= self.hangover_ms * self.rate

    def _speech_level(self) -> float:
        db = max(self.min_db, self.noise_db + self.margin_db)
        return 32768 * 10 ** (db / 20)

    def _pause_level(self, samples: memoryview, *, discarding: bool) -> float:
        """Distinguish short speech from peaks in otherwise steady room tone."""
        level = self._speech_level()
        # Use the entire block, including the fraction before a pause boundary.
        # Compare at least two parts to keep a soft, rising syllable audible.
        span = max(1, self.rate // 100)
        size = len(samples)
        if size < max(2, span):
            return level
        count = max(2, size // span)
        parts = (samples[i * size // count:(i + 1) * size // count] for i in range(count))
        powers = [sum(v * v for v in part) / len(part) for part in parts]
        low, high = min(powers), max(powers)
        mean = sum(powers) / count
        if (discarding or self._active) and mean < level * level:
            # feed() learns only while idle. Follow a rising floor gradually, but drop
            # it immediately if the fan stops, including on digital silence.
            current = max(self.noise_db, self.min_db - self.margin_db)
            db = 10 * math.log10(max(1, mean) / 32768**2)
            quietest = 10 * math.log10(max(1, low) / 32768**2)
            self.noise_db = min(quietest, 0.95 * current + 0.05 * db)
            level = self._speech_level()
        # Only use a local floor if the parts stay within 6 dB of one another.
        if high <= 4 * low and mean < level * level:
            return max(level, math.sqrt(low) * 10 ** (self.margin_db / 20))
        if powers[-1] < powers[0] and high > 4 * level * level:
            # A loud tail and a quiet fan can share one block. Keep the speech
            # peak above the threshold and count the trailing room tone.
            # A digitally silent suffix needs no higher room threshold.
            if any(samples[-max(1, self.rate // 1000):]):
                return min(math.sqrt(high) * 0.75, level * 4)
        return level

    def pause_remaining(
        self, pcm: bytes | None, remaining: int, *, discarding: bool = False, following: bytes | None = None,
    ) -> int | None:
        """Count a pause independently of the short transcription pre-roll.

        Use 1 ms energy windows to detect a quiet onset mixed with silence.
        Within the last voiced window, count trailing quiet samples so the
        next sentence can start exactly at the pause boundary. Return None
        if more audio is needed to distinguish an onset from a spike.
        """
        pause = (self.hangover_ms * self.rate + 999) // 1000
        if pcm is None:  # Missing audio breaks any preceding run of silence.
            return pause
        samples = memoryview(pcm).cast("h")
        gate = self._speech_level()
        width = max(1, self.rate // 1000)
        # An onset on the last sample of the pause needs confirmation. Wait
        # without advancing either clock and ignore isolated or recurring spikes.
        if following is not None and samples and remaining == len(samples) and abs(samples[-1]) > gate:
            span = width * 10
            previous = samples[-span - width:-width]
            peak = abs(samples[-1])
            if all(abs(v) < peak for v in previous):
                edge = memoryview(pcm[-2:] + following).cast("h")[:span]
                if len(edge) < span:
                    return None
                if (sum(v * v for v in edge[:width]) > width * gate * gate
                        and sum(v * v for v in edge) > span * gate * gate):
                    return pause
        level = self._pause_level(samples, discarding=discarding)
        # Position just past the last voiced sample, relative to this block.
        # Negative positions carry a quiet suffix over from the previous block.
        last = remaining - pause
        for end in range(len(samples), 0, -width):
            start = max(0, end - width)
            if sum(v * v for v in samples[start:end]) > (end - start) * level * level:
                # Keep a fading syllable through its last nonzero sample
                # unless the room estimate identified an elevated floor.
                trim = level if level > gate else 0
                while end > start and abs(samples[end - 1]) <= trim:
                    end -= 1
                last = end
                break
        # A weak tail can cross zero or a block boundary and continue into
        # the next millisecond without raising its average above the gate.
        for i in range(max(0, last), min(len(samples), last + width)):
            if abs(samples[i]) > level and (i == last or i > 0 and abs(samples[i - 1]) > level):
                last = i + 1
        return max(0, pause + last - len(samples))

    def feed(self, pcm: bytes, *, partials: bool = True, pause_complete: bool | None = None) -> list[VADEvent]:
        # Count PCM16 samples so fractional milliseconds survive across chunks.
        samples = len(pcm) // 2
        self._total_samples += samples
        db = rms_dbfs(pcm)
        voiced = db > max(self.min_db, self.noise_db + self.margin_db)
        self._silent_samples = 0 if voiced else self._silent_samples + samples
        if not voiced and not self._active:
            self.noise_db = 0.95 * self.noise_db + 0.05 * db
        out: list[VADEvent] = []
        if not self._active:
            self._pre = (self._pre + [pcm])[-10:]
            self._voiced_samples = self._voiced_samples + samples if voiced else 0
            if self._voiced_samples * 1000 >= self.start_ms * self.rate:
                self._active = True
                self._silent_samples = 0
                self._buf = bytearray(b"".join(self._pre))
                out.append(VADEvent("start", t=self._t))
            return out
        self._buf.extend(pcm)
        if partials:
            out.append(VADEvent("speech", bytes(self._buf), self._t))
        # Ark also counts the quiet samples inside a mixed speech block.
        paused = self.paused if pause_complete is None else pause_complete
        if paused or len(self._buf) / 2 / self.rate >= self.max_utterance_s:
            out.append(VADEvent("end", bytes(self._buf), self._t))
            self.clear_utterance()
        return out

    def clear_utterance(self) -> None:
        self._active = False
        self._voiced_samples = 0
        self._buf = bytearray()
        self._pre = []

    def flush(self) -> list[VADEvent]:
        if self._active and self._buf:
            self._active = False
            pcm, self._buf = bytes(self._buf), bytearray()
            return [VADEvent("end", pcm, self._t)]
        return []
