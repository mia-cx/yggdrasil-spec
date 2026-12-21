"""Publish the Nedis WIFIP120FWT outlet reading for node_exporter."""

import json
import os
import time
from pathlib import Path

import tinytuya

POWER_DP = 19  # Active power in tenths of a watt.
REFRESH_SECONDS = 2
POLL_SECONDS = 15

credential = Path(os.environ["CREDENTIALS_DIRECTORY"]) / "meter"
credentials = json.loads(credential.read_text())
plug = tinytuya.OutletDevice(
    credentials["id"], local_key=credentials["local_key"], connection_retry_limit=1
)
sample = Path(os.environ["RUNTIME_DIRECTORY"]) / "wall.tmp"

while True:
    # Status alone returns cached watts. Request a meter refresh without switching the relay.
    if plug.updatedps([POWER_DP], nowait=True):
        raise SystemExit("Outlet refresh failed")
    time.sleep(REFRESH_SECONDS)
    reading = plug.status()
    power = reading.get("dps", {}).get(str(POWER_DP)) if reading else None
    if type(power) is not int or power < 0:
        raise SystemExit("Missing or invalid outlet power reading")

    sample.write_text(f"homelab_wall_power_watts {power / 10:.1f}\n")
    sample.replace(sample.with_suffix(".prom"))
    time.sleep(POLL_SECONDS - REFRESH_SECONDS)
