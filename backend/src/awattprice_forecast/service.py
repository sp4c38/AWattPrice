"""Keeps the price forecasts up to date: trains once a week and predicts the day after the last published prices."""
import pickle
import time

from pathlib import Path
from typing import Optional

import pandas as pd

from liteconfig import Config
from loguru import logger

from awattprice import configurator
from awattprice import price_database
from awattprice_forecast import features
from awattprice_forecast import sources
from awattprice_forecast import storage
from awattprice_forecast.model import PriceModel

SERVICE_NAME = "awattprice-forecast"

# The names the model uses for the market areas of the app.
AREAS = {
    "DE-LU": "DE", "AT": "AT", "FR": "FR", "NL": "NL", "BE": "BE", "CZ": "CZ", "CH": "CH", "PL": "PL", "DK1": "DK1", "DK2": "DK2",
    "HU": "HU", "SI": "SI",
}
CHECK_INTERVAL_SECONDS = 5 * 60
# New weather forecasts appear every six hours.
WEATHER_MAX_AGE = pd.Timedelta(hours=3)
GENERATION_MAX_AGE = pd.Timedelta(hours=24)
MODEL_MAX_AGE = pd.Timedelta(days=7)
# Looking back further than this isn't needed to predict, only to train.
PREDICTION_DAYS = 50
PREDICTION_MONTHS = 3
MODEL_VERSION = 2


def _now() -> pd.Timestamp:
    return pd.Timestamp.now(tz="UTC")


def load_prices(config: Config, area_key: str) -> pd.Series:
    """Hourly prices in EUR/MWh of all complete local days in the archive."""
    end = _now() + pd.Timedelta(days=3)
    rows = price_database.load_statistic_points(config, area_key, int(features.FIRST_HOUR.timestamp()), int(end.timestamp()))
    if not rows:
        return pd.Series(dtype=float)
    points = pd.Series([float(row["marketprice"]) for row in rows], pd.to_datetime([row["start_timestamp"] for row in rows], unit="s", utc=True))
    hourly = points.groupby(points.index.floor("h")).mean()
    day = hourly.index.tz_convert(features.TIMEZONE).normalize()
    return hourly[hourly.groupby(day).transform("size").to_numpy() >= 23]


def next_day(prices: pd.Series) -> pd.Timestamp:
    """The local day after the last day with published prices."""
    return prices.index[-1].tz_convert(features.TIMEZONE).normalize().tz_localize(None) + features.ONE_DAY


def _months(weather: pd.DataFrame, until: pd.Timestamp) -> pd.DatetimeIndex:
    first = (weather.index[0] + pd.Timedelta(days=100)).tz_localize(None).normalize().replace(day=1)
    return pd.date_range(first, until, freq="MS", tz="UTC")


class Forecaster:
    def __init__(self, config: Config, jobs: int = 1):
        self.config, self.jobs = config, jobs
        self.folder = storage.forecast_dir(config)
        self.folder.mkdir(parents=True, exist_ok=True)
        self.weather: Optional[pd.DataFrame] = None
        self.generation: Optional[dict[str, pd.DataFrame]] = None
        self.weather_time = self.generation_time = None
        self.predicted: dict[str, tuple] = {}

    @property
    def _model_path(self) -> Path:
        return self.folder / f"model-{MODEL_VERSION}.pickle"

    def _update_sources(self) -> None:
        now = _now()
        if self.weather_time is None or now - self.weather_time > WEATHER_MAX_AGE:
            self.weather = features.hourly_weather(sources.update_weather(self.folder / "weather.pickle"))
            self.weather_time = now
            logger.info(f"Loaded the weather until {self.weather.index[-1]}.")
        if self.generation_time is None or now - self.generation_time > GENERATION_MAX_AGE:
            self.generation = sources.update_generation(self.folder / "generation.pickle")
            self.generation_time = now
            logger.info(f"Loaded generation and demand until {self.generation['de'].dropna().index[-1]}.")

    def _weather_until(self, day: pd.Timestamp) -> pd.DataFrame:
        return self.weather[self.weather.index < (day + features.ONE_DAY).tz_localize(features.TIMEZONE)]

    def _load_model(self) -> Optional[PriceModel]:
        if not self._model_path.exists() or time.time() - self._model_path.stat().st_mtime > MODEL_MAX_AGE.total_seconds():
            return None
        with self._model_path.open("rb") as file:
            return pickle.load(file)

    def train(self, prices: dict[str, pd.Series]) -> PriceModel:
        started = time.monotonic()
        last_day = max(next_day(series) for series in prices.values()) - features.ONE_DAY
        weather = self._weather_until(last_day)
        shared = features.shared_inputs(weather, self.generation, _months(weather, last_day))
        table = features.add_neighbours(
            pd.concat([features.area_table(shared, series, AREAS[key]) for key, series in prices.items()], ignore_index=True)
        )
        model = PriceModel(list(AREAS.values()), jobs=self.jobs).fit(table)
        temporary = self._model_path.with_suffix(".tmp")
        with temporary.open("wb") as file:
            pickle.dump(model, file)
        temporary.replace(self._model_path)
        logger.info(f"Trained with {len(table)} hours in {time.monotonic() - started:.0f} seconds.")
        return model

    def predict(self, model: PriceModel, prices: dict[str, pd.Series]) -> None:
        last_day = max(next_day(series) for series in prices.values())
        weather = self._weather_until(last_day)
        shared = features.shared_inputs(weather, self.generation, _months(weather, last_day)[-PREDICTION_MONTHS:])
        shared = shared[shared.day >= last_day - pd.Timedelta(days=PREDICTION_DAYS)]

        days = {key: next_day(series) for key, series in prices.items()}
        all_areas = features.add_neighbours(
            pd.concat([features.area_table(shared, series, AREAS[key], forecast_day=days[key]) for key, series in prices.items()], ignore_index=True)
        )

        for key, day in days.items():
            table = all_areas[(all_areas.area == AREAS[key]) & (all_areas.day == day)]
            if table.empty or table.residual.isna().any():
                logger.warning(f"Not enough data to predict {key} on {day.date()}.")
                continue
            storage.store(self.config, key, {
                "area": key,
                "resolution": "PT60M",
                "created_timestamp": int(time.time()),
                "prices": [
                    {"start_timestamp": int(start.timestamp()), "end_timestamp": int(start.timestamp()) + 3600, "marketprice": round(float(price), 2)}
                    for start, price in zip(table.time, model.predict(table))
                ],
            })
            self.predicted[key] = (day, self.weather_time)
        logger.info(f"Predicted {len(prices)} areas.")

    def run_once(self) -> None:
        """Do what is due: nothing, a new prediction, or training and a prediction."""
        prices = {key: load_prices(self.config, key) for key in AREAS}
        prices = {key: series for key, series in prices.items() if len(series) > 24 * 60}
        if not prices:
            logger.info("There are no archived prices yet.")
            return

        self._update_sources()
        model = self._load_model() or self.train(prices)
        outdated = {key: series for key, series in prices.items() if self.predicted.get(key) != (next_day(series), self.weather_time)}
        if outdated:
            self.predict(model, outdated)


def main() -> None:
    config = configurator.get_config()
    configurator.configure_loguru(SERVICE_NAME, config)
    forecaster = Forecaster(config)
    while True:
        try:
            forecaster.run_once()
        except Exception as error:
            # The app keeps the last forecast, or shows none once it is over.
            logger.exception(f"Couldn't update the forecast: {error}.")
        time.sleep(CHECK_INTERVAL_SECONDS)


if __name__ == "__main__":
    main()
