"""Flask application factory for BlueFalcon Server Panel Core."""

from __future__ import annotations

from pathlib import Path
from typing import Any

from flask import Flask, abort, jsonify, redirect, request, session, url_for
from jinja2 import ChoiceLoader, FileSystemLoader

from .catalog import DeploymentRunner
from .config import build_config
from .db import get_raw_setting, get_settings, has_any_user, init_db
from .plugins import discover_and_register_plugins
from .routes.api import api_bp
from .routes.auth import auth_bp, login_required
from .routes.core import core_bp
from .security import get_or_create_csrf_token, validate_csrf_request
from .telegram_bot import TelegramMonitor
from .telemetry import MetricsRecorder
from .ui.registry import (
    UI_DIR,
    discover_themes,
    normalize_color_mode,
    resolve_theme,
    ui_bp,
)


def create_app(config_overrides: dict[str, Any] | None = None) -> Flask:
    app = Flask(
        __name__,
        template_folder="templates",
        static_folder="static",
    )
    app.jinja_loader = ChoiceLoader(
        [app.jinja_loader, FileSystemLoader(str(UI_DIR))]
    )

    cfg = build_config(config_overrides)
    app.config.update(cfg)

    db_path: Path = Path(app.config["BF_DB_PATH"])
    secret_key = init_db(db_path, default_port=int(app.config["BF_DEFAULT_PORT"]))
    app.secret_key = secret_key
    app.config.setdefault("SESSION_COOKIE_HTTPONLY", True)
    app.config.setdefault("SESSION_COOKIE_SAMESITE", "Lax")

    # Shared deployment terminal runner & persistent telemetry recorder
    runner = DeploymentRunner(
        log_path=Path(app.config["BF_DEPLOY_LOG"]),
        systemd_service=str(app.config["BF_SYSTEMD_SERVICE"]),
    )
    metrics = MetricsRecorder(db_path=db_path)
    tg_monitor = TelegramMonitor(
        db_path=db_path,
        modules_root=Path(app.config["BF_MODULES_ROOT"]),
        panel_version=str(app.config["BF_VERSION"]),
    )
    if not app.config.get("TESTING", False):
        metrics.start()
        tg_monitor.start()

    # Register core & isolated UI blueprints first
    app.register_blueprint(ui_bp)
    app.register_blueprint(auth_bp)
    app.register_blueprint(core_bp)
    app.register_blueprint(api_bp)

    # Expose Panel Core helpers to plugins before plugin import
    bf_ext: dict[str, Any] = {
        "login_required": login_required,
        "runner": runner,
        "metrics": metrics,
        "tg_monitor": tg_monitor,
        "loaded_plugins": [],
        "failed_plugins": [],
        "rescan_plugins": None,
    }
    app.extensions["bluefalcon"] = bf_ext

    def rescan_plugins() -> None:
        loaded, failed = discover_and_register_plugins(
            app, Path(app.config["BF_MODULES_ROOT"])
        )
        bf_ext["loaded_plugins"] = loaded
        bf_ext["failed_plugins"] = failed

    bf_ext["rescan_plugins"] = rescan_plugins
    rescan_plugins()

    @app.before_request
    def enforce_security_guards():
        # 1. Optional Secret Panel URL gate (OFF by default)
        secret_path = get_raw_setting(db_path, "panel_secret_path", "").strip().strip("/")
        if secret_path:
            req_path = request.path or "/"
            # Keep public VPN QR download & read-only status links reachable without knowing the secret panel path
            if "/qr-dl/" not in req_path and "/status/" not in req_path:
                gate_matches = {
                    f"/{secret_path}",
                    f"/{secret_path}/",
                    f"/{secret_path}/login",
                    f"/{secret_path}/login/",
                }
                if req_path in gate_matches:
                    session["bf_gate_path"] = secret_path
                    if session.get("logged_in"):
                        return redirect(url_for("core.dashboard"))
                    if not has_any_user(db_path):
                        return redirect(url_for("auth.setup"))
                    return redirect(url_for("auth.login"))
                if not session.get("logged_in") and session.get("bf_gate_path") != secret_path:
                    abort(404)

        # 2. Global CSRF validation on mutating requests
        csrf_enabled = app.config.get(
            "BF_CSRF_ENABLED", not bool(app.config.get("TESTING", False))
        )
        if csrf_enabled and request.method in ("POST", "PUT", "PATCH", "DELETE"):
            if not validate_csrf_request():
                return (
                    jsonify(
                        {
                            "ok": False,
                            "error": "Security token expired or missing. Please refresh the page and try again.",
                        }
                    ),
                    403,
                )

    @app.context_processor
    def inject_globals() -> dict[str, Any]:
        settings = get_settings(db_path)
        available_themes = discover_themes()
        active_theme = resolve_theme(settings.get("ui_theme"))
        color_mode = normalize_color_mode(settings.get("ui_color_mode"))
        return {
            "panel_version": app.config["BF_VERSION"],
            "settings": settings,
            "tg_token_set": bool(get_raw_setting(db_path, "tg_bot_token", "").strip()),
            "csrf_token": get_or_create_csrf_token(),
            "loaded_plugins": bf_ext["loaded_plugins"],
            "failed_plugins": bf_ext["failed_plugins"],
            "available_themes": available_themes,
            "active_theme": active_theme,
            "color_mode": color_mode,
        }

    return app
