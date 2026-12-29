#!/usr/bin/env python
"""Check that values.schema.json accepts every value the templates read.

Objects in the schema are closed with `additionalProperties: false`, so a value
that a template reads but the schema omits cannot be set at all: helm rejects it
at install time. Defaults and scenarios do not catch this when they never set
the value (#55).

Only literal `.Values.a.b` paths are checked. Fields read relative to a
`with`/`range` block, or through `index`, are not seen.

Usage: schema_refs.py <values.schema.json> <templates_dir>
Exits non-zero if the schema rejects any referenced path.
"""
import io
import json
import os
import re
import sys

COMMENT = re.compile(r"\{\{-?\s*/\*.*?\*/\s*-?\}\}", re.S)
REF = re.compile(r"\.Values((?:\.[A-Za-z_][A-Za-z0-9_]*)+)")


def rejected_at(schema, path):
    """Return the shortest prefix of path the schema rejects, or None."""
    node = schema
    parts = path.split(".")
    for i, part in enumerate(parts):
        props = node.get("properties", {})
        if part in props:
            node = props[part]
            continue
        extra = node.get("additionalProperties", True)
        if extra is False:
            return ".".join(parts[: i + 1])
        if not isinstance(extra, dict):
            return None  # freeform map: anything below is accepted
        node = extra
    return None


def references(templates_dir):
    """Yield (values path, file, line) for each reference in the templates."""
    for root, _, files in os.walk(templates_dir):
        for name in sorted(files):
            path = os.path.join(root, name)
            with io.open(path, encoding="utf-8") as fh:
                text = fh.read()
            # blank out comments, keeping newlines so line numbers stay right
            text = COMMENT.sub(lambda m: "\n" * m.group(0).count("\n"), text)
            for m in REF.finditer(text):
                line = text.count("\n", 0, m.start()) + 1
                yield m.group(1)[1:], path.replace(os.sep, "/"), line


def main(schema_path, templates_dir):
    with io.open(schema_path, encoding="utf-8") as fh:
        schema = json.load(fh)
    refs = list(references(templates_dir))
    if not refs:
        print(f"no .Values references found under {templates_dir}")
        return 1
    bad = 0
    for path, src, line in refs:
        at = rejected_at(schema, path)
        if at:
            bad += 1
            print(f"{src}:{line}: .Values.{path} is read here, but the schema rejects '{at}'")
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1], sys.argv[2]))
