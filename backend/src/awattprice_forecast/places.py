"""Places whose weather matters for the prices, as latitude and longitude, and the market areas they belong to."""
from typing import NamedTuple

GERMANY = {
    "north_sea": (54.3, 7.0), "schleswig": (54.4, 9.1), "emsland": (52.9, 7.4), "hannover": (52.5, 9.6),
    "mecklenburg": (53.8, 12.6), "brandenburg": (52.2, 13.6), "sachsen_anhalt": (51.8, 11.6), "ruhr": (51.4, 7.0),
    "hessen": (50.2, 8.8), "franken": (49.6, 10.9), "stuttgart": (48.8, 9.3), "niederbayern": (48.6, 12.4),
}
AUSTRIA = {
    "at_weinviertel": (48.6, 16.7), "at_burgenland": (47.9, 16.9), "at_linz": (48.2, 14.3),
    "at_graz": (47.0, 15.4), "at_tirol": (47.2, 11.4), "at_kaernten": (46.6, 14.0),
}
NEIGHBOURS = {
    "x_denmark": (56.0, 9.0), "x_south_sweden": (56.5, 14.0), "x_netherlands": (52.6, 5.0), "x_belgium": (50.9, 4.0),
    "x_north_france": (49.5, 2.8), "x_west_france": (47.2, -0.8), "x_south_france": (44.2, 2.5),
    "x_poland": (53.5, 16.5), "x_poland_s": (51.0, 19.0), "x_czechia": (49.6, 15.5), "ch": (47.1, 7.6), "dk2": (55.5, 11.8),
}
IBERIA = {
    "es_galicia": (43.0, -7.8), "es_aragon": (41.6, -1.0), "es_castilla": (41.8, -4.5), "es_mancha": (39.2, -2.5),
    "es_andalucia": (37.5, -5.5), "es_extremadura": (39.0, -6.2),
    "pt_north": (41.2, -7.9), "pt_centre": (39.5, -8.4), "pt_alentejo": (38.0, -7.9),
}
ITALY = {
    "it_piemonte": (45.2, 8.5), "it_veneto": (45.4, 11.8), "it_toscana": (43.4, 11.2), "it_lazio": (41.8, 12.8),
    "it_puglia": (41.2, 15.8), "it_calabria": (38.9, 16.5), "it_sicilia": (37.6, 14.2), "it_sardegna": (40.1, 8.9),
}
SOUTH_EAST = {
    "bg_dobrudja": (43.5, 28.1), "bg_thrace": (42.2, 25.2),
    "ro_dobrogea": (44.5, 28.4), "ro_muntenia": (44.3, 25.5), "ro_transylvania": (46.5, 23.8),
    "rs_centre": (44.5, 20.7), "rs_banat": (45.0, 21.0),
    "gr_thessaly": (39.5, 22.3), "gr_evia": (38.3, 23.9), "gr_thrace": (41.0, 25.6), "gr_peloponnese": (37.5, 22.3),
    "me": (42.5, 19.2), "mk": (41.6, 21.7), "al": (41.2, 19.9),
    "hr_zagreb": (45.5, 16.4), "hr_dalmatia": (43.7, 16.3), "hu_west": (47.6, 17.5), "hu_east": (47.0, 21.0),
}
NORTH = {
    "se1": (66.5, 20.5), "se2": (63.4, 16.5), "se3": (58.9, 15.0),
    "no1": (60.5, 11.0), "no2": (58.7, 7.0), "no3": (63.5, 10.5), "no4": (68.0, 15.0), "no5": (60.7, 6.3),
    "fi_coast": (64.3, 24.8), "fi_south": (61.0, 25.0), "fi_ostrobothnia": (62.9, 22.2),
    "ee": (58.8, 25.0), "lv": (57.0, 24.5), "lt": (55.5, 22.5),
}
OTHERS = {
    "si": (46.1, 14.8), "sk": (48.4, 18.6),
    "ie_west": (53.3, -8.0), "ie_south": (52.2, -7.5), "ie_north": (54.7, -7.0),
    "ua_kyiv": (50.4, 30.5), "ua_south": (47.5, 34.0), "ua_west": (49.5, 24.5),
}
ALL = GERMANY | AUSTRIA | NEIGHBOURS | IBERIA | ITALY | SOUTH_EAST | NORTH | OTHERS

