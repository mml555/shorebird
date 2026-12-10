"""add_assets.py <pubspec>: list the two test assets next to the shorebird.yaml asset line."""
import re
import sys

p = sys.argv[1]
s = open(p).read()
m = re.search(r'^( +)- shorebird\.yaml\n', s, re.M)
if not m:
    sys.exit('no shorebird.yaml asset line in ' + p)
i = m.group(1)
s = s[:m.end()] + f'{i}- assets/greeting.txt\n{i}- assets/blob.bin\n' + s[m.end():]
open(p, 'w').write(s)
