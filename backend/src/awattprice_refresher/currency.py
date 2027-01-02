"""Convert prices that ENTSO-E publishes in hryvnia (Ukraine) to euros, as the apps show all prices in euro cents."""
import asyncio
import json
import time

from datetime import date
from datetime import timedelta
from decimal import Decimal

import arrow
import httpx

from box import Box
from liteconfig import Config
from loguru import logger

from awattprice import defaults
from awattprice import price_database
from awattprice import prices
from awattprice import utils

EURO = "EUR"
HRYVNIA = "UAH"
# Official rates of the National Bank of Ukraine, for every day including weekends.
RATES_URL = "https://bank.gov.ua/NBU_Exchange/exchange_site"
RATES_FILE_NAME = "exchange-rates-uah.json"
RATES_TIMEOUT = 20
# When the bank can't be reached, a rate may be this old.
MAX_RATE_AGE_DAYS = 14
EURO_MWH_PLACES = Decimal("0.01")


def rate_day(start_timestamp: arrow.Arrow) -> date:
    """Get the day of the auction. Its rate is known when the prices come, so they don't change afterwards."""
    return start_timestamp.date() - timedelta(days=1)


def to_euro(value: Decimal, rates: dict[date, Decimal], day: date) -> Decimal:
    """Convert one price with the rate of the day, or with the latest one before it."""
    for age in range(MAX_RATE_AGE_DAYS + 1):
        rate = rates.get(day - timedelta(days=age))
        if rate is not None:
            return (value / rate).quantize(EURO_MWH_PLACES)
    raise ValueError(f"No hryvnia exchange rate available for {day}.")


async def download_rates(first_day: date, last_day: date) -> dict[date, Decimal]:
    """Download how many hryvnias one euro cost on each day."""
    params = {"start": f"{first_day:%Y%m%d}", "end": f"{last_day:%Y%m%d}", "valcode": "eur", "sort": "exchangedate", "order": "asc", "json": ""}
    async with httpx.AsyncClient() as client:
        response = await client.get(RATES_URL, params=params, timeout=RATES_TIMEOUT)
        response.raise_for_status()
    rates = {}
    for entry in json.loads(response.text, parse_float=Decimal):
        rate = Decimal(entry["rate_per_unit"])
        if entry["cc"] == EURO and rate > 0:
            rates[arrow.get(entry["exchangedate"], "DD.MM.YYYY").date()] = rate
    return rates


async def get_rates(first_day: date, last_day: date, config: Config) -> dict[date, Decimal]:
    """Get the rates of a period, downloading only when a day isn't stored yet."""
    path = config.paths.price_data_dir / RATES_FILE_NAME
    try:
        rates = {date.fromisoformat(day): Decimal(rate) for day, rate in json.loads(path.read_text()).items()}
    except FileNotFoundError:
        rates = {}
    except Exception as exc:
        logger.warning(f"Couldn't read the stored exchange rates: {exc}.")
        rates = {}

    days = [first_day + timedelta(days=offset) for offset in range((last_day - first_day).days + 1)]
    missing = [day for day in days if day not in rates]
    if missing:
        try:
            rates |= await download_rates(missing[0], missing[-1])
        except Exception as exc:
            logger.warning(f"Couldn't download the hryvnia exchange rates: {type(exc).__name__}.")
        else:
            await utils.async_atomic_write_text(path, json.dumps({str(day): str(rates[day]) for day in sorted(rates)}))
    return rates


async def convert_to_euro(data: Box, config: Config) -> Box:
    """Convert parsed hryvnia prices to euros. Prices in euros stay as they are."""
    if data.currency != HRYVNIA:
        return data
    # Never store euros next to hryvnia: without this, the older prices could later be converted twice.
    await convert_stored_prices(config)
    days = [rate_day(point.start_timestamp) for point in data.prices]
    rates = await get_rates(min(days), max(days), config)
    for point, day in zip(data.prices, days):
        point.marketprice = prices.MarketPrice(to_euro(point.marketprice.value, rates, day), point.marketprice.area)
    data.currency = EURO
    return data


def _stored_hryvnia_days(config: Config) -> dict[str, tuple[date, date]]:
    """Get the areas that still have stored hryvnia prices, with their first and last day."""
    with price_database.connect(config) as connection:
        rows = connection.execute(
            """
            SELECT area_key, MIN(start_timestamp) AS first, MAX(start_timestamp) AS last FROM price_points
            WHERE area_key IN (SELECT area_key FROM price_datasets WHERE currency = ?) GROUP BY area_key
            """,
            (HRYVNIA,),
        ).fetchall()
    areas = {}
    for row in rows:
        timezone = defaults.get_market_area(row["area_key"]).timezone
        areas[row["area_key"]] = tuple(rate_day(arrow.get(row[key]).to(timezone)) for key in ("first", "last"))
    return areas


def _convert_stored_area(config: Config, area_key: str, rates: dict[date, Decimal]) -> int:
    """Convert all prices of an area in one transaction, so that they are never converted half or twice."""
    timezone = defaults.get_market_area(area_key).timezone
    updated_at = time.time_ns()
    with price_database.connect(config) as connection:
        connection.execute("BEGIN IMMEDIATE")
        if connection.execute("SELECT 1 FROM price_datasets WHERE area_key = ? AND currency = ?", (area_key, HRYVNIA)).fetchone() is None:
            return 0
        rows = connection.execute("SELECT start_timestamp, marketprice FROM price_points WHERE area_key = ?", (area_key,)).fetchall()
        connection.executemany(
            "UPDATE price_points SET marketprice = ?, updated_at = ? WHERE area_key = ? AND start_timestamp = ?",
            [
                (
                    str(to_euro(Decimal(row["marketprice"]), rates, rate_day(arrow.get(row["start_timestamp"]).to(timezone)))),
                    updated_at,
                    area_key,
                    row["start_timestamp"],
                )
                for row in rows
            ],
        )
        connection.execute("UPDATE price_datasets SET currency = ?, updated_at = ? WHERE area_key = ?", (EURO, updated_at, area_key))
    return len(rows)


async def convert_stored_prices(config: Config) -> None:
    """Convert prices that were stored in hryvnia before this conversion existed. Must run before new prices are stored."""
    for area_key, (first_day, last_day) in (await asyncio.to_thread(_stored_hryvnia_days, config)).items():
        rates = await get_rates(first_day, last_day, config)
        count = await asyncio.to_thread(_convert_stored_area, config, area_key, rates)
        logger.info(f"Converted {count} stored {area_key} prices from hryvnia to euros.")
