import asyncio
import os
import tempfile
import time
import unittest

from pathlib import Path
from unittest.mock import patch

import arrow
import numpy as np
import pandas as pd

from box import Box
from fastapi.testclient import TestClient

from awattprice import api
from awattprice import defaults
from awattprice import price_database
from awattprice import prices
from awattprice_notifications import prices as notification_prices
from awattprice_notifications import service as notification_service
from awattprice_forecast import storage

try:
    from awattprice_forecast import features
    from awattprice_forecast import places
    from awattprice_forecast import service
    from awattprice_forecast import sources
    from awattprice_forecast.model import PriceModel
except (ImportError, OSError):  # the packages for the forecast are optional
    features = None


def forecast(end_offset: int) -> dict:
    end = int(time.time()) + end_offset
    return {"area": "AT", "resolution": "PT60M", "prices": [{"start_timestamp": end - 3600, "end_timestamp": end, "marketprice": 81.25}]}


class ForecastEndpointTests(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.config = Box({"paths": {"data_dir": Path(folder.name)}})
        patcher = patch.object(api, "config", self.config)
        patcher.start()
        self.addCleanup(patcher.stop)
        self.client = TestClient(api.app)

    def test_returns_the_stored_forecast(self):
        storage.store(self.config, "AT", forecast(7200))
        response = self.client.get("/prices/AT/forecast")
        self.assertEqual(response.status_code, 200)
        self.assertEqual(response.json()["prices"][0]["marketprice"], 81.25)

    def test_missing_outdated_and_unknown_are_not_found(self):
        self.assertEqual(self.client.get("/prices/AT/forecast").status_code, 404)
        storage.store(self.config, "AT", forecast(-60))
        self.assertEqual(self.client.get("/prices/AT/forecast").status_code, 404)
        self.assertEqual(self.client.get("/prices/NOWHERE/forecast").status_code, 404)


class NewPricesWaitForTheForecastTests(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.config = Box({"paths": {"data_dir": Path(folder.name), "price_data_dir": Path(folder.name) / "price_data"}})
        self.area = defaults.get_market_area("AT")
        self.today = arrow.now(self.area.timezone).floor("day")
        self.store_prices(days=2)

    def store_prices(self, days: int):
        points = [
            Box({"start_timestamp": start, "end_timestamp": start.shift(hours=1), "marketprice": prices.MarketPrice(50, self.area)})
            for start in arrow.Arrow.range("hour", self.today, self.today.shift(days=days, hours=-1))
        ]
        price_database.store_dataset(self.config, "AT", "current", Box({"prices": points, "resolution": "PT60M"}))

    def store_forecast(self, days: int):
        start = self.today.shift(days=days).int_timestamp
        storage.store(self.config, "AT", {"prices": [{"start_timestamp": start, "end_timestamp": start + 86400, "marketprice": 1}]})

    def released(self) -> Box:
        return asyncio.run(prices.get_released_data("AT", self.config))

    def test_tomorrow_appears_together_with_the_forecast_after_it(self):
        self.store_forecast(days=1)
        self.assertEqual(self.released().prices[-1].end_timestamp, self.today.shift(days=1))
        self.assertTrue(self.released().waits_for_forecast)
        self.store_forecast(days=2)
        self.assertEqual(self.released().prices[-1].end_timestamp, self.today.shift(days=2))
        self.assertFalse(self.released().waits_for_forecast)

    def test_the_refresher_always_sees_all_prices(self):
        self.store_forecast(days=1)
        stored = asyncio.run(prices.get_stored_data("AT", self.config))
        self.assertEqual(stored.prices[-1].end_timestamp, self.today.shift(days=2))

    def test_prices_dont_wait_without_a_forecast_or_too_long(self):
        self.assertEqual(self.released().prices[-1].end_timestamp, self.today.shift(days=2))
        self.store_forecast(days=0)
        self.assertFalse(self.released().waits_for_forecast)
        self.store_forecast(days=1)
        with patch.object(storage, "MAX_WAIT_SECONDS", -1):
            self.assertEqual(self.released().prices[-1].end_timestamp, self.today.shift(days=2))

    def test_notifications_wait_too_and_are_sent_afterwards(self):
        rules = {"price_below": {"active": True}, "price_above": {"active": False}, "daily_summary": {"active": False}}
        profiles = Box({"list_profiles": lambda: [Box({"general": {"area": "AT"}, "rules": rules})]})
        asyncio.run(self.write_refresh_time())
        sent = []

        async def deliver(_store, _config, _profiles, areas_prices):
            sent.append(list(areas_prices))
            return 1, 0

        with patch.object(notification_service.payloads, "deliver_notifications", deliver):
            self.store_forecast(days=1)
            result = asyncio.run(notification_service.run_worker_cycle(self.config, profiles))
            self.assertEqual((result["reason"], sent), (notification_service.WAITING_REASON, []))
            self.store_forecast(days=2)
            result = asyncio.run(notification_service.run_worker_cycle(self.config, profiles))
            self.assertEqual((result["reason"], sent), ("delivered", [["AT"]]))
            asyncio.run(notification_service.run_worker_cycle(self.config, profiles))
            self.assertEqual(len(sent), 1)

    async def write_refresh_time(self):
        from awattprice_refresher import prices as refresher_prices

        self.config.paths.price_data_dir.mkdir(parents=True, exist_ok=True)
        await refresher_prices.update_last_update_time("AT", self.config)


@unittest.skipIf(features is None, "needs the packages for the forecast")
class ForecastInputTests(unittest.TestCase):
    """Uses invented data in which wind makes the price fall."""

    @classmethod
    def setUpClass(cls):
        random = np.random.default_rng(1)
        times = pd.date_range("2025-01-01", "2025-08-11 21:00", freq="3h", tz="UTC")
        raw = {}
        wind = 5 + 3 * np.sin(np.arange(len(times)) / 17) + random.normal(0, 0.5, len(times))
        daylight = np.clip(np.sin((times.hour - 5) / 24 * 2 * np.pi), 0, None) * 500
        for place in places.ALL:
            raw |= {f"u|{place}": wind, f"v|{place}": wind * 0.2, f"sun|{place}": daylight, f"temp|{place}": 10 + wind * 0}
        cls.weather = features.hourly_weather(pd.DataFrame(raw, index=times).astype(float))
        hours = cls.weather.index
        turbine, sun = cls.weather.wind_hannover.to_numpy(float), cls.weather.sun_hannover.to_numpy(float)
        load = 50 + 8 * np.sin((hours.hour - 8) / 24 * 2 * np.pi)
        cls.real = {
            key: pd.DataFrame({"wind": turbine * 40 * size, "solar": sun / 15 * size, "load": load * size}, index=hours) for key, size in (("de", 1), ("at", 0.1))
        }
        residual = sum(real.load - real.wind - real.solar for real in cls.real.values())
        cls.price = (20 + 2 * residual + random.normal(0, 2, len(hours))).rename("price")
        cls.months = pd.date_range("2025-04-01", "2025-08-01", freq="MS", tz="UTC")
        cls.day = pd.Timestamp("2025-08-10")
        cls.before = hours < cls.day.tz_localize(features.TIMEZONE)
        cls.tomorrow = service.next_hours(cls.price[cls.before])

    def table(self, price, real, forecast=None):
        shared = features.shared_inputs(self.weather, real, self.months)
        tables = [features.area_table(shared, self.weather, price * factor, area, forecast) for area, factor in (("DE-LU", 1), ("AT", 1.1))]
        return features.add_neighbours(tables)[0]

    def test_inputs_of_a_day_dont_use_anything_later(self):
        full = self.table(self.price, self.real)
        known = self.table(self.price[self.before], {key: real[self.before] for key, real in self.real.items()}, self.tomorrow)
        full, known = (table[table.day == self.day].drop(columns=["price", "time", "area"]).reset_index(drop=True) for table in (full, known))
        self.assertEqual(len(known), 24)
        pd.testing.assert_frame_equal(full, known)

    def test_compares_with_the_price_of_the_neighbours_on_the_day_before(self):
        table = self.table(self.price, self.real)
        np.testing.assert_allclose(table.price_1_AT, table.price_1 * 0.1, rtol=1e-3, atol=1e-2)
        self.assertTrue(table.price_1_HU.isna().all())

    def test_model_beats_the_price_of_the_day_before(self):
        table = self.table(self.price, self.real)
        old, new = table[table.day < self.day], table[table.day == self.day]
        predicted = PriceModel(["DE-LU", "AT"], jobs=2, seeds=1).fit([old]).predict(new)
        self.assertLess(np.abs(predicted - new.price).mean(), np.abs(new.price_1 - new.price).mean())

    def test_forecast_follows_the_last_price(self):
        midnight = self.day.tz_localize(features.TIMEZONE)
        self.assertEqual((self.tomorrow[0], len(self.tomorrow)), (midnight, 24))
        # In Ukraine the day ends one hour earlier.
        hours = service.next_hours(self.price[self.before][:-1])
        self.assertEqual((hours[0], len(hours)), (midnight - pd.Timedelta(hours=1), 24))
        table = self.table(self.price[self.before][:-1], self.real, hours)
        self.assertEqual(list(table.time), list(hours))

    def test_forecast_has_as_many_hours_as_the_day(self):
        for day, count in (("2026-03-29", 23), ("2026-10-25", 25)):
            last = pd.Timestamp(day, tz=features.TIMEZONE).tz_convert("UTC") - pd.Timedelta(hours=1)
            self.assertEqual(len(service.next_hours(pd.Series([1.0], [last]))), count)

    def test_every_supported_area_has_places_that_exist(self):
        self.assertEqual(set(places.AREAS), set(defaults.supported_market_area_keys))
        self.assertLessEqual(set(features.PRICE_NEIGHBOURS), set(places.AREAS))
        for area in places.AREAS.values():
            self.assertTrue(area.own and area.around)
            self.assertLessEqual({*area.own, *area.around}, set(places.ALL))

    def test_weather_of_new_places_is_added_to_the_stored_one(self):
        times = pd.date_range("2026-01-01", periods=4, freq="3h", tz="UTC")
        asked = []

        def download(wanted, first_file):
            asked.append((sorted(wanted), first_file))
            return pd.DataFrame({f"temp|{name}": 1.0 for name in wanted}, index=times)

        with tempfile.TemporaryDirectory() as folder, patch.object(sources, "_download_weather", download), patch.object(places, "ALL", {"old": (1, 1), "new": (2, 2)}):
            path = Path(folder) / "weather.pickle"
            pd.DataFrame({"temp|old": 0.0}, index=times).to_pickle(path)
            self.assertEqual(sources.update_weather(path)["temp|new"].tolist(), [1.0] * 4)
            sources.update_weather(path)
        self.assertEqual([wanted for wanted, _ in asked], [["new"], ["new", "old"], ["new", "old"]])
        self.assertEqual(asked[0][1], sources.WEATHER_FIRST_FILE)

    def test_trains_at_once_without_a_model_and_otherwise_only_at_night(self):
        with tempfile.TemporaryDirectory() as folder:
            forecaster = service.Forecaster(Box({"paths": {"data_dir": folder}}))
            night = pd.Timestamp("2026-07-10 03:20", tz=features.TIMEZONE)
            self.assertTrue(forecaster.training_due(night + pd.Timedelta(hours=9)))
            forecaster._model_path.write_bytes(b"")
            trained = (night - pd.Timedelta(days=7)).timestamp()
            os.utime(forecaster._model_path, (trained, trained))
            self.assertTrue(forecaster.training_due(night))
            self.assertFalse(forecaster.training_due(night + pd.Timedelta(hours=9)))
            self.assertFalse(forecaster.training_due(night - pd.Timedelta(days=1)))
            # Also a week after a first training in the afternoon, and not a day later.
            trained = (night - pd.Timedelta(days=7) + pd.Timedelta(hours=14)).timestamp()
            os.utime(forecaster._model_path, (trained, trained))
            self.assertTrue(forecaster.training_due(night))
            self.assertFalse(forecaster.training_due(night - pd.Timedelta(days=1)))

    def test_new_prices_are_predicted_at_once_and_with_all_neighbours(self):
        with tempfile.TemporaryDirectory() as folder:
            forecaster = service.Forecaster(Box({"paths": {"data_dir": folder}}))
            forecaster._model_path.write_bytes(b"")
            before = {"DE-LU": self.price[self.before], "AT": self.price[self.before]}
            longer = {**before, "DE-LU": self.price[self.weather.index < (self.day + features.ONE_DAY).tz_localize(features.TIMEZONE)]}
            calls = []

            def predict(_model, prices):
                calls.append(sorted(prices))
                forecaster.predicted_starts = {key: service.next_hours(series)[0] for key, series in prices.items()}
                forecaster.predicted_weather_time = forecaster.weather_time

            def update_sources():
                calls.append("sources")
                forecaster.weather = self.weather

            with (
                patch.object(forecaster, "predict", predict), patch.object(forecaster, "_update_sources", update_sources),
                patch.object(forecaster, "_load_model", lambda: object()), patch.object(forecaster, "training_due", lambda _now: False),
            ):
                for prices_now in (before, before, longer):
                    with patch.object(forecaster, "_load_all_prices", lambda: prices_now):
                        forecaster.run_once()
            self.assertEqual(calls, ["sources", ["AT", "DE-LU"], "sources", ["AT", "DE-LU"]])


if __name__ == "__main__":
    unittest.main()
