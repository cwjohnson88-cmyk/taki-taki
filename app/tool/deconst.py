"""Remove `const` keywords whose delimiter-balanced subtree references a now-
dynamic theme token (T.bg/surface/surface2/border/text/subtext). Removing const
from a widget/collection is always valid Dart; we only touch the ones that must
lose const. String- and comment-aware.
"""
import re
import sys

TOKEN = re.compile(r'\bT\.(bg|surface2|surface|border|text|subtext)\b')
OPEN = {'(': ')', '[': ']', '{': '}'}


def scan_subtree(s, i):
    """s[i] is an opening delimiter; return index just past its match (string/
    comment aware). Returns None on imbalance."""
    stack = [OPEN[s[i]]]
    j = i + 1
    n = len(s)
    while j < n and stack:
        c = s[j]
        two = s[j:j+2]
        if two == '//':
            k = s.find('\n', j)
            j = n if k == -1 else k
            continue
        if two == '/*':
            k = s.find('*/', j)
            j = n if k == -1 else k + 2
            continue
        if c in ("'", '"'):
            triple = s[j:j+3]
            if triple in ("'''", '"""'):
                q = triple
                k = s.find(q, j + 3)
                j = n if k == -1 else k + 3
                continue
            q = c
            j += 1
            while j < n:
                if s[j] == '\\':
                    j += 2
                    continue
                if s[j] == q:
                    j += 1
                    break
                j += 1
            continue
        if c in OPEN:
            stack.append(OPEN[c])
        elif c in (')', ']', '}'):
            if stack and stack[-1] == c:
                stack.pop()
            else:
                return None
        j += 1
    return j if not stack else None


def process(path):
    s = open(path, encoding='utf-8').read()
    removals = []  # (start,end) spans of `const` + trailing ws to delete
    for m in re.finditer(r'(?<![A-Za-z0-9_$])const(?![A-Za-z0-9_$])', s):
        cs = m.start()
        j = m.end()
        # skip whitespace/comments to the first delimiter
        while j < len(s):
            if s[j] in ' \t\r\n':
                j += 1
                continue
            if s[j:j+2] == '//':
                k = s.find('\n', j)
                j = len(s) if k == -1 else k
                continue
            break
        # scan forward to the first opening delimiter that starts this const's
        # value (allow identifier / generics / dots before it)
        k = j
        depth_lt = 0
        found = None
        while k < len(s):
            c = s[k]
            if c == '<':
                depth_lt += 1
            elif c == '>':
                depth_lt = max(0, depth_lt - 1)
            elif c in OPEN and depth_lt == 0:
                found = k
                break
            elif c in ';,=' and depth_lt == 0:
                break
            k += 1
        if found is None:
            continue
        end = scan_subtree(s, found)
        if end is None:
            continue
        subtree = s[found:end]
        if TOKEN.search(subtree):
            # delete `const` and the single following space (keep formatting)
            e = m.end()
            if e < len(s) and s[e] == ' ':
                e += 1
            removals.append((cs, e))
    if not removals:
        return 0
    removals.sort(reverse=True)
    for a, b in removals:
        s = s[:a] + s[b:]
    open(path, 'w', encoding='utf-8').write(s)
    return len(removals)


if __name__ == '__main__':
    total = 0
    for p in sys.argv[1:]:
        n = process(p)
        if n:
            print(f'{p}: removed {n} const')
        total += n
    print('total removed:', total)
