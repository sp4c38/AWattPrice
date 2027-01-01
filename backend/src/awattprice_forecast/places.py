"""Places whose weather matters for the prices, as latitude and longitude."""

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
    "x_poland": (53.5, 16.5), "x_poland_s": (51.0, 19.0), "x_czechia": (49.6, 15.5),
}
ALL = GERMANY | AUSTRIA | NEIGHBOURS

# Groups of neighbouring places that are averaged to one input each.
GROUPS = {
    "west": ("x_netherlands", "x_belgium", "x_north_france"),
    "north": ("x_denmark", "x_south_sweden"),
    "france": ("x_north_france", "x_west_france", "x_south_france"),
    "east": ("x_poland", "x_poland_s", "x_czechia"),
}
