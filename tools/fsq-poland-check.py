#!/usr/bin/env python3
"""Is Foursquare OS Places a usable base index for Tropka?

Setup (once):
    pip install -U duckdb "huggingface_hub[cli]"
    hf auth login          # the dataset is gated: accept its terms on the HF page first

Run:
    python3 tools/fsq-poland-check.py

The first run scans the whole release for country = 'PL' and CACHES the result to
data/fsq-pl-<release>.parquet (~a few minutes, a fraction of the full 10 GB
because only 9 columns are read). Every later run reads that local file and
answers in seconds. Delete the cache file to re-download.

The first pass told us Warsaw has ~203k places but the ten biggest categories
were construction suppliers, car repair, ad agencies and law firms — a business
registry, not a leisure index. This version answers the question that actually
matters: how many of those places are things a person would WALK to.
"""

import os
import sys

import duckdb

RELEASE = "2026-08-11"
REPO = "hf://datasets/foursquare/fsq-os-places"
DIR = f"{REPO}/release/dt={RELEASE}/places/parquet"
CACHE = f"data/fsq-pl-{RELEASE}.parquet"

COLS = ("fsq_place_id, name, latitude, longitude, address, locality, "
        "date_closed, date_refreshed, tel, website, fsq_category_labels")

# The top-level branches of the FSQ taxonomy a walking app cares about.
LEISURE = ("Dining and Drinking", "Arts and Entertainment",
           "Landmarks and Outdoors", "Sports and Recreation")

WARSAW = "latitude between 52.05 and 52.42 and longitude between 20.75 and 21.35"

con = duckdb.connect()
con.execute("INSTALL httpfs; LOAD httpfs;")

if not os.path.exists(CACHE):
    token = os.environ.get("HF_TOKEN")
    if token:
        con.execute(f"CREATE SECRET hf (TYPE HUGGINGFACE, TOKEN '{token}')")
    else:
        con.execute("CREATE SECRET hf (TYPE HUGGINGFACE, PROVIDER credential_chain)")

    try:
        found = [r[0] for r in con.execute(
            f"select file from glob('{DIR}/*.parquet') order by 1").fetchall()]
    except Exception as e:
        sys.exit(f"could not list the release directory: {e}\n"
                 "if this is 401: accept the dataset terms on the HF page, then "
                 "run `hf auth login` (or export HF_TOKEN=...).")

    files = "[" + ", ".join(f"'{u}'" for u in found) + "]"
    os.makedirs("data", exist_ok=True)
    print(f"no cache yet — scanning {len(found)} files for country = 'PL', "
          "a few minutes, once")
    con.execute(f"""
        copy (select {COLS} from read_parquet({files}) where country = 'PL')
        to '{CACHE}' (format parquet)
    """)
    print(f"cached to {CACHE}\n")
else:
    print(f"reading cache {CACHE}\n")

con.execute(f"create view pl as select * from read_parquet('{CACHE}')")
con.execute(f"""
    create view wawa as
    select *,
           case when len(fsq_category_labels) > 0
                then split_part(fsq_category_labels[1], ' > ', 1) end as branch
    from pl where {WARSAW} and date_closed is null
""")

total = con.execute("select count(*) from wawa").fetchone()[0]
print(f"Warsaw, open places: {total}\n")

print("=== what kind of places these are (by top-level category) ===")
for branch, n in con.execute("""
    select coalesce(branch, '(no category)') as b, count(*) as n
    from wawa group by 1 order by n desc
""").fetchall():
    print(f"  {n:>7}  {100*n/total:>5.1f}%  {branch}")

print("\n=== inside the branches a walking app actually uses ===")
for branch in LEISURE:
    n = con.execute("select count(*) from wawa where branch = ?", [branch]).fetchone()[0]
    print(f"\n{branch}: {n}")
    for label, cnt in con.execute("""
        select split_part(fsq_category_labels[1], ' > ', 2) as leaf, count(*) as n
        from wawa where branch = ? group by 1 order by n desc limit 12
    """, [branch]).fetchall():
        print(f"    {cnt:>6}  {label or '(top level only)'}")

print("\n=== data quality on the leisure slice ===")
named, with_addr, with_web, with_tel, n = con.execute(f"""
    select count(*) filter (where name is not null and length(trim(name)) > 0),
           count(*) filter (where address is not null),
           count(*) filter (where website is not null),
           count(*) filter (where tel is not null),
           count(*)
    from wawa where branch in {LEISURE}
""").fetchone()
print(f"  of {n} leisure places: {named} named, {with_addr} with a street address, "
      f"{with_web} with a website, {with_tel} with a phone")

print("\n=== how fresh the records are (leisure slice) ===")
for pct, val in zip((0.1, 0.25, 0.5, 0.75, 0.9),
                    con.execute(f"""
        select quantile_cont(epoch(date_refreshed::timestamp),
                             [0.1, 0.25, 0.5, 0.75, 0.9])
        from wawa where branch in {LEISURE} and date_refreshed is not null
    """).fetchone()[0]):
    from datetime import datetime, timezone
    print(f"  {int(pct*100):>3}th percentile: "
          f"{datetime.fromtimestamp(val, timezone.utc).date()}")

print("\n=== leisure places surviving a freshness cutoff ===")
base = con.execute(f"""
    select count(*) from wawa where branch in {LEISURE}
""").fetchone()[0]
for year in (2026, 2025, 2024, 2022, 2020):
    n, food = con.execute(f"""
        select count(*),
               count(*) filter (where branch = 'Dining and Drinking')
        from wawa
        where branch in {LEISURE}
          and date_refreshed >= '{year}-01-01'
    """).fetchone()
    print(f"  refreshed since {year}-01-01: {n:>6} leisure "
          f"({100*n/base:>4.1f}%), of them {food} food and drink")

# The random sample showed company-registry entries ("Sp. z o.o.", a person's
# name in quotes) sitting in Dining and Drinking. Count how many rows survive a
# filter that only keeps something you could put in front of a user.
JUNK = (r"(sp\.? ?z ?o\.? ?o|s\.a\.|sp\.j\.|s\.c\.|spolka|spó[lł]ka"
        r"|p\.p\.h|f\.h\.u|z\.p\.h|przedsi[eę]biorstwo)")

print("\n=== presentable rows: fresh + addressed + not a company-registry name ===")
for year in (2026, 2025, 2024):
    n, food = con.execute(f"""
        select count(*),
               count(*) filter (where branch = 'Dining and Drinking')
        from wawa
        where branch in {LEISURE}
          and date_refreshed >= '{year}-01-01'
          and address is not null
          and not regexp_matches(lower(name), '{JUNK}')
    """).fetchone()
    print(f"  since {year}-01-01: {n:>6} leisure, of them {food} food and drink")

print("\n=== 15 random cafes/restaurants, to eyeball the names ===")
for name, addr, web in con.execute("""
    select name, address, website from (
        select * from wawa where branch = 'Dining and Drinking'
    ) order by random() limit 15
""").fetchall():
    print(f"  {name or '(unnamed)'}  |  {addr or '-'}  |  {web or '-'}")
