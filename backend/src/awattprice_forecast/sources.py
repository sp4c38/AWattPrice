"""Downloads the free data the forecast needs and keeps it on disk.

Weather: ECMWF forecasts from Open-Meteo's open data on Amazon S3 (CC BY 4.0, no key).
Generation and demand of Germany and Austria: SMARD of the German grid agency (CC BY 4.0, no key).
"""
import re
import threading

from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

import fsspec
import httpx
import numpy as np
import omfiles
import pandas as pd

from tenacity import retry
from tenacity import retry_if_exception_type
from tenacity import stop_after_attempt
from tenacity import wait_exponential

from awattprice_forecast import places

WEATHER_URL = "https://openmeteo.s3.amazonaws.com/"
WEATHER_FOLDER = "data/ecmwf_ifs025/"
WEATHER_VARIABLES = {"u": "wind_u_component_100m", "v": "wind_v_component_100m", "sun": "shortwave_radiation", "temp": "temperature_2m"}
WEATHER_STEP = pd.Timedelta(hours=3)
WEATHER_STEPS_PER_FILE = 104
WEATHER_FIRST_FILE = 1522
GRID_WIDTH = 1440

GENERATION_URL = "https://www.smard.de/app/chart_data"
GENERATION_SERIES = {"wind_onshore": 4067, "wind_offshore": 1225, "solar": 4068, "load": 410}
GENERATION_START = pd.Timestamp("2024-01-29", tz="UTC")
# Values of the last weeks are still corrected afterwards.
GENERATION_RELOADED_WEEKS = 4

_retry = retry(
    retry=retry_if_exception_type((httpx.HTTPError, OSError)), stop=stop_after_attempt(4),
    wait=wait_exponential(multiplier=1, max=10), reraise=True,
)


class _HttpFiles(fsspec.AbstractFileSystem):
    """Lets omfiles read only the needed parts of the large weather files."""

    protocol = "weather-http"
    cachable = False

    def __init__(self, client: httpx.Client):
        super().__init__(skip_instance_cache=True)
        self.client = client

    @_retry
    def info(self, path, **_):
        response = self.client.head(path)
        response.raise_for_status()
        return {"name": path, "size": int(response.headers["Content-Length"]), "type": "file"}

    def size(self, path):
        return self.info(path)["size"]

    @_retry
    def cat_file(self, path, start=None, end=None, **_):
        response = self.client.get(path, headers={"Range": f"bytes={start or 0}-{'' if end is None else end - 1}"})
        response.raise_for_status()
        return response.content


@_retry
def _weather_files(client: httpx.Client, variable: str) -> dict[int, str]:
    response = client.get("", params={"list-type": 2, "prefix": f"{WEATHER_FOLDER}{variable}/chunk_"})
    response.raise_for_status()
    return {int(number): name for name, number in re.findall(r"<Key>([^<]*chunk_(\d+)\.om)</Key>", response.text)}


