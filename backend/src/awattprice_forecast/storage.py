"""Where the finished forecasts are kept for the API. Doesn't import anything the API wouldn't need otherwise."""
import json
import time

from pathlib import Path
from typing import Any
from typing import Optional

from liteconfig import Config

FORECAST_SUBDIR_NAME = "forecast"
# New prices are published without a new forecast if it takes longer than this.
MAX_WAIT_SECONDS = 5 * 60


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


def withheld_from(config: Config, area_key: str, last_end: int, stored_at: float) -> Optional[int]:
    """Return from when on new prices are still held back, because the forecast for the time after them isn't ready yet.

    :param last_end: End of the last stored price.
    :param stored_at: When these prices were stored.
    """
    now = time.time()
    forecast = load(config, area_key)
    if forecast is None or now - stored_at > MAX_WAIT_SECONDS:
        return None
    start = forecast["prices"][0]["start_timestamp"]
    # A forecast that has already begun is too old to wait for the next one.
    return start if now < start < last_end else None
