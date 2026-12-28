#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Writes the upper levels of a wiki's categories as the file that CategoryTree reads.

    python3 Tools/category-snapshot.py dewiki-YYYYMMDD-categories.ttl.gz '!Hauptkategorie' \
        --levels 4 --without '!Wikipedia' --output Sources/WikipediaCategories/de.txt

For the English Wikipedia: 'Main topic classifications' --levels 3

The input comes from https://dumps.wikimedia.org/other/categoriesrdf/ (weekly, CC BY-SA 4.0).
"""
import argparse, collections, gzip, re, sys, urllib.parse

HEAD = re.compile(rb'<https://[^/>]+/wiki/([^>]+)>')
NUMBER = re.compile(rb'"(\d+)"')


def read(path):
    """Names, counts and parents of all categories, and the time of the dump."""
    date, counts, parents, name = "", {}, collections.defaultdict(list), None
    hidden, linking = set(), False
    with gzip.open(path, "rb") as file:
        for line in file:
            if line[:1] == b"<":
                name = HEAD.match(line)[1]
                linking = b"mediawiki:isInCategory" in line
                if linking:
                    parents[name] += HEAD.findall(line)[1:]
                elif b" a mediawiki:" in line:
                    counts[name] = [0, 0]
            elif linking and line[:1] == b"\t":
                parents[name] += HEAD.findall(line)
            elif line.startswith(b"\tmediawiki:pages") and name in counts:
                counts[name][0] = int(NUMBER.search(line)[1])
            elif line.startswith(b"\tmediawiki:subcategories") and name in counts:
                counts[name][1] = int(NUMBER.search(line)[1])
            elif line.startswith(b"\t\tmediawiki:HiddenCategory"):
                hidden.add(name)
            elif b"schema:dateModified" in line:
                date = line.split(b'"')[1].decode()
    return date, counts, parents, hidden


def title(raw):
    return urllib.parse.unquote(raw.decode()).split(":", 1)[1].replace("_", " ")


def main():
    options = argparse.ArgumentParser()
    options.add_argument("dump")
    options.add_argument("root")
    options.add_argument("--levels", type=int, default=4)
    options.add_argument("--without", action="append", default=[], help="a category to leave out with its branch")
    options.add_argument("--output", required=True)
    options = options.parse_args()

    date, counts, parents, hidden = read(options.dump)
    children = collections.defaultdict(list)
    for name, above in parents.items():
        if name in counts and name not in hidden:
            for parent in above:
                children[parent].append(name)
    names = {title(name): name for name in counts}
    if options.root not in names:
        sys.exit("The root is not in the dump.")
    skipped = {names[name] for name in options.without}

    level, kept, sizes = [names[options.root]], {names[options.root]}, []
    for _ in range(options.levels):
        level = sorted({c for p in level for c in children[p]} - kept - skipped)
        kept.update(level)
        sizes.append(len(level))
    # The root first, the rest by title. A line: title, pages, subcategories, numbers of the lines of the parents.
    # A "?" marks subcategories that are not in the file, because they are below the last level.
    below = set(level)
    order = sorted(kept, key=lambda name: (name != names[options.root], title(name)))
    line = {name: index for index, name in enumerate(order)}
    with open(options.output, "w", encoding="utf-8", newline="\n") as file:
        file.write(f"categories 1\t{date}\n")
        for name in order:
            above = sorted({line[p] for p in parents.get(name, []) if p in line})
            pages, subcategories = counts[name]
            mark = "?" if name in below and subcategories else ""
            file.write(f"{title(name)}\t{pages}\t{subcategories}{mark}\t{' '.join(map(str, above))}\n")
    print(f"{date}: {len(counts)} categories, {len(hidden)} hidden, kept {len(kept)}, by level {sizes}")


main()
