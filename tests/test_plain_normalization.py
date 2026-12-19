"""Ordinary text takes the same checks without unnecessary shell decoding."""

from freefall.safety import gate


def test_plain_input_is_not_decoded_but_still_checked(monkeypatch):
    def unexpected(*args):
        raise AssertionError("no quoted or escaped shell text to read")

    monkeypatch.setattr(gate, "ansi_c_strings", unexpected)
    monkeypatch.setattr(gate, "ansi_c_strings_v1", unexpected)
    for text in ("", "Send the meeting notes", "普通文本 ✨\n", "word" * 500):
        assert gate.normalize_for_deny(text) == text
    # A plain command must still reach the existing deny rule.
    assert gate.DENY_TEXT.search(gate.normalize_for_deny("sudo ls"))


def test_special_tokens_keep_the_original_decoding():
    assert gate.normalize_for_deny("'notes'") == "notes"
    assert gate.normalize_for_deny('"notes"') == "notes"
    assert gate.normalize_for_deny("hello$IFS" + "world") == "hello world"
    assert gate.normalize_for_deny(r"note\s") == "notes"
