"""从 simctl 的清单里挑一台手机，系统取最新的：phone.py "Pro$" 给出名字对得上的那台的 udid。"""
import json, re, sys

found = [(runtime, d["name"], d["udid"])
         for runtime, devices in json.load(sys.stdin)["devices"].items() if ".iOS-" in runtime
         for d in devices if d["name"].startswith("iPhone")]
print("\n".join(f"{r.split('.')[-1]}  {n}" for r, n, _ in sorted(found)), file=sys.stderr)
print(max(x for x in found if re.search(sys.argv[1], x[1]))[2])
