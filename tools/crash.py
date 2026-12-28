"""把一份 .ips 闪退记录里要紧的几行说出来：为什么停的，停在哪个线程的哪些函数。"""
import json, sys

head, body = open(sys.argv[1]).read().split("\n", 1)
r = json.loads(body)
print(sys.argv[1], r.get("exception"), r.get("termination"), r.get("asi"), sep="\n")
t = r["threads"][r["faultingThread"]]
print("线程", r["faultingThread"], t.get("name"), t.get("queue"))
for f in t["frames"][:40]:
    print("  ", r["usedImages"][f["imageIndex"]].get("name"), f.get("symbol"), f.get("sourceFile", ""), f.get("sourceLine", ""))
