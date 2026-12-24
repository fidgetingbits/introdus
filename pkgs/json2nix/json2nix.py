# Modified from https://gitlab.com/-/snippets/3613708
"""Converts JSON objects into nix (hackishly)."""

import sys
import json


INDENT = " " * 2


def strip_comments(t):
    out = []
    i = 0
    n = len(t)
    in_string = False
    while i < n:
        c = t[i]
        if in_string:
            out.append(c)
            if c == "\\" and i + 1 < n:
                out.append(t[i + 1])
                i += 2
                continue
            if c == '"':
                in_string = False
            i += 1
        elif c == '"':
            in_string = True
            out.append(c)
            i += 1
        elif c == "/" and i + 1 < n and t[i + 1] == "/":
            while i < n and t[i] != "\n":
                i += 1
        else:
            out.append(c)
            i += 1
    return "".join(out)


def indent(s):
    return "\n".join(INDENT + i for i in s.split("\n"))


def nix_stringify(s):
    # json.dumps handles quotes, backslashes, and control chars; Nix also
    # treats "${" as string interpolation inside double-quoted strings.
    return json.dumps(s).replace("${", "\\${")


def sanitize_key(s):
    if s and s.isalnum() and not s[0].isdigit():
        return s
    return nix_stringify(s)


def flatten_obj_item(k, v):
    keys = [k]
    val = v
    while isinstance(val, dict) and len(val) == 1:
        k = next(iter(val.keys()))
        keys.append(k)
        val = val[k]
    return keys, val


def fmt_object(obj, flatten):
    fields = []
    for k, v in obj.items():
        if flatten:
            keys, val = flatten_obj_item(k, v)
            formatted_key = ".".join(sanitize_key(i) for i in keys)
        else:
            formatted_key = sanitize_key(k)
            val = v
        fields.append(f"{formatted_key} = {fmt_any(val, flatten)};")

    return "{\n" + indent("\n".join(fields)) + "\n}"


def fmt_array(o, flatten):
    body = indent("\n".join(fmt_any(i, flatten) for i in o))
    return f"[\n{body}\n]"


def fmt_any(o, flatten):
    if o is None:
        return "null"
    if isinstance(o, str):
        return nix_stringify(o)
    if isinstance(o, bool):
        return "true" if o else "false"
    if isinstance(o, (int, float)):
        return json.dumps(o)
    if isinstance(o, list):
        return fmt_array(o, flatten)
    if isinstance(o, dict):
        return fmt_object(o, flatten)
    raise TypeError(f"Unknown type {type(o)!r}. Tweak fmt_any()")


def main():
    flatten = "--flatten" in sys.argv
    if "-h" in sys.argv or "--help" in sys.argv:
        print(f"Usage: {sys.argv[0]} [--flatten] <file.json>", file=sys.stderr)
        sys.exit(1)

    args = [a for a in sys.argv[1:] if not a.startswith("--")]

    if len(args) < 1:
        contents = sys.stdin.read().strip()
    else:
        with open(args[0], "r") as f:
            contents = f.read().strip()

    if contents[-1] == ",":
        contents = contents[:-1]
    if contents[0] != "{":
        contents = "{" + contents + "}"
    data = json.loads(strip_comments(contents))

    outputs = fmt_any(data, flatten=flatten)
    print(outputs[1:-1])

if __name__ == "__main__":
    main()
