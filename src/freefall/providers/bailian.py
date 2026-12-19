"""Qwen3-VL on a Beijing Model Studio workspace or the Qianwen AI platform."""

from __future__ import annotations

import re
from typing import AsyncIterator, Sequence

import httpx

from ..commands import NORM1000
from ..config import Config
from ..decide.structured import _PROMPT as DECISION_PROMPT
from .base import Frame, Message, ProviderError, ToolSpec
from .openai_compatible import OpenAICompatibleProvider


class BailianProvider(OpenAICompatibleProvider):
    vendor = "bailian"

    def __init__(self, model: str, config: Config):
        super().__init__(model, config.api_key(self.vendor), config.base_url(self.vendor))
        # Qwen3-VL grounds UI elements on a normalized 0..999 grid.
        self.coordinate_space = NORM1000

    def payload(self, messages: list[Message], images: Sequence[Frame], max_tokens: int) -> dict:
        data = super().payload(messages, images, max_tokens)
        data["enable_thinking"] = False
        # Only the structured decider asks for JSON. Planner output must
        # remain line commands, even if the user asks about a JSON file.
        if any(m.role == "system" and m.content == DECISION_PROMPT for m in messages):
            data["response_format"] = {"type": "json_object"}
        return data

    async def stream(
        self,
        messages: list[Message],
        *,
        images: Sequence[Frame] = (),
        tools: Sequence[ToolSpec] = (),
        max_tokens: int = 800,
    ) -> AsyncIterator[str]:
        if not self._key:
            raise ProviderError("no Qwen API key (set DASHSCOPE_API_KEY)")
        try:
            async for chunk in super().stream(messages, images=images, tools=tools, max_tokens=max_tokens):
                yield chunk
        except ProviderError as exc:
            # Avoid logging the workspace, echoed prompt or screenshot.
            status = re.match(r"HTTP [0-9]{3}\b", str(exc))
            raise ProviderError(f"Bailian {status.group()}" if status else "Bailian rejected the request") from None
        except httpx.HTTPError as exc:
            raise ProviderError(f"Bailian request failed ({type(exc).__name__})") from None
        if self.timing.first_token_at is None:
            raise ProviderError("Bailian returned no answer")


def create(model: str, config: Config) -> BailianProvider:
    return BailianProvider(model, config)
