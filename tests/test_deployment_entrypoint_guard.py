"""Static deployment-entrypoint guard for dormant legacy API modules.

These checks validate the checked-in Render/Docker startup contract only.
They do not prove the live service configuration or runtime exposure.
"""
from pathlib import Path
import re


ROOT = Path(__file__).resolve().parents[1]


def _read(relative_path: str) -> str:
    return (ROOT / relative_path).read_text(encoding="utf-8")


def test_render_manifest_selects_only_the_reviewed_service_entrypoints():
    manifest = _read("render.yaml")

    assert "name: notion-live-analyzer" in manifest
    assert "dockerfilePath: ./Dockerfile" in manifest
    assert "name: notion-live-analyzer-api" in manifest
    assert "dockerfilePath: ./Dockerfile.api" in manifest
    assert "dockerCommand: sh scripts/start_research_run_api.sh" in manifest

    # These standalone legacy ASGI applications have not passed an auth review.
    assert "fastapi_app:app" not in manifest
    assert "api_gateway:app" not in manifest


def test_streamlit_image_keeps_the_reviewed_streamlit_entrypoint():
    dockerfile = _read("Dockerfile")

    assert "streamlit run app.py" in dockerfile
    assert "uvicorn fastapi_app:app" not in dockerfile
    assert "uvicorn api_gateway:app" not in dockerfile


def test_api_image_uses_the_guarded_research_run_startup_script():
    dockerfile = _read("Dockerfile.api")
    startup = _read("scripts/start_research_run_api.sh")
    manifest = _read("render.yaml")

    assert 'CMD ["sh", "scripts/start_research_run_api.sh"]' in dockerfile
    assert "exec uvicorn api_server:app" in startup
    assert "uvicorn fastapi_app:app" not in startup
    assert "uvicorn api_gateway:app" not in startup

    assert re.search(
        r'- key: RESEARCH_RUN_WRITEBACK_ENABLED\s+value: "false"',
        manifest,
    )
    assert re.search(
        r'- key: RESEARCH_RUN_ALLOW_EPHEMERAL_LEDGER\s+value: "false"',
        manifest,
    )


def test_remaining_feature_workflows_use_node24_actions():
    workflow_paths = (
        ".github/workflows/shared-ai-security.yml",
        ".github/workflows/user-job-database-integration.yml",
    )

    for workflow_path in workflow_paths:
        workflow = _read(workflow_path)
        action_refs = re.findall(
            r"uses:\s*actions/(checkout|setup-python)@([^\s]+)",
            workflow,
        )

        assert action_refs, workflow_path
        assert all(version == "v7" for _action, version in action_refs), (
            workflow_path,
            action_refs,
        )
        assert "actions/checkout@v4" not in workflow
        assert "actions/setup-python@v5" not in workflow


def test_shared_ai_security_workflow_keeps_gateway_disabled_and_ci_secret_synthetic():
    workflow = _read(".github/workflows/shared-ai-security.yml")

    assert 'CHAT_TOKEN_SECRET: ci-only-not-a-production-secret' in workflow
    assert 'SHARED_AI_GATEWAY_ENABLED: "false"' in workflow
    assert "permissions:\n  contents: read" in workflow
    assert "tests/test_ollama_gateway_auth.py" in workflow


def test_user_job_database_workflow_uses_disposable_postgres_service():
    workflow = _read(".github/workflows/user-job-database-integration.yml")

    assert "image: postgres:16" in workflow
    assert "POSTGRES_DB: app_test" in workflow
    assert "PGDATABASE: app_test" in workflow
    assert "POSTGRES_PASSWORD: test-only-password" in workflow
    assert "PGPASSWORD: test-only-password" in workflow
    assert "tests/sql/user_job_migrations.integration.sql" in workflow
    assert "20261025115631_platform_durable_job_queue.sql" in workflow

def test_feature_workflow_pr_filters_include_current_isolated_stack_only():
    shared_ai = _read(".github/workflows/shared-ai-security.yml")
    user_jobs = _read(".github/workflows/user-job-database-integration.yml")

    assert (
        "pull_request:\n    branches:\n      - main\n"
        "      - feat/pydantic-v2-api-contracts-20261128"
    ) in shared_ai
    assert (
        "push:\n    branches:\n      - main\n"
        "      - feat/shared-ai-gateway\n"
        "      - feat/shared-ai-gateway-clean"
    ) in shared_ai
    assert (
        "pull_request:\n    branches: [ main, feat/pydantic-v2-api-contracts-20261128 ]"
    ) in user_jobs
    assert "push:\n    branches: [ main ]" in user_jobs

def test_shared_ai_security_workflow_uses_test_dependencies_and_strict_warning_gates():
    workflow = _read(".github/workflows/shared-ai-security.yml")

    assert "requirements-api-test.txt numpy pandas" in workflow
    assert "-W error::pydantic.warnings.PydanticDeprecatedSince20" in workflow
    assert "-W error::starlette.exceptions.StarletteDeprecationWarning" in workflow

def test_database_integration_workflow_runs_nema_read_only_storage_contract():
    workflow = _read(".github/workflows/user-job-database-integration.yml")

    assert "migrations/supabase/**" in workflow
    assert "migrations/supabase/001_nema_case_storage_readonly.sql" in workflow
    assert "tests/sql/nema_case_storage.integration.sql" in workflow

def test_database_integration_workflow_watches_nema_migrations_on_push():
    workflow = _read(".github/workflows/user-job-database-integration.yml")

    assert (
        'push:\\n    branches: [ main ]\\n    paths:\\n'
        '      - "supabase/migrations/**"\\n'
        '      - "migrations/supabase/**"'
    ) in workflow