# Groups of neighbouring places that are averaged to one input each.
GROUPS = {
    "west": ("x_netherlands", "x_belgium", "x_north_france"),
    "north": ("x_denmark", "x_south_sweden"),
    "france": ("x_north_france", "x_west_france", "x_south_france"),
    "east": ("x_poland", "x_poland_s", "x_czechia"),
}


class Area(NamedTuple):
    """The places within a market area, and those in the whole region that shares its weather and its prices."""

    own: tuple[str, ...]
    around: tuple[str, ...]


def _places(*prefixes: str) -> tuple[str, ...]:
    return tuple(name for name in ALL if name.startswith(prefixes))


_CENTRE = (*GERMANY, "x_czechia", "x_netherlands", "x_belgium", "x_poland")
_IBERIA = (*IBERIA, "x_west_france", "x_south_france")
_ITALY = (*ITALY, "x_south_france")
_SOUTH_EAST = tuple(SOUTH_EAST)
_NORTH = (*NORTH, "x_south_sweden")
_IRELAND = _places("ie_")

# Every market area that gets a forecast, with its key in the API.
AREAS = {
    "DE-LU": Area(tuple(GERMANY), _CENTRE), "AT": Area(tuple(AUSTRIA), _CENTRE), "CH": Area(("ch",), _CENTRE),
    "FR": Area(GROUPS["france"], _CENTRE), "BE": Area(("x_belgium",), _CENTRE), "NL": Area(("x_netherlands",), _CENTRE),
    "CZ": Area(("x_czechia",), _CENTRE), "PL": Area(("x_poland", "x_poland_s"), _CENTRE),
    "DK1": Area(("x_denmark",), _CENTRE), "DK2": Area(("dk2",), _CENTRE),
    "ES": Area(_places("es_"), _IBERIA), "PT": Area(_places("pt_"), _IBERIA), "IE(SEM)": Area(_IRELAND, _IRELAND),
    "IT-North": Area(("it_piemonte", "it_veneto"), _ITALY), "IT-Centre-North": Area(("it_toscana",), _ITALY),
    "IT-Centre-South": Area(("it_lazio",), _ITALY), "IT-South": Area(("it_puglia",), _ITALY),
    "IT-Calabria": Area(("it_calabria",), _ITALY), "IT-Sicily": Area(("it_sicilia",), _ITALY), "IT-Sardinia": Area(("it_sardegna",), _ITALY),
    "SI": Area(("si",), _SOUTH_EAST), "HR": Area(_places("hr_"), _SOUTH_EAST), "HU": Area(_places("hu_"), _SOUTH_EAST),
    "SK": Area(("sk",), _SOUTH_EAST), "RS": Area(_places("rs_"), _SOUTH_EAST), "ME": Area(("me",), _SOUTH_EAST),
    "MK": Area(("mk",), _SOUTH_EAST), "AL": Area(("al",), _SOUTH_EAST), "GR": Area(_places("gr_"), _SOUTH_EAST),
    "BG": Area(_places("bg_"), _SOUTH_EAST), "RO": Area(_places("ro_"), _SOUTH_EAST), "UA-IPS": Area(_places("ua_"), _SOUTH_EAST),
    "EE": Area(("ee",), _NORTH), "LV": Area(("lv",), _NORTH), "LT": Area(("lt",), _NORTH), "FI": Area(_places("fi_"), _NORTH),
    "SE1": Area(("se1",), _NORTH), "SE2": Area(("se2",), _NORTH), "SE3": Area(("se3",), _NORTH), "SE4": Area(("x_south_sweden",), _NORTH),
    "NO1": Area(("no1",), _NORTH), "NO2": Area(("no2",), _NORTH), "NO3": Area(("no3",), _NORTH), "NO4": Area(("no4",), _NORTH),
    "NO5": Area(("no5",), _NORTH),
}
