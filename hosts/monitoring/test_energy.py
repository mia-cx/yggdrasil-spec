"""Verify the meter boundary without contacting Tuya."""

import unittest
from datetime import datetime
from decimal import Decimal
from unittest.mock import Mock

from energy import meter_hours


class MeterHoursTest(unittest.TestCase):
    def test_only_completed_antheia_hours_survive_a_wider_response(self):
        cloud = Mock()
        cloud.cloudrequest.return_value = {
            "success": True,
            "result": {
                "hours": {
                    "2026122023": "1.5",
                    "2026122122": "0.8",
                    "2026122123": "0.092",
                    "2026122200": "0.0",
                    "2026122201": "0.03",
                }
            },
        }
        now = datetime.fromisoformat("2026-12-22T00:10:00+00:00")
        self.assertEqual(
            list(meter_hours(cloud, "plug", now)),
            [
                ("2026122123", 1797894000, Decimal("0.092")),
                ("2026122200", 1797897600, Decimal(0)),
            ],
        )

    def test_outage_is_not_zero_energy(self):
        cloud = Mock()
        cloud.cloudrequest.return_value = {"success": False, "code": 1106}
        with self.assertRaisesRegex(RuntimeError, "1106"):
            list(
                meter_hours(
                    cloud, "plug", datetime.fromisoformat("2026-12-22T02:00:00Z")
                )
            )

    def test_rejects_watt_hours_misreported_as_kwh(self):
        cloud = Mock()
        cloud.cloudrequest.return_value = {
            "success": True,
            "result": {"hours": {"2026122123": "120"}},
        }
        with self.assertRaises(ValueError):
            list(
                meter_hours(
                    cloud, "plug", datetime.fromisoformat("2026-12-22T00:00:00Z")
                )
            )

    def test_unidentifiable_repeated_hour_is_omitted(self):
        cloud = Mock()
        cloud.cloudrequest.return_value = {
            "success": True,
            "result": {"hours": {"2027103102": "0.11", "2027103103": "0.12"}},
        }
        now = datetime.fromisoformat("2027-10-31T04:30:00+01:00")
        self.assertEqual(
            [key for key, *_ in meter_hours(cloud, "plug", now)], ["2027103103"]
        )
