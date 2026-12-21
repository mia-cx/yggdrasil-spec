"""Publish completed Tuya meter hours for Antheia, independently of LAN polling."""

import json
import os
from datetime import datetime, timedelta
from decimal import Decimal
from pathlib import Path
from zoneinfo import ZoneInfo

ZONE = ZoneInfo("Europe/Amsterdam")
FIRST_HOUR = datetime(2026, 12, 21, 23, tzinfo=ZONE)  # Outlet moved to Antheia.
HOUR = timedelta(hours=1)
FORMAT = "%Y%m%d%H"
MAX_HOURLY_KWH = 4  # 16 A socket at up to 250 V.


def meter_hours(cloud, device, now):
    """Recheck the last day for late reports. Tuya groups requests by local date."""
    end = now.astimezone(ZONE).replace(minute=0, second=0, microsecond=0)
    start = max(FIRST_HOUR, end - timedelta(days=1))
    while start < end:
        stop = min(end, start.replace(hour=0) + timedelta(days=1))
        response = cloud.cloudrequest(
            f"/v1.0/devices/{device}/statistics/hours",
            query={
                "code": "add_ele",
                "stat_type": "sum",
                "start_hour": start.strftime(FORMAT),
                "end_hour": (stop - HOUR).strftime(FORMAT),
            },
        )
        if not response.get("success"):
            raise RuntimeError(f"Tuya statistics failed (code {response.get('code')})")
        for key, value in response["result"]["hours"].items():
            hour = datetime.strptime(key, FORMAT).replace(tzinfo=ZONE)
            if not start <= hour < stop or value is None:
                continue
            # A local timestamp can't identify either copy of the autumn DST hour.
            if hour.utcoffset() != hour.replace(fold=1).utcoffset():
                continue
            kwh = Decimal(str(value))
            if not kwh.is_finite() or not 0 <= kwh <= MAX_HOURLY_KWH:
                raise ValueError("Invalid Tuya energy reading")
            yield key, int(hour.timestamp()) + 3600, kwh
        start = stop


if __name__ == "__main__":
    from tinytuya import Cloud

    config = json.loads(
        (Path(os.environ["CREDENTIALS_DIRECTORY"]) / "tuya").read_text()
    )
    cloud = Cloud(config["region"], config["key"], config["secret"])
    sample = Path(os.environ["RUNTIME_DIRECTORY"]) / "energy.tmp"
    with sample.open("w") as output:
        for hour, end, kwh in meter_hours(cloud, config["id"], datetime.now(ZONE)):
            print(f'homelab_wall_meter_kwh{{hour="{hour}"}} {kwh}', file=output)
            print(f'homelab_wall_meter_end_seconds{{hour="{hour}"}} {end}', file=output)
    sample.replace(sample.with_suffix(".prom"))
