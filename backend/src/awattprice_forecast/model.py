"""One model for all market areas. It learns how the price differs from the recent cost curve."""
import lightgbm as lgb
import numpy as np
import pandas as pd

NOT_INPUTS = {"time", "day", "price", "base"}
HALF_LIFE_DAYS = 250
SEEDS = 2


def inputs(table: pd.DataFrame) -> list[str]:
    return [name for name in table.columns if name not in NOT_INPUTS]


def _scale(table: pd.DataFrame) -> pd.Series:
    """Makes areas and times with calm and with jumpy prices comparable."""
    return table.spread.clip(lower=8) ** 0.5


class PriceModel:
    def __init__(self, areas: list[str], jobs: int = 2, seeds: int = SEEDS):
        self.areas, self.jobs, self.seeds = areas, jobs, seeds
        self.boosters = []

    def _prepare(self, table: pd.DataFrame) -> pd.DataFrame:
        return table[self.names].assign(area=pd.Categorical(table.area, categories=self.areas))

    def fit(self, table: pd.DataFrame) -> "PriceModel":
        self.names = inputs(table)
        age = (table.day.max() - table.day).dt.days
        x, y = self._prepare(table), (table.price - table.base) / _scale(table)
        for seed in range(self.seeds):
            self.boosters.append(lgb.LGBMRegressor(
                objective="l1", n_estimators=1500, learning_rate=0.03, num_leaves=63, min_child_samples=40, subsample=0.8, subsample_freq=1,
                colsample_bytree=0.5, reg_lambda=5.0, max_bin=127, verbose=-1, n_jobs=self.jobs, random_state=seed,
            ).fit(x, y, 0.5 ** (age / HALF_LIFE_DAYS)))
        return self

    def predict(self, table: pd.DataFrame) -> np.ndarray:
        x = self._prepare(table)
        return np.mean([booster.predict(x) for booster in self.boosters], axis=0) * _scale(table).to_numpy() + table.base.to_numpy()
