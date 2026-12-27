"""Rewrite a rootfs tar (stdin -> stdout) so all IDs fit rootless podman's 65536-ID map."""
import collections, io, sys, tarfile

REMAP = {100000: 1000}
MAX_ID = 65535
APPSUPPORT_MIN = 500000
ACCOUNT_FILES = {"etc/passwd": (2, 3), "etc/group": (2,)}
counts = collections.Counter()
log = lambda *a: print(*a, file=sys.stderr)


def fix_accounts(data, fields):
    out = []
    for line in data.decode().splitlines():
        cols = line.split(":")
        ids = [int(cols[i]) for i in fields]
        if max(ids) >= APPSUPPORT_MIN:
            log("dropped account:", line)
            continue
        for i in fields:
            n = REMAP.get(int(cols[i]), int(cols[i]))
            if n > MAX_ID:
                sys.exit(f"unexpected account ID: {line}")
            cols[i] = str(n)
        out.append(":".join(cols))
    return ("\n".join(out) + "\n").encode()


src = tarfile.open(fileobj=sys.stdin.buffer, mode="r|")
dst = tarfile.open(fileobj=sys.stdout.buffer, mode="w|", format=tarfile.PAX_FORMAT)
for m in src:
    counts[f"owner {m.uid}:{m.gid}"] += 1
    name = m.name.removeprefix("./").lstrip("/")
    if m.ischr() or m.isblk():
        counts["dropped device"] += 1
        continue
    if max(m.uid, m.gid) >= APPSUPPORT_MIN:
        log("dropped entry:", m.uid, m.gid, m.name)
        continue
    m.uid, m.gid = REMAP.get(m.uid, m.uid), REMAP.get(m.gid, m.gid)
    if max(m.uid, m.gid) > MAX_ID:
        sys.exit(f"unexpected owner {m.uid}:{m.gid} on {m.name}")
    m.pax_headers = {k: v for k, v in m.pax_headers.items() if k not in ("uid", "gid", "size")}
    if any(k.startswith("SCHILY.xattr") for k in m.pax_headers):
        counts["has xattr"] += 1
    f = src.extractfile(m) if m.isreg() else None
    if f and name in ACCOUNT_FILES:
        data = fix_accounts(f.read(), ACCOUNT_FILES[name])
        m.size = len(data)
        f = io.BytesIO(data)
    dst.addfile(m, f)
dst.close()
for k, v in counts.most_common():
    log(f"{v:7} {k}")
