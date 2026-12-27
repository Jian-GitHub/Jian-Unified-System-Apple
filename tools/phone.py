"""从 simctl 的清单里挑一台 iPhone：系统最新、名字里带 Pro 的优先。"""
import json, sys

found = [(runtime, "Pro" in d["name"] and "Max" not in d["name"], d["name"], d["udid"])
         for runtime, devices in json.load(sys.stdin)["devices"].items() if ".iOS-" in runtime
         for d in devices if d["name"].startswith("iPhone")]
print(max(found)[3])
