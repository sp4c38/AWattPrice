"""One model for all market areas. It learns how the price differs from the recent cost curve."""
import lightgbm as lgb
import numpy as np
import pandas as pd

NOT_INPUTS = {"time", "day", "price", "base", "area"}
HALF_LIFE_DAYS = 250
SEEDS = 2
TREES = 1500
PARAMETERS = {
    "objective": "l1", "learning_rate": 0.03, "num_leaves": 63, "min_data_in_leaf": 40, "bagging_fraction": 0.8, "bagging_freq": 1,
    "feature_fraction": 0.5, "lambda_l2": 5.0, "max_bin": 127, "verbose": -1,
}


def _scale(table: pd.DataFrame) -> np.ndarray:
    """Makes areas and times with calm and with jumpy prices comparable."""
    return table.spread.to_numpy(float).clip(min=8) ** 0.5


class PriceModel:
    def __init__(self, areas: list[str], jobs: int = 2, seeds: int = SEEDS):
        self.areas, self.jobs, self.seeds = areas, jobs, seeds
        self.boosters = []

    def _fill(self, matrix: np.ndarray, table: pd.DataFrame) -> None:
        matrix[:, :-1] = table[self.names].to_numpy("float32")
        matrix[:, -1] = pd.Categorical(table.area, categories=self.areas).codes

    def fit(self, tables: list[pd.DataFrame], trees: int = TREES) -> "PriceModel":
        """Train with the tables of all areas. Empties the list on the way, so that they aren't in the memory twice."""
        self.names = [name for name in tables[0].columns if name not in NOT_INPUTS]
        last_day = max(table.day.max() for table in tables)
        matrix = np.empty((sum(map(len, tables)), len(self.names) + 1), "float32")
        targets, weights = [], []
        start = 0
        while tables:
            table = tables.pop(0)
            self._fill(matrix[start:start + len(table)], table)
            start += len(table)
            targets.append((table.price - table.base).to_numpy() / _scale(table))
            weights.append(0.5 ** ((last_day - table.day).dt.days.to_numpy() / HALF_LIFE_DAYS))
        del table

        parameters = {**PARAMETERS, "num_threads": self.jobs}
        data = lgb.Dataset(matrix, np.concatenate(targets), weight=np.concatenate(weights), categorical_feature=[len(self.names)], params=parameters).construct()
        del matrix
        for seed in range(self.seeds):
            self.boosters.append(lgb.train({**parameters, "seed": seed}, data, trees))
        return self

    def predict(self, table: pd.DataFrame) -> np.ndarray:
        matrix = np.empty((len(table), len(self.names) + 1), "float32")
        self._fill(matrix, table)
        return np.mean([booster.predict(matrix, num_threads=self.jobs) for booster in self.boosters], axis=0) * _scale(table) + table.base.to_numpy()
