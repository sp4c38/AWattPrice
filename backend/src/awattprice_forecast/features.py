"""Turns prices, weather and generation into the inputs of the model.

Every input of a day only uses what is known as soon as the prices of the day before are published.
"""
import lightgbm as lgb
import numpy as np
import pandas as pd
from sklearn.linear_model import RidgeCV
from sklearn.pipeline import make_pipeline
from sklearn.preprocessing import StandardScaler

from awattprice_forecast import places

TIMEZONE = "Europe/Berlin"
# The weather archive starts here.
FIRST_HOUR = pd.Timestamp("2024-03-04", tz="UTC")
# Generation and demand are published several days late.
GENERATION_DELAY = pd.Timedelta(days=5)
ONE_DAY = pd.Timedelta(days=1)
# So many days before a forecast are needed to see what the cost curve got wrong lately.
MISS_DAYS = 9
# The prices of these areas say the most about the next day in the others.
PRICE_NEIGHBOURS = ["DE-LU", "AT", "HU", "SI", "CZ", "FR", "ES", "IT-North", "GR", "RO", "PL", "LT", "FI", "SE3", "NO2"]
EASTER = {2023: "04-09", 2024: "03-31", 2025: "04-20", 2026: "04-05", 2027: "03-28", 2028: "04-16", 2029: "04-01", 2030: "04-21", 2031: "04-13", 2032: "03-28"}


def holiday_share(first_year: int, last_year: int) -> pd.Series:
    """Share of the German population that has a public holiday, for every day."""
    share = pd.Series(0.0, index=pd.date_range(f"{first_year}-01-01", f"{last_year}-12-31"))
    for year in range(first_year, last_year + 1):
        easter = pd.Timestamp(f"{year}-{EASTER[year]}")
        days = {f"{year}-01-01": 1, f"{year}-05-01": 1, f"{year}-10-03": 1, f"{year}-12-25": 1, f"{year}-12-26": 1,
                easter - 2 * ONE_DAY: 1, easter + ONE_DAY: 1, easter + 39 * ONE_DAY: 1, easter + 50 * ONE_DAY: 1,
                easter + 60 * ONE_DAY: 0.65, f"{year}-01-06": 0.32, f"{year}-10-31": 0.25, f"{year}-11-01": 0.6,
                f"{year}-12-24": 0.6, f"{year}-12-31": 0.6}
        for day, value in days.items():
            share[pd.Timestamp(day)] = value
    return share


def calendar(index: pd.DatetimeIndex) -> pd.DataFrame:
    local = index.tz_convert(TIMEZONE)
    day = local.normalize().tz_localize(None)
    holidays = holiday_share(day[0].year - 1, day[-1].year + 1)
    return pd.DataFrame({
        "h": local.hour, "dow": day.day_of_week,
        "season_sin": np.sin(2 * np.pi * day.day_of_year / 365), "season_cos": np.cos(2 * np.pi * day.day_of_year / 365),
        "holiday": holidays.reindex(day).to_numpy(), "holiday_before": holidays.reindex(day - ONE_DAY).to_numpy(),
        "holiday_after": holidays.reindex(day + ONE_DAY).to_numpy(),
    }, index=index)


def turbine_output(wind_kmh):
    """Rough share of its full output that a wind turbine delivers."""
    speed = wind_kmh / 3.6
    return ((speed.clip(3, 12.5) ** 3 - 27) / (12.5**3 - 27)).where(speed < 25, 0)


def hourly_weather(raw: pd.DataFrame) -> pd.DataFrame:
    """Three-hourly ECMWF values (columns like `u|hannover`) to hourly wind output, radiation and temperature."""
    raw = raw[~raw.index.duplicated(keep="last")].sort_index()
    hours = pd.date_range(raw.index[0], raw.index[-1], freq="h")
    out = {}
    for place in places.ALL:
        speed = np.hypot(raw[f"u|{place}"], raw[f"v|{place}"]) * 3.6
        out[f"wind_{place}"] = turbine_output(speed.reindex(hours).interpolate(limit=6))
        out[f"temp_{place}"] = raw[f"temp|{place}"].reindex(hours).interpolate(limit=6)
        # Radiation is the average of the three hours before, so it belongs to the hour in the middle, which starts two hours earlier.
        sun = raw[f"sun|{place}"]
        sun.index = sun.index - pd.Timedelta(hours=2)
        out[f"sun_{place}"] = sun.reindex(hours.union(sun.index)).interpolate(limit=6).reindex(hours)
    return pd.DataFrame(out).astype("float32")


