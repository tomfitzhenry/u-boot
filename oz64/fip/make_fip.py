#!/usr/bin/env python3
import struct, sys, os, binascii, hashlib, lzma
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import fiptool

def crc_img(data):
    crc = binascii.crc_hqx(data, 0)
    return struct.pack('<H', crc) + b'\xfe\xca'

def wrap_bl33(payload, runaddr=0x801fffe0):
    pre = (struct.pack('<I', 0x14000008) + b'BL33' + struct.pack('<I', 0) +
           struct.pack('<I', 0x20 + len(payload)) + struct.pack('<Q', runaddr) +
           struct.pack('<I', 0xdeadbee6) + struct.pack('<I', 0x14000001))
    ck = crc_img((pre + payload)[12:])
    return pre[:8] + ck + pre[12:] + payload

def build(old_fip, uboot, out, compress='lzma'):
    f = fiptool.FIP(); f.read_fip(old_fip)
    raw = open(uboot, 'rb').read()
    wrapped = wrap_bl33(raw)
    open(out + '.bl33', 'wb').write(wrapped)
    # add_loader_2nd expects a path; use the wrapped file
    class A: pass
    a = A(); a.LOADER_2ND = out + '.bl33'; a.compress = compress
    f.add_loader_2nd(a)
    f.summary = True
    fip = f.make(a)
    open(out, 'wb').write(fip)
    print(out, len(fip), hashlib.sha256(fip).hexdigest())

if __name__ == '__main__':
    build(sys.argv[1], sys.argv[2], sys.argv[3], sys.argv[4] if len(sys.argv)>4 else 'lzma')
