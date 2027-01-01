"""Where the finished forecasts are kept for the API. Doesn't import anything the API wouldn't need otherwise."""
import json
import time

from pathlib import Path
from typing import Any
from typing import Optional

from liteconfig import Config

FORECAST_SUBDIR_NAME = "forecast"


def forecast_dir(config: Config) -> Path:
    return Path(config.paths.data_dir) / FORECAST_SUBDIR_NAME


def _path(config: Config, area_key: str) -> Path:
    return forecast_dir(config) / f"forecast-{area_key}.json"


def store(config: Config, area_key: str, forecast: dict[str, Any]) -> None:
    path = _path(config, area_key)
    path.parent.mkdir(parents=True, exist_ok=True)
    temporary = path.with_suffix(".tmp")
    temporary.write_text(json.dumps(forecast))
    temporary.replace(path)


def load(config: Config, area_key: str) -> Optional[dict[str, Any]]:
    """Return the stored forecast of an area, or nothing if there is none or its time is over."""
    try:
        forecast = json.loads(_path(config, area_key).read_text())
    except (FileNotFoundError, ValueError):
        return None
    if not forecast.get("prices") or forecast["prices"][-1]["end_timestamp"] <= time.time():
        return None
    return forecast
