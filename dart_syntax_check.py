#!/usr/bin/env python3
"""Dart tokenizer-based sanity checker.

Walks the source with a real (simplified) Dart lexer:
  - line comments, block comments (nested)
  - single/double quoted strings, triple quoted strings
  - string interpolation (${...} keeps its braces balanced)
  - raw strings r'...'

Then verifies bracket balance of the code-only token stream.
"""
import re
import sys


def tokens(src):
    """Yield (kind, text, line) for code tokens, skipping comments/strings."""
    i = 0
    n = len(src)
    line = 1
    out = []
    while i < n:
        c = src[i]
        if c == '\n':
            line += 1
            i += 1
            continue
        if c in ' \t\r':
            i += 1
            continue
        # comments
        if c == '/' and i + 1 < n and src[i + 1] == '/':
            while i < n and src[i] != '\n':
                i += 1
            continue
        if c == '/' and i + 1 < n and src[i + 1] == '*':
            depth = 1
            i += 2
            while i < n and depth:
                if src[i] == '\n':
                    line += 1
                if src[i] == '/' and i + 1 < n and src[i + 1] == '*':
                    depth += 1
                    i += 2
                    continue
                if src[i] == '*' and i + 1 < n and src[i + 1] == '/':
                    depth -= 1
                    i += 2
                    continue
                i += 1
            continue
        # raw string
        if c == 'r' and i + 1 < n and src[i + 1] in '\'"':
            q = src[i + 1]
            i += 2
            if src[i:i + 3] == q * 3:
                i += 3
                while i < n and src[i:i + 3] != q * 3:
                    if src[i] == '\n':
                        line += 1
                    i += 1
                i += 3
            else:
                while i < n and src[i] != q:
                    if src[i] == '\n':
                        line += 1
                    i += 1
                i += 1
            continue
        # string
        if c in '\'"':
            q = c
            i += 1
            if src[i:i + 3] == q * 3:
                i += 3
                while i < n and src[i:i + 3] != q * 3:
                    if src[i] == '\n':
                        line += 1
                    i += 1
                i += 3
            else:
                while i < n and src[i] != q:
                    if src[i] == '\n':
                        line += 1
                    if src[i] == '\\':
                        i += 2
                        continue
                    if src[i] == '$' and i + 1 < n and src[i + 1] == '{':
                        # interpolation: copy the expression verbatim
                        depth = 1
                        i += 2
                        start = i
                        while i < n and depth:
                            if src[i] == '{':
                                depth += 1
                            elif src[i] == '}':
                                depth -= 1
                                if depth == 0:
                                    break
                            elif src[i] == '\n':
                                line += 1
                            i += 1
                        out.append(('code', src[start:i], line))
                        i += 1
                        continue
                    i += 1
                i += 1
            continue
        # identifier / number
        if c.isalnum() or c == '_' or c == '$':
            j = i
            while j < n and (src[j].isalnum() or src[j] in '_$'):
                j += 1
            out.append(('id', src[i:j], line))
            i = j
            continue
        out.append(('op', c, line))
        i += 1
    return out


PAIRS = {')': '(', ']': '[', '}': '{'}

# Dart does not allow these to be declared inside a class body.
# "Enums can't be declared inside classes." is a compile error that a plain
# bracket-balance check cannot see, so it is checked explicitly here.
IN_CLASS_FORBIDDEN = ('enum', 'typedef', 'extension', 'mixin')


def check_in_class_declarations(toks):
    """Report type declarations that appear inside a class body."""
    errors = []
    # Stack of open braces: each entry is (line, is_class_body).
    brace_stack = []
    # Set when the `class` keyword is seen: the next `{` opens a class body.
    # The header may contain an extends clause with generic arguments
    # (`class Foo extends State<Bar> {`), so a forward scan is used.
    pending_class = False
    for idx, (kind, text, line) in enumerate(toks):
        if kind == 'id':
            if text == 'class':
                pending_class = True
            elif text in IN_CLASS_FORBIDDEN:
                # The declaration is illegal if we are directly inside a
                # class body, i.e. the innermost open brace is a class body.
                if brace_stack and brace_stack[-1][1]:
                    errors.append(
                        f'line {line}: {text!r} declared inside a class body '
                        f'(Dart forbids this)')
            continue
        if kind == 'op':
            if text == '{':
                brace_stack.append((line, pending_class))
                pending_class = False
            elif text == '}':
                if brace_stack:
                    brace_stack.pop()
                pending_class = False
            elif text == ';':
                pending_class = False
    return errors


# Members that exist on `List` / `Map` but NOT on `Set`.
# `Set` has `length`, not `size`.
NOT_ON_SET = ('size',)


def _declared_set_names(toks):
    """Names of local variables / fields declared with a `Set<...>` type."""
    names = set()
    for idx, (kind, text, line) in enumerate(toks):
        if kind != 'id' or text != 'Set':
            continue
        # `Set<int> name = ...`  /  `final Set<int> name = ...`
        # The identifier right after the closing angle bracket is the name.
        j = idx + 1
        if j < len(toks) and toks[j][0] == 'op' and toks[j][1] == '<':
            depth = 0
            while j < len(toks):
                k, t, _ = toks[j]
                if k == 'op':
                    if t == '<':
                        depth += 1
                    elif t == '>':
                        depth -= 1
                        if depth == 0:
                            j += 1
                            break
                j += 1
        if j < len(toks) and toks[j][0] == 'id':
            names.add(toks[j][1])
    return names


def check_set_api_misuse(toks):
    """Report `someSet.size` — `Set` has no `size` getter."""
    errors = []
    set_names = _declared_set_names(toks)
    if not set_names:
        return errors
    for idx, (kind, text, line) in enumerate(toks):
        if kind != 'op' or text != '.':
            continue
        # the token before the dot
        if idx == 0:
            continue
        prev_kind, prev_text, _ = toks[idx - 1]
        if prev_kind != 'id' or prev_text not in set_names:
            continue
        # the token after the dot
        if idx + 1 >= len(toks):
            continue
        nk, nt, nl = toks[idx + 1]
        if nk == 'id' and nt in NOT_ON_SET:
            errors.append(
                f'line {nl}: {prev_text}.{nt} — `Set` has no `{nt}` getter '
                f'(use `.length`)')
    return errors


def check(path):
    with open(path, encoding='utf-8') as f:
        src = f.read()
    toks = tokens(src)
    errors = []
    stack = []
    for kind, text, line in toks:
        if kind != 'op':
            continue
        if text in '([{':
            stack.append((text, line))
        elif text in ')]}':
            if not stack:
                errors.append(f'{path}:{line}: unmatched closing {text!r}')
            else:
                op, oline = stack.pop()
                if op != PAIRS[text]:
                    errors.append(
                        f'{path}:{line}: {text!r} closes {op!r} opened at line {oline}')
    for op, oline in stack:
        errors.append(f'{path}:{oline}: unclosed {op!r}')
    for e in check_in_class_declarations(toks):
        errors.append(f'{path}:{e}')
    for e in check_set_api_misuse(toks):
        errors.append(f'{path}:{e}')
    return errors, toks


def main():
    total = 0
    for path in sys.argv[1:]:
        errors, toks = check(path)
        if errors:
            total += 1
            print('\n'.join(errors))
        else:
            print(f'OK  {path}')
    sys.exit(1 if total else 0)


if __name__ == '__main__':
    main()
