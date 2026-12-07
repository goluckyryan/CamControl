#!/usr/bin/env python3
"""The hours and days a session is allowed to take frames.

usage: active_window.py describe HOURS DAYS
       active_window.py state    HOURS DAYS [EPOCH]

HOURS  "05-19", "5:30-19:00", "19-05" (overnight), or "" / "all" for the
       whole day. Start is included, end is not: 05-19 shoots at 05:00:00
       and not at 19:00:00. 24 is allowed as an end ("18-24").
DAYS   "mon-fri", "weekdays", "weekend", "mon,wed,fri", "fri-mon", "1-5"
       (1 = Monday ... 7 = Sunday), or "" / "all" for every day. An
       overnight window belongs to the day it starts on: 19-05 on Fri runs
       Friday 19:00 to Saturday 05:00.

describe  prints the normalized window ("05:00-19:00 Mon-Fri"), or "always"
          when neither limits anything. A spec that cannot be read prints the
          reason and exits 1, so the caller can die at startup or warn from
          the console with the same words.
state     prints "open <epoch it closes>" or "closed <epoch it opens>", for
          EPOCH (default now). Local time, so a DST change moves the epoch and
          not the wall-clock hour.
"""
import datetime as dt
import re
import sys
import time

DAY_NAMES = ["mon", "tue", "wed", "thu", "fri", "sat", "sun"]
DAY_LABEL = ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"]


class SpecError(Exception):
    pass


def parse_hours(spec):
    """(start_min, end_min), end may be 1440; None = the whole day."""
    s = spec.strip().lower()
    if s in ("", "all", "always", "any"):
        return None
    m = re.fullmatch(r"(\d{1,2})(?::(\d{2}))?-(\d{1,2})(?::(\d{2}))?", s)
    if not m:
        raise SpecError(f"cannot read hours '{spec}': use START-END in 24 h time, e.g. 05-19 or 5:30-19:00 (or 'all')")
    sh, sm, eh, em = int(m[1]), int(m[2] or 0), int(m[3]), int(m[4] or 0)
    if sh > 23 or sm > 59 or em > 59 or eh > 24 or (eh == 24 and em):
        raise SpecError(f"hours '{spec}' is not a time of day: hours 0..23 (24 only as an end), minutes 0..59")
    start, end = sh * 60 + sm, eh * 60 + em
    if start == end % 1440 and not (start == 0 and end == 1440):
        raise SpecError(f"hours '{spec}' starts and ends at the same time; use 'all' for the whole day")
    if start == 0 and end == 1440:
        return None
    return start, end


def day_index(tok):
    t = tok.strip().lower()
    if t.isdigit():
        n = int(t)
        if 0 <= n <= 7:
            return (n - 1) % 7          # 1 = Mon ... 7 (or 0) = Sun
    for i, name in enumerate(DAY_NAMES):
        if len(t) >= 3 and dt.date(2024, 1, 1 + i).strftime("%A").lower().startswith(t):
            return i                    # 2024-01-01 was a Monday
    raise SpecError(f"cannot read day '{tok}': use mon..sun, or 1..7 with 1 = Monday")


def parse_days(spec):
    """A set of weekday indexes, Monday = 0; None = every day."""
    s = spec.strip().lower()
    if s in ("", "all", "always", "any", "every", "daily"):
        return None
    days = set()
    for part in s.split(","):
        part = part.strip()
        if part in ("weekdays", "workdays"):
            days |= {0, 1, 2, 3, 4}
        elif part in ("weekend", "weekends"):
            days |= {5, 6}
        elif "-" in part:
            a, b = (day_index(x) for x in part.split("-", 1))
            i = a
            while True:                 # fri-mon wraps through the weekend
                days.add(i)
                if i == b:
                    break
                i = (i + 1) % 7
        else:
            days.add(day_index(part))
    if not days:
        raise SpecError(f"days '{spec}' names no day")
    return None if len(days) == 7 else days


def fmt_min(m):
    return f"{m // 60:02d}:{m % 60:02d}"


def describe_days(days):
    if days is None:
        return "every day"
    # Runs of consecutive days around the week, so Mon,Tue,Wed,Fri reads
    # "Mon-Wed,Fri" and Sat,Sun,Mon reads "Sat-Mon". Start at a day whose
    # day before is not in the set; there is one, since not all seven are.
    first = min(d for d in days if (d - 1) % 7 not in days)
    order = [(first + k) % 7 for k in range(7)]
    out, run = [], []
    for d in order + [None]:
        if d is not None and d in days:
            run.append(d)
            continue
        if run:
            a, b = DAY_LABEL[run[0]], DAY_LABEL[run[-1]]
            out.append(a if len(run) == 1 else f"{a},{b}" if len(run) == 2 else f"{a}-{b}")
            run = []
    return ",".join(out)


def describe(hours, days):
    if hours is None and days is None:
        return "always"
    h = "all day" if hours is None else f"{fmt_min(hours[0])}-{fmt_min(hours[1])}"
    return f"{h} {describe_days(days)}"


def windows(hours, days, around):
    """Every window from yesterday to eight days on, merged where they touch."""
    start_m, end_m = hours if hours is not None else (0, 1440)
    base = dt.datetime.fromtimestamp(around).date()
    spans = []
    for k in range(-1, 9):
        d = base + dt.timedelta(days=k)
        if days is not None and d.weekday() not in days:
            continue
        s = dt.datetime.combine(d, dt.time()) + dt.timedelta(minutes=start_m)
        e_day = d if end_m > start_m else d + dt.timedelta(days=1)
        e = dt.datetime.combine(e_day, dt.time()) + dt.timedelta(minutes=end_m)
        # A naive datetime's timestamp() goes through mktime, i.e. local time.
        spans.append([int(s.timestamp()), int(e.timestamp())])
    spans.sort()
    merged = []
    for s, e in spans:
        if merged and s <= merged[-1][1]:
            merged[-1][1] = max(merged[-1][1], e)
        else:
            merged.append([s, e])
    return merged


def state(hours, days, now):
    for s, e in windows(hours, days, now):
        if s <= now < e:
            return "open", e
        if s > now:
            return "closed", s
    # Cannot happen with at least one day a week inside a ten-day horizon.
    raise SpecError("no window in the next week")


def main(argv):
    if len(argv) < 3 or argv[0] in ("-h", "-help"):
        print(__doc__.strip())
        return 0 if argv[:1] in (["-h"], ["-help"]) else 2
    cmd, hspec, dspec = argv[0], argv[1], argv[2]
    try:
        hours, days = parse_hours(hspec), parse_days(dspec)
        if cmd == "describe":
            print(describe(hours, days))
        elif cmd == "state":
            if hours is None and days is None:
                raise SpecError("no window set: always open")
            now = int(argv[3]) if len(argv) > 3 else int(time.time())
            st, edge = state(hours, days, now)
            print(st, edge)
        else:
            print(f"unknown command '{cmd}' (describe or state)")
            return 2
    except SpecError as e:
        print(e)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
