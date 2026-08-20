"""
공통 유틸리티
"""
from __future__ import annotations

import logging
import os
import re
import sys
import time
from functools import wraps
from pathlib import Path

import yaml


def setup_logger(name: str = "worker", level: int = logging.INFO) -> logging.Logger:
    logger = logging.getLogger(name)
    if logger.handlers:
        return logger

    logger.setLevel(level)
    formatter = logging.Formatter(
        "[%(asctime)s] %(levelname)s %(name)s: %(message)s",
        datefmt="%Y-%m-%d %H:%M:%S",
    )

    console = logging.StreamHandler(sys.stdout)
    console.setFormatter(formatter)
    logger.addHandler(console)

    log_dir = Path(__file__).parent / "logs"
    log_dir.mkdir(exist_ok=True)
    file_handler = logging.FileHandler(
        log_dir / f"worker_{time.strftime('%Y%m%d')}.log",
        encoding="utf-8",
    )
    file_handler.setFormatter(formatter)
    logger.addHandler(file_handler)

    return logger


_ENV_PATTERN = re.compile(r"\$\{([A-Z0-9_]+)\}")


def _load_dotenv(path: Path) -> None:
    """의존성 없이 .env 파일을 읽어 os.environ 에 주입 (기존 값은 유지)"""
    if not path.exists():
        return
    for raw in path.read_text(encoding="utf-8").splitlines():
        line = raw.strip()
        if not line or line.startswith("#") or "=" not in line:
            continue
        key, _, value = line.partition("=")
        key = key.strip()
        value = value.strip().strip('"').strip("'")
        if key and key not in os.environ:
            os.environ[key] = value


def _interpolate_env(obj):
    """config 값 안의 ${VAR} 를 환경변수로 치환 (재귀)"""
    if isinstance(obj, dict):
        return {k: _interpolate_env(v) for k, v in obj.items()}
    if isinstance(obj, list):
        return [_interpolate_env(v) for v in obj]
    if isinstance(obj, str):
        def repl(m: re.Match) -> str:
            name = m.group(1)
            val = os.environ.get(name)
            if val is None:
                raise KeyError(f"환경변수 미설정: {name} (.env 확인)")
            return val
        return _ENV_PATTERN.sub(repl, obj)
    return obj


def load_config(path: str = "config.yaml") -> dict:
    base = Path(__file__).parent
    _load_dotenv(base / ".env")
    config_path = base / path
    with open(config_path, "r", encoding="utf-8") as f:
        config = yaml.safe_load(f)
    return _interpolate_env(config)


def retry(max_retries: int = 2, delay: float = 1.0):
    """재시도 데코레이터"""
    def decorator(func):
        @wraps(func)
        def wrapper(*args, **kwargs):
            last_exception = None
            for attempt in range(1, max_retries + 1):
                try:
                    return func(*args, **kwargs)
                except Exception as e:
                    last_exception = e
                    if attempt < max_retries:
                        time.sleep(delay * attempt)
            raise last_exception
        return wrapper
    return decorator


def truncate_text(text: str, max_length: int = 2000) -> str:
    if len(text) <= max_length:
        return text
    return text[:max_length] + "..."
