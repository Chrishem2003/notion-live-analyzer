"""Guard the Render blueprint against unsafe ephemeral API ledger defaults."""
import re
from pathlib import Path


def _api_service_block(blueprint: str) -> str:
    """Return only the API service block, not settings from other services."""
    service_blocks = re.split(r"(?m)^  - type: ", blueprint)[1:]
    matches = [
        block
        for block in service_blocks
        if re.search(r"(?m)^    name: notion-live-analyzer-api$", block)
    ]
    assert len(matches) == 1, "expected exactly one notion-live-analyzer-api service"
    return matches[0]


def _api_env_value(api_service: str, key: str) -> str:
    match = re.search(
        rf"(?m)^      - key: {re.escape(key)}\n        value: ([^\n]+)$",
        api_service,
    )
    assert match is not None, f"missing explicit value for {key}"
    return match.group(1).strip().strip('"')


def test_render_api_ledger_defaults_require_persistent_storage():
    root = Path(__file__).resolve().parents[1]
    blueprint = (root / "render.yaml").read_text(encoding="utf-8")
    api_service = _api_service_block(blueprint)

    assert _api_env_value(api_service, "RESEARCH_RUN_IDEMPOTENCY_DB") == (
        "/var/data/research_run_idempotency.sqlite3"
    )
    assert _api_env_value(api_service, "RESEARCH_RUN_ALLOW_EPHEMERAL_LEDGER") == "false"
    assert "/tmp/research_run_idempotency.sqlite3" not in api_service


def test_render_blueprint_keeps_research_writeback_disabled_by_default():
    """A configured ledger path is not proof of a mounted persistent disk."""
    root = Path(__file__).resolve().parents[1]
    blueprint = (root / "render.yaml").read_text(encoding="utf-8")
    api_service = _api_service_block(blueprint)

    assert _api_env_value(api_service, "RESEARCH_RUN_WRITEBACK_ENABLED") == "false"
