"""Build the three test fixtures from one real ioreg capture.

charging.plist is the real capture, trimmed to the fields the parser reads, with the serial number left out.
discharging.plist and full.plist are derived from it by changing the fields that differ in those states.
"""
import copy
import plistlib
import sys

raw_path, out_dir = sys.argv[1], sys.argv[2]
raw = plistlib.load(open(raw_path, "rb"))[0]

TOP = [
    "Amperage", "AppleRawBatteryVoltage", "AvgTimeToEmpty", "AvgTimeToFull", "BatteryData", "ChargerData",
    "CurrentCapacity", "CycleCount", "DesignCycleCount9C", "ExternalConnected", "FullyCharged",
    "InstantAmperage", "IsCharging", "MaxCapacity", "TimeRemaining", "Voltage",
]
charging = {k: raw[k] for k in TOP}
charging["AdapterDetails"] = {k: raw["AdapterDetails"][k] for k in ["Watts", "Description", "AdapterVoltage", "Current"]}
charging["PowerTelemetryData"] = {k: raw["PowerTelemetryData"][k] for k in ["SystemPowerIn", "SystemLoad", "BatteryPower"]}

WRAP = 2 ** 64

discharging = copy.deepcopy(charging)
discharging.update({
    "ExternalConnected": False, "IsCharging": False, "FullyCharged": False,
    "Amperage": WRAP - 1820, "InstantAmperage": WRAP - 1820,  # negative current, stored wrapped as ioreg prints it
    "CurrentCapacity": 62, "TimeRemaining": 201, "AvgTimeToEmpty": 201, "AvgTimeToFull": 65535,
    "Voltage": 12480, "AppleRawBatteryVoltage": 12480,
    "AdapterDetails": {"Watts": 0},
})
discharging["BatteryData"].update({"CurrentCapacity": 62, "AppleRawCurrentCapacity": 3672, "RemainingCapacity": 3672})
discharging["PowerTelemetryData"].update({"SystemPowerIn": 0, "SystemLoad": 22710})
discharging["ChargerData"].update({"IsCharging": 0})

full = copy.deepcopy(charging)
max_cap = full["BatteryData"]["AppleRawMaxCapacity"]
full.update({
    "IsCharging": False, "FullyCharged": True, "Amperage": 0, "InstantAmperage": 0,
    "CurrentCapacity": 100, "TimeRemaining": 0, "AvgTimeToFull": 65535,
})
full["BatteryData"].update({"CurrentCapacity": 100, "AppleRawCurrentCapacity": max_cap, "RemainingCapacity": max_cap, "FullyCharged": 1})
full["ChargerData"].update({"IsCharging": 0})

for name, data in [("charging", charging), ("discharging", discharging), ("full", full)]:
    with open(f"{out_dir}/{name}.plist", "wb") as f:
        plistlib.dump(data, f)
    print(name, "CurrentCapacity", data["CurrentCapacity"], "Amperage", data["Amperage"])
print("charging values:", {k: charging[k] for k in ["CurrentCapacity", "Amperage", "Voltage", "TimeRemaining", "CycleCount"]},
      charging["BatteryData"], charging["AdapterDetails"], charging["PowerTelemetryData"])