def update_weather(path: Path) -> pd.DataFrame:
    """Return the three-hourly weather of all places, and only download what is new since the last time."""
    stored = pd.read_pickle(path) if path.exists() else None
    if stored is not None:
        missing = {name: position for name, position in places.ALL.items() if f"temp|{name}" not in stored}
        if missing:
            stored = stored.join(_download_weather(missing, WEATHER_FIRST_FILE), how="left")
            _store(stored, path)
    first_file = WEATHER_FIRST_FILE
    if stored is not None:
        # Forecasts are replaced by newer ones, so the file of the day before yesterday and all later ones are read again.
        recent = pd.Timestamp.now(tz="UTC") - pd.Timedelta(days=2)
        first_file = int(min(recent, stored.index[-1]).timestamp() // WEATHER_STEP.total_seconds() // WEATHER_STEPS_PER_FILE)

    weather = _download_weather(places.ALL, first_file)
    if stored is not None:
        weather = weather.combine_first(stored)
    _store(weather, path)
    return weather


def _download_weather(wanted_places: dict[str, tuple[float, float]], first_file: int) -> pd.DataFrame:
    """Download the weather of the places from one of the files on."""
    local = threading.local()

    def read(job):
        kind, number, name = job
        if not hasattr(local, "files"):
            local.files = _HttpFiles(client)
        reader = omfiles.OmFileReader.from_fsspec(local.files, name)
        steps = range(number * WEATHER_STEPS_PER_FILE, (number + 1) * WEATHER_STEPS_PER_FILE)
        times = pd.to_datetime(np.array(steps) * int(WEATHER_STEP.total_seconds()), unit="s", utc=True)
        columns = {}
        for place, (latitude, longitude) in wanted_places.items():
            row, column = round((latitude + 90) * 4), round((longitude + 180) * 4)
            if len(reader.shape) == 2:  # older files have one dimension for all places
                position = row * GRID_WIDTH + column
                values = reader[(slice(position, position + 1), slice(None))]
            else:
                values = reader[(slice(row, row + 1), slice(column, column + 1), slice(None))]
            values = np.asarray(values, dtype=float).ravel()
            columns[f"{kind}|{place}"] = pd.Series(values, times[:len(values)])
        return pd.DataFrame(columns)

    with httpx.Client(base_url=WEATHER_URL, timeout=30, limits=httpx.Limits(max_connections=32)) as client:
        jobs = [
            (kind, number, name)
            for kind, variable in WEATHER_VARIABLES.items()
            for number, name in _weather_files(client, variable).items()
            if number >= first_file
        ]
        with ThreadPoolExecutor(32) as pool:
            parts = list(pool.map(read, jobs))

    weather = pd.concat([pd.concat([part for (kind, _, _), part in zip(jobs, parts) if kind == wanted]) for wanted in WEATHER_VARIABLES], axis=1)
    return weather.dropna(how="all").sort_index()


@_retry
def _generation_file(client: httpx.Client, name: str):
    response = client.get(f"{GENERATION_URL}/{name}")
    if response.status_code == 404:
        return None
    response.raise_for_status()
    return response.json()


def update_generation(path: Path) -> dict[str, pd.DataFrame]:
    """Return hourly wind, solar and demand in GW for Germany and Austria."""
    stored = pd.read_pickle(path) if path.exists() else None
    start = GENERATION_START if stored is None else stored.index[-1] - pd.Timedelta(weeks=GENERATION_RELOADED_WEEKS)

    with httpx.Client(timeout=30, limits=httpx.Limits(max_connections=8)) as client, ThreadPoolExecutor(8) as pool:
        series = [(region, kind, number) for region in ("DE", "AT") for kind, number in GENERATION_SERIES.items() if (region, kind) != ("AT", "wind_offshore")]
        weeks = pool.map(lambda item: (_generation_file(client, f"{item[2]}/{item[0]}/index_hour.json") or {"timestamps": []})["timestamps"], series)
        jobs = [(*item, week) for item, all_weeks in zip(series, weeks) for week in all_weeks if week >= start.timestamp() * 1000]
        files = pool.map(lambda job: _generation_file(client, f"{job[2]}/{job[0]}/{job[2]}_{job[0]}_hour_{job[3]}.json"), jobs)

        values: dict[str, dict] = {}
        for (region, kind, _, _), file in zip(jobs, files):
            values.setdefault(f"{region.lower()}_{kind}", {}).update(dict((file or {"series": []})["series"]))

    table = pd.DataFrame({name: pd.Series(points, dtype=float) for name, points in values.items()}).sort_index() / 1000
    table.index = pd.to_datetime(table.index, unit="ms", utc=True)
    table = table.dropna(how="all")
    if stored is not None:
        table = table.combine_first(stored)
    _store(table, path)
    return {
        "de": pd.DataFrame({"wind": table.de_wind_onshore + table.de_wind_offshore, "solar": table.de_solar, "load": table.de_load}),
        "at": pd.DataFrame({"wind": table.at_wind_onshore, "solar": table.at_solar, "load": table.at_load}),
    }


def _store(table: pd.DataFrame, path: Path) -> None:
    temporary = path.with_suffix(".tmp")
    table.to_pickle(temporary)
    temporary.replace(path)