def estimate_generation(weather: pd.DataFrame, real: pd.DataFrame, names, months) -> pd.DataFrame:
    """Expected wind, solar and demand of a country in GW.

    Every month is estimated by models that only saw the time before, like in real use. Only the time before the first
    month is estimated by models trained on other parts of it.
    """
    dates = calendar(weather.index)
    years = pd.Series((weather.index - weather.index[0]).days / 365, weather.index)
    wind, sun, temp = (weather[[f"{kind}_{place}" for place in names]] for kind in ("wind", "sun", "temp"))
    mean_sun, mean_temp = sun.mean(axis=1), temp.mean(axis=1)
    hour = pd.get_dummies(dates.h, prefix="h").astype(float)
    inputs = {
        "wind": wind.assign(trend=years * wind.mean(axis=1)),
        "solar": pd.concat([
            sun, sun.mul(dates.season_cos, axis=0).add_suffix("_season"), (mean_sun * years).rename("trend"), (mean_sun * mean_temp).rename("heat"),
            hour.mul(mean_sun, axis=0), hour.mul(mean_sun * dates.season_cos, axis=0).add_suffix("_season"),
        ], axis=1),
        "load": pd.concat([
            dates, mean_temp.rename("temp"), mean_temp.rolling(24, min_periods=1).mean().rename("temp_day"), mean_sun.rename("sun"),
            wind.mean(axis=1).rename("wind"),
        ], axis=1),
    }
    out = pd.DataFrame(index=weather.index, columns=list(inputs), dtype=float)
    early = weather.index < months[0]
    block = (np.arange(len(weather)) // (24 * 9)) % 3

    for kind, x in inputs.items():
        y = real[kind].reindex(x.index)
        complete = x.notna().all(axis=1)

        def fit(rows):
            rows = rows & complete & y.notna()
            if kind == "load":
                model = lgb.LGBMRegressor(n_estimators=300, learning_rate=0.05, num_leaves=31, min_child_samples=30, verbose=-1, n_jobs=1)
            else:
                model = make_pipeline(StandardScaler(), RidgeCV(np.logspace(0, 4, 9)))
            return model.fit(x[rows], y[rows])

        def fill(rows, model):
            rows = rows & complete
            if rows.any():
                out.loc[rows, kind] = model.predict(x[rows])

        for part in range(3):
            fill(early & (block == part), fit(early & (block != part)))
        for start, end in zip(months, [*months[1:], x.index[-1] + pd.Timedelta(hours=1)]):
            fill((x.index >= start) & (x.index < end), fit(x.index < start - GENERATION_DELAY))

    out["solar"] = out.solar.clip(lower=0).where(mean_sun > 0, 0)
    out["wind"] = out.wind.clip(lower=0)
    return out.assign(residual=out.load - out.wind - out.solar)


def cost_curve(table: pd.DataFrame, days: int, hour_width=None, width=0.35, first_day=None) -> np.ndarray:
    """The price the last `days` days suggest for the expected residual load.

    It is a locally weighted line through the recent pairs of residual load and price. With `hour_width`, similar times
    of the day count more. Days before `first_day` are left out.
    """
    result = np.full(len(table), np.nan)
    day, hour, residual, price = (table[name].to_numpy() for name in ("day", "h", "residual", "price"))

    for today in np.unique(day if first_day is None else day[day >= np.datetime64(first_day)]):
        now = day == today
        past = (day < today) & (day >= today - np.timedelta64(days, "D")) & ~np.isnan(price) & ~np.isnan(residual)
        if past.sum() < 24 * min(days, 7) * 0.7:
            continue
        x, y = residual[past], price[past]
        age = (today - day[past]) / np.timedelta64(1, "D")
        recent = 0.5 ** (age / (days / 2))
        scale = max(np.std(x) * width, 1.5)
        weight = np.exp(-0.5 * ((residual[now][:, None] - x[None]) / scale) ** 2) * recent + 1e-9 * recent
        if hour_width:
            gap = np.abs(hour[now][:, None] - hour[past][None])
            weight = weight * np.exp(-0.5 * (np.minimum(gap, 24 - gap) / hour_width) ** 2)
        total = weight.sum(1)
        mean_x, mean_y = (weight * x).sum(1) / total, (weight * y).sum(1) / total
        covariance = (weight * (x - mean_x[:, None]) * (y - mean_y[:, None])).sum(1)
        variance = (weight * (x - mean_x[:, None]) ** 2).sum(1)
        result[now] = mean_y + np.clip(covariance / (variance + total * 0.5), -2, 12) * (residual[now] - mean_x)
    return result


class DayLookup:
    """Looks up values of earlier days for every row of a table."""

    def __init__(self, table: pd.DataFrame):
        self.day, self.hour = table.day, table.h

    def same_hour(self, grid: pd.DataFrame, days_before: int) -> np.ndarray:
        return grid.stack().reindex(pd.MultiIndex.from_arrays([self.day - days_before * ONE_DAY, self.hour])).to_numpy()

    def whole_day(self, values: pd.Series, days_before: int) -> np.ndarray:
        return values.reindex(self.day - days_before * ONE_DAY).to_numpy()


def _grid(table: pd.DataFrame, name: str) -> pd.DataFrame:
    return table.pivot_table(index="day", columns="h", values=name).asfreq("D").interpolate(axis=1)


def shared_inputs(weather: pd.DataFrame, real: dict, months) -> pd.DataFrame:
    """The inputs that are the same for all countries: weather, calendar, and the expected residual load."""
    table = calendar(weather.index)
    table["residual"] = 0.0
    for country, names in (("de", places.GERMANY), ("at", places.AUSTRIA)):
        estimate = estimate_generation(weather, real[country], names, months)
        table = table.join(estimate.add_prefix(f"{country}_"))
        table["residual"] += estimate.residual
    table["day"] = table.index.tz_convert(TIMEZONE).normalize().tz_localize(None)
    day = table.day
    look = DayLookup(table)
    residual = _grid(table, "residual")

    for days in (1, 2, 7):
        table[f"residual_change_{days}"] = table.residual - look.same_hour(residual, days)
    table["residual_vs_week"] = table.residual - look.same_hour(residual.rolling(7, min_periods=6).mean(), 1)
    for shift in (-3, -1, 1, 3):
        table[f"residual_h{shift:+}"] = table.residual.shift(-shift)
    for name, values in {"mean": residual.mean(axis=1), "min": residual.min(axis=1), "max": residual.max(axis=1)}.items():
        table[f"residual_day_{name}"] = day.map(values)
        table[f"residual_day_{name}_change"] = table[f"residual_day_{name}"] - look.whole_day(values, 1)
    table["residual_rank"] = table.groupby("day").residual.rank(pct=True)
    table["temp"] = weather[[f"temp_{place}" for place in places.GERMANY]].mean(axis=1)

    for group, names in places.GROUPS.items():
        for kind in ("wind", "sun"):
            table[f"{kind}_{group}"] = weather[[f"{kind}_{place}" for place in names]].mean(axis=1)
        table[f"wind_{group}_day"] = day.map(table.groupby("day")[f"wind_{group}"].mean())
        table[f"temp_{group}_day"] = day.map(weather[[f"temp_{place}" for place in names]].mean(axis=1).groupby(day).mean())
    return table


def local_weather(weather: pd.DataFrame, day: pd.Series, area: str) -> pd.DataFrame:
    """The weather within a market area and in the region around it, also compared to the days before."""
    out = {}
    for tag, names in places.AREAS[area]._asdict().items():
        for kind in ("wind", "sun", "temp"):
            values = weather[[f"{kind}_{place}" for place in names]].mean(axis=1)
            daily = values.groupby(day).mean()
            out[f"{tag}_{kind}"] = values
            out[f"{tag}_{kind}_day"] = day.map(daily)
            out[f"{tag}_{kind}_day_change"] = day.map(daily - daily.shift(1))
            out[f"{tag}_{kind}_day_week"] = day.map(daily - daily.rolling(7, min_periods=5).mean().shift(1))
    return pd.DataFrame(out)


def area_table(shared: pd.DataFrame, weather: pd.DataFrame, price: pd.Series, area: str, forecast=None) -> pd.DataFrame:
    """Adds the inputs from the prices and the weather of one market area.

    :param forecast: The hours to predict. Without them, all hours with a price are returned. With them, only these
        hours are needed, so the older ones are left out to save time.
    """
    table = shared.join(price.rename("price")).join(local_weather(weather.loc[shared.index], shared.day, area))
    look = DayLookup(table)
    prices = _grid(table, "price")
    week = prices.rolling(7, min_periods=6)

    for days in (1, 2, 7):
        table[f"price_{days}"] = look.same_hour(prices, days)
    table["price_week"] = look.same_hour(week.mean(), 1)
    for name, values in {"mean": prices.mean(axis=1), "min": prices.min(axis=1), "max": prices.max(axis=1), "last": prices[23]}.items():
        table[f"day1_{name}"] = look.whole_day(values, 1)
    table["level"] = look.whole_day(prices.mean(axis=1).rolling(7, min_periods=6).mean(), 1)
    table["spread"] = look.whole_day(prices.std(axis=1).rolling(7, min_periods=6).mean(), 1)

    first_day = None if forecast is None else table.day[forecast[0]] - MISS_DAYS * ONE_DAY
    for days in (5, 10, 28):
        table[f"curve_{days}"] = cost_curve(table, days, first_day=first_day)
    for days in (10, 28):
        table[f"curve_hour_{days}"] = cost_curve(table, days, hour_width=3, width=0.5, first_day=first_day)
    table["base"] = table[["curve_10", "curve_hour_10"]].mean(axis=1)

    # What the curve got wrong during the last days shows what it doesn't know, like plants that are out of order.
    miss = (table.price - table.base).groupby([table.day, table.h]).mean().unstack().asfreq("D")
    for days in (1, 2):
        table[f"miss_{days}"] = look.same_hour(miss, days)
    table["miss_week"] = look.same_hour(miss.rolling(7, min_periods=4).mean(), 1)
    table["miss_day"] = look.whole_day(miss.mean(axis=1), 1)
    table["miss_late"] = look.whole_day(miss[[18, 19, 20, 21, 22, 23]].mean(axis=1), 1)

    complete = table[["level", "spread", "price_1", "base", "curve_28", "residual"]].notna().all(axis=1)
    wanted = table.price.notna() if forecast is None else table.index.isin(forecast)
    table = table[complete & wanted]
    # Half the memory, and still far more exact than the data.
    small = {name: "float32" for name in table.select_dtypes("number") if name not in ("h", "price", "base")}
    return table.astype(small).assign(area=area).rename_axis("time").reset_index()


def add_neighbours(tables: list[pd.DataFrame]) -> list[pd.DataFrame]:
    """Adds what the other areas paid on the day before, compared to the area itself.

    Needs the tables of all areas, and replaces them in the list one by one, so that they aren't in the memory twice.
    """
    names = ("price_1", "day1_mean", "miss_day")
    neighbours = [table[["area", "day", "h", *names]] for table in tables if table.area.iloc[0] in PRICE_NEIGHBOURS]
    grids = {name: pd.concat(neighbours).pivot_table(index=["day", "h"], columns="area", values=name).reindex(columns=PRICE_NEIGHBOURS) for name in names}
    for position, table in enumerate(tables):
        rows = pd.MultiIndex.from_arrays([table.day, table.h])
        new = {}
        for name, grid in grids.items():
            values = grid.reindex(rows)
            own = 0 if name == "miss_day" else table[name].to_numpy()
            for area in PRICE_NEIGHBOURS:
                new[f"{name}_{area}"] = (values[area].to_numpy() - own).astype("float32")
        tables[position] = pd.concat([table, pd.DataFrame(new, index=table.index)], axis=1)
    return tables
