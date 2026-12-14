#!/usr/bin/env python3
"""The same measurement as fsq-poland-check.py, but for OpenStreetMap.

Why: Foursquare OS Places has the volume but its rows are company-registry
grade — "Sp. z o.o." entries inside Dining and Drinking, half the leisure
records not verified since 2019. OSM POIs are named and maintained by people
who walk past them, so the question is whether OSM trades volume for rows we
can actually show a user.

Setup:
    pip install -U duckdb
    # ~330 MB one-time download, cached in data/
    curl -O --output-dir data \\
      https://download.geofabrik.de/europe/poland/mazowieckie-latest.osm.pbf

Run:
    python3 tools/osm-warsaw-check.py

Reads the .pbf through duckdb's spatial extension (GDAL's OSM driver). That
driver puts name/geometry in columns but leaves every other tag inside a single
`other_tags` hstore string, so amenity/tourism/opening_hours are pulled out with
regexp rather than read as columns. Ugly, but it avoids installing osmium.
"""

import os
import sys

import duckdb

PBF = "data/mazowieckie-latest.osm.pbf"
WARSAW = (20.75, 52.05, 21.35, 52.42)  # lng0, lat0, lng1, lat1

if not os.path.exists(PBF):
    sys.exit(f"missing {PBF}\n"
             "download it first (~330 MB, once):\n"
             "  mkdir -p data && curl -O --output-dir data \\\n"
             "    https://download.geofabrik.de/europe/poland/"
             "mazowieckie-latest.osm.pbf")

con = duckdb.connect()
con.execute("INSTALL spatial; LOAD spatial;")


def tag(key):
    """Pull one tag out of GDAL's other_tags hstore string."""
    return (f"""regexp_extract(other_tags, '"{key}"=>"([^"]*)"', 1)""")


lng0, lat0, lng1, lat1 = WARSAW
con.execute(f"""
    create table poi as
    select name,
           {tag('amenity')}       as amenity,
           {tag('shop')}          as shop,
           {tag('tourism')}       as tourism,
           {tag('leisure')}       as leisure,
           {tag('historic')}      as historic,
           {tag('opening_hours')} as hours,
           {tag('website')}       as website,
           {tag('addr:street')}   as street,
           {tag('addr:housenumber')} as housenumber,
           {tag('check_date:opening_hours')} as hours_checked
    from st_read('{PBF}', layer='points')
    where st_x(geom) between {lng0} and {lng1}
      and st_y(geom) between {lat0} and {lat1}
""")

print(f"OSM points inside the Warsaw box: "
      f"{con.execute('select count(*) from poi').fetchone()[0]}\n")

GROUPS = {
    "Cafe":       "amenity = 'cafe'",
    "Restaurant": "amenity = 'restaurant'",
    "Bar / pub":  "amenity in ('bar', 'pub')",
    "Fast food":  "amenity = 'fast_food'",
    "Bakery":     "shop = 'bakery'",
    "Museum":     "tourism = 'museum'",
    "Gallery":    "tourism = 'gallery'",
    "Attraction": "tourism in ('attraction', 'artwork', 'viewpoint')",
    "Park":       "leisure in ('park', 'garden')",
    "Historic":   "historic <> ''",
}

print(f"{'category':<12} {'total':>7} {'named':>7} {'hours':>7} {'hours %':>8} "
      f"{'address':>8} {'site':>6} {'checked':>8}")
tot = named_t = hours_t = 0
for label, cond in GROUPS.items():
    n, named, hours, addr, site, checked = con.execute(f"""
        select count(*),
               count(*) filter (where name <> ''),
               count(*) filter (where hours <> ''),
               count(*) filter (where street <> '' and housenumber <> ''),
               count(*) filter (where website <> ''),
               count(*) filter (where hours_checked <> '')
        from poi where {cond}
    """).fetchone()
    tot += n
    named_t += named
    hours_t += hours
    pct = f"{100*hours/n:.1f}%" if n else "-"
    print(f"{label:<12} {n:>7} {named:>7} {hours:>7} {pct:>8} "
          f"{addr:>8} {site:>6} {checked:>8}")

print(f"\ntotal across these categories: {tot}, named {named_t}, "
      f"with hours {hours_t} ({100*hours_t/tot:.1f}%)" if tot else "")

print("\n=== 15 random cafes/restaurants, to compare name quality with FSQ ===")
for name, street, hn, hours in con.execute("""
    select name, street, housenumber, hours from (
        select * from poi where amenity in ('cafe', 'restaurant') and name <> ''
    ) order by random() limit 15
""").fetchall():
    addr = f"{street} {hn}".strip() or "-"
    print(f"  {name}  |  {addr}  |  {hours or '-'}")

print("\n=== unnamed POIs, which we cannot show at all ===")
for label, cond in (("cafe/restaurant", "amenity in ('cafe','restaurant')"),
                    ("park/garden", "leisure in ('park','garden')")):
    n, unnamed = con.execute(f"""
        select count(*), count(*) filter (where name = '')
        from poi where {cond}
    """).fetchone()
    print(f"  {label}: {unnamed} of {n} have no name")
