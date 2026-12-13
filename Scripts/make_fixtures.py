"""Build the three test fixtures from real ioreg captures.

Usage: make_fixtures.py <charging capture> <full capture> <output folder>

charging.plist and full.plist are real captures from this Mac, trimmed to the fields the parser reads,
with the serial number left out. discharging.plist is a real capture too, saved with Scripts/capture_fixture
while the Mac was unplugged.
"""
import plistlib
import sys

raw_path, full_path, out_dir = sys.argv[1], sys.argv[2], sys.argv[3]
raw = plistlib.load(open(raw_path, "rb"))[0]
full_raw = plistlib.load(open(full_path, "rb"))[0]

TOP = [
    "Amperage", "AppleRawBatteryVoltage", "AvgTimeToEmpty", "AvgTimeToFull", "BatteryData", "ChargerData",
    "CurrentCapacity", "CycleCount", "DesignCycleCount9C", "ExternalConnected", "FullyCharged",
    "InstantAmperage", "IsCharging", "MaxCapacity", "TimeRemaining", "Voltage",
]
def trim(capture):
    out = {k: capture[k] for k in TOP}
    out["AdapterDetails"] = {k: capture["AdapterDetails"][k] for k in ["Watts", "AdapterVoltage", "Current"]}
    out["PowerTelemetryData"] = {k: capture["PowerTelemetryData"][k] for k in ["SystemPowerIn", "SystemLoad", "BatteryPower"]}
    return out


charging = trim(raw)
full = trim(full_raw)

for name, data in [("charging", charging), ("full", full)]:
    with open(f"{out_dir}/{name}.plist", "wb") as f:
        plistlib.dump(data, f)
    print(name, "CurrentCapacity", data["CurrentCapacity"], "Amperage", data["Amperage"])
print("charging values:", {k: charging[k] for k in ["CurrentCapacity", "Amperage", "Voltage", "TimeRemaining", "CycleCount"]},
      charging["BatteryData"], charging["AdapterDetails"], charging["PowerTelemetryData"])
