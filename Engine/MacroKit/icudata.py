"""Makes a small version of ICU's data, with only the parts that aren't about one language, plus English.
Usage: icudata.py <object file with the data> <output .dat>. The format is described in ICU's ucmndata.h."""
import re, struct, sys

data = open(sys.argv[1], 'rb').read()
# The table starts with its header's size, two marker bytes, a description, and the kind of data.
start = data.index(b'\xda\x27\x14\x00\x00\x00\x00\x00\x02\x00CmnD') - 2
data = data[start:]
header = struct.unpack_from('<H', data)[0]
count = struct.unpack_from('<I', data, header)[0]
entries = [struct.unpack_from('<II', data, header + 4 + i * 8) for i in range(count)]




def wanted(path):
    parts = path.decode().split('/')[1:]
    file, _, kind = parts[-1].partition('.')
    # Old character sets, dictionaries for splitting words, the names of characters, and look-alikes.
    if kind in ('cnv', 'dict', 'cfu', 'spp') or file in ('unames', 'cnvalias'): return False
    if len(parts) > 1 and parts[0] in ('unit', 'zone', 'translit', 'rbnf', 'coll'): return file in ('root', 'res_index', 'pool', 'ucadata')
    language = re.fullmatch(r'[a-z]{2,3}(_\w+)?', file) and kind == 'res'
    return not language or file in ('en', 'en_US', 'en_US_POSIX')


names = [bytes(data[header + n:data.index(b'\0', header + n)]) for n, _ in entries]
ends = [e[1] for e in entries[1:]] + [None]
kept = []
for path, (_, begin), end in zip(names, entries, ends):
    if wanted(path): kept.append((path, data[header + begin:header + end if end else None]))
last_end = len(kept[-1][1])
strings, places = b'', []
base = 4 + 8 * len(kept)
for path, _ in kept:
    places.append(base + len(strings))
    strings += path + b'\0'
body, table = b'', []
position = base + len(strings)
padding = -position % 16
position += padding
for (path, part), place in zip(kept, places):
    part += b'\0' * (-len(part) % 16)
    table.append(struct.pack('<II', place, position))
    body += part
    position += len(part)
open(sys.argv[2], 'wb').write(data[:header] + struct.pack('<I', len(kept)) + b''.join(table) + strings + b'\0' * padding + body)
print(count, 'parts,', len(kept), 'kept,', position + header, 'bytes')
