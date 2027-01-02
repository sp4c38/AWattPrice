import asyncio
import tempfile
import unittest

from datetime import date
from decimal import Decimal
from pathlib import Path
from unittest.mock import AsyncMock
from unittest.mock import patch

import arrow
import httpx

from box import Box
from box import BoxList

from awattprice import defaults
from awattprice import price_database
from awattprice import prices
from awattprice_refresher import currency

UKRAINE = defaults.get_market_area("UA-IPS")
GERMANY = defaults.get_market_area("DE-LU")
RATES = {date(2026, 12, 30): Decimal("40"), date(2026, 12, 31): Decimal("50")}


def make_config(root: Path) -> Box:
    config = Box()
    config.paths = Box(data_dir=root, price_data_dir=root / "price_data")
    config.paths.price_data_dir.mkdir(parents=True)
    return config


def price_data(area, day: str, value: str, unit: str) -> Box:
    start = arrow.get(day, "YYYY-MM-DD", tzinfo=area.timezone)
    points = BoxList(
        Box(
            start_timestamp=start.shift(hours=hour),
            end_timestamp=start.shift(hours=hour + 1),
            marketprice=prices.MarketPrice(Decimal(value), area),
            resolution="PT60M",
        )
        for hour in range(24)
    )
    return Box(source="ENTSOE", area=area.key, timezone=area.timezone, currency=unit, prices=points)


def stored_values(config, area) -> set[Decimal]:
    return {Decimal(row["marketprice"]) for row in price_database.load_points(config, area.key, 0, 2**40)}


class CurrencyTests(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.config = make_config(Path(directory.name))

    def convert(self, data, **rates):
        with patch.object(currency, "download_rates", new=AsyncMock(**(rates or {"return_value": RATES}))) as download:
            return asyncio.run(currency.convert_to_euro(data, self.config)), download

    def test_uses_the_rate_of_the_day_before_the_delivery(self):
        for day, expected in (("2026-12-31", "200.00"), ("2027-01-01", "160.00")):
            data, _ = self.convert(price_data(UKRAINE, day, "8000", "UAH"))
            self.assertEqual({point.marketprice.value for point in data.prices}, {Decimal(expected)})
            self.assertEqual(data.currency, "EUR")

    def test_leaves_euros_alone_and_asks_for_no_rates(self):
        data, download = self.convert(price_data(GERMANY, "2027-01-01", "80", "EUR"))
        self.assertEqual({point.marketprice.value for point in data.prices}, {Decimal("80")})
        download.assert_not_awaited()

    def test_downloads_a_rate_once_and_falls_back_to_the_latest_one(self):
        self.convert(price_data(UKRAINE, "2027-01-01", "8000", "UAH"))
        _, download = self.convert(price_data(UKRAINE, "2027-01-01", "8000", "UAH"))
        download.assert_not_awaited()
        data, _ = self.convert(price_data(UKRAINE, "2027-01-05", "8000", "UAH"), side_effect=httpx.ConnectError("down"))
        self.assertEqual(data.prices[0].marketprice.value, Decimal("160.00"))
        with self.assertRaises(ValueError):
            self.convert(price_data(UKRAINE, "2027-02-01", "8000", "UAH"), side_effect=httpx.ConnectError("down"))

    def test_converts_stored_prices_exactly_once(self):
        price_database.store_dataset(self.config, UKRAINE.key, "archive", price_data(UKRAINE, "2026-12-31", "8000", "UAH"))
        price_database.store_dataset(self.config, UKRAINE.key, "current", price_data(UKRAINE, "2027-01-01", "8000", "UAH"))
        price_database.store_dataset(self.config, GERMANY.key, "current", price_data(GERMANY, "2027-01-01", "80", "EUR"))
        with patch.object(currency, "download_rates", new=AsyncMock(return_value=RATES)):
            for _ in range(2):
                asyncio.run(currency.convert_stored_prices(self.config))
                self.assertEqual(stored_values(self.config, UKRAINE), {Decimal("200"), Decimal("160")})
        self.assertEqual(stored_values(self.config, GERMANY), {Decimal("80")})
        self.assertEqual(price_database.load_dataset(self.config, UKRAINE.key, "current")["dataset"]["currency"], "EUR")

    def test_new_prices_wait_until_the_stored_ones_are_converted(self):
        price_database.store_dataset(self.config, UKRAINE.key, "current", price_data(UKRAINE, "2026-12-31", "8000", "UAH"))
        with self.assertRaises(ValueError):
            self.convert(price_data(UKRAINE, "2027-01-01", "8000", "UAH"), side_effect=httpx.ConnectError("down"))
        self.assertEqual(stored_values(self.config, UKRAINE), {Decimal("8000")})

    def test_reads_the_answer_of_the_bank(self):
        answer = '[{"exchangedate":"02.01.2027","cc":"EUR","rate":48.0397,"units":1,"rate_per_unit":48.0397}]'
        response = httpx.Response(200, text=answer, request=httpx.Request("GET", currency.RATES_URL))
        with patch.object(httpx.AsyncClient, "get", new=AsyncMock(return_value=response)):
            rates = asyncio.run(currency.download_rates(date(2027, 1, 2), date(2027, 1, 2)))
        self.assertEqual(rates, {date(2027, 1, 2): Decimal("48.0397")})


if __name__ == "__main__":
    unittest.main()
