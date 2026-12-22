"""Guard the Render blueprint against unsafe ephemeral API ledger defaults."""
from pathlib import Path


def test_render_api_ledger_defaults_require_persistent_storage():
    root = Path(__file__).resolve().parents[1]
    blueprint = (root / "render.yaml").read_text(encoding="utf-8")

    assert "/var/data/research_run_idempotency.sqlite3" in blueprint
    assert "/tmp/research_run_idempotency.sqlite3" not in blueprint
    assert "RESEARCH_RUN_ALLOW_EPHEMERAL_LEDGER" in blueprint
    assert 'value: "false"' in blueprint


def test_render_blueprint_keeps_research_writeback_disabled_by_default():
    """A configured ledger path is not proof of a mounted persistent disk."""
    root = Path(__file__).resolve().parents[1]
    blueprint = (root / "render.yaml").read_text(encoding="utf-8")

    api_start = blueprint.index("name: notion-live-analyzer-api")
    api_service = blueprint[api_start:]

    assert "RESEARCH_RUN_WRITEBACK_ENABLED" in api_service
    assert 'value: "false"' in api_service
    assert "RESEARCH_RUN_ALLOW_EPHEMERAL_LEDGER" in api_service
    assert "RESEARCH_RUN_IDEMPOTENCY_DB" in api_service
    assert "/var/data/research_run_idempotency.sqlite3" in api_service
