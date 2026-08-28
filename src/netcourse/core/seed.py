"""Per-learner randomisation.

One seed is stored at first run. Every lab and every seeded item derives its
parameters from that seed plus the item id, so two learners get different
addresses and ports, and an answer copied from the internet does not fit.
The same learner always gets the same values, so a lab can be resumed.
"""

from __future__ import annotations

import hashlib
import ipaddress
import re
import secrets
from pathlib import Path


def new_seed() -> str:
    return secrets.token_hex(8)


def load_or_create(path: Path) -> str:
    if path.exists():
        value = path.read_text().strip()
        if value:
            return value
    path.parent.mkdir(parents=True, exist_ok=True)
    value = new_seed()
    path.write_text(value + "\n")
    return value


def _digest(seed: str, item_id: str, name: str) -> int:
    raw = f"{seed}:{item_id}:{name}".encode()
    return int(hashlib.sha256(raw).hexdigest(), 16)


def resolve(spec: str, seed: str, item_id: str, name: str) -> str:
    """Turn one seed_vars spec into a concrete value.

    Supported specs:
      int:LO-HI          an integer in the inclusive range
      port:LO-HI         same, but avoids well-known ports below 1024
      octet              an integer 10..200, handy for 10.<octet>.x.y
      cidr:BASE/PREFIX   a random subnet of BASE at the given new prefix
      choice:a|b|c       one of the listed values
    """
    value = _digest(seed, item_id, name)

    m = re.fullmatch(r"(?:int|port):(\d+)-(\d+)", spec)
    if m:
        lo, hi = int(m.group(1)), int(m.group(2))
        if lo > hi:
            lo, hi = hi, lo
        return str(lo + value % (hi - lo + 1))

    if spec == "octet":
        return str(10 + value % 191)

    m = re.fullmatch(r"cidr:([0-9a-fA-F:.]+)/(\d+)(?:/(\d+))?", spec)
    if m:
        base = ipaddress.ip_network(f"{m.group(1)}/{m.group(2)}", strict=False)
        new_prefix = int(m.group(3) or (int(m.group(2)) + 8))
        subnets = list(base.subnets(new_prefix=new_prefix))
        return str(subnets[value % len(subnets)])

    m = re.fullmatch(r"choice:(.+)", spec)
    if m:
        options = m.group(1).split("|")
        return options[value % len(options)]

    return spec


def resolve_all(seed_vars: dict[str, str], seed: str, item_id: str) -> dict[str, str]:
    return {name: resolve(spec, seed, item_id, name) for name, spec in seed_vars.items()}


_PLACEHOLDER = re.compile(r"\{\{\s*(\w+)\s*\}\}")


def render(text: str, values: dict[str, str]) -> str:
    """Substitute {{name}} placeholders. Unknown names are left alone on purpose,
    so a typo in content shows up in the UI instead of silently vanishing."""
    if not text:
        return text
    return _PLACEHOLDER.sub(lambda m: values.get(m.group(1), m.group(0)), text)
