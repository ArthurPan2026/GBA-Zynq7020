"""Representative SWI vectors on ARM instructions. No game or original BIOS needed."""
import struct
import sys
from pathlib import Path
from unicorn import Uc, UC_ARCH_ARM, UC_MODE_ARM, UC_HOOK_MEM_WRITE
from unicorn.arm_const import (UC_ARM_REG_R0, UC_ARM_REG_SP, UC_ARM_REG_PC,
                               UC_ARM_REG_LR, UC_ARM_REG_CPSR)

ROM = Path(sys.argv[1]).read_bytes()
SRC, DST, IO, END = 0x02000000, 0x02001000, 0x04000000, 0x3ff0


def run(n, *args, data=b"", end=END, wake=None, flag=0):
    cpu = Uc(UC_ARCH_ARM, UC_MODE_ARM)
    cpu.mem_map(0, 0x4000)
    cpu.mem_write(0, ROM)
    cpu.mem_map(SRC, 0x4000)
    cpu.mem_map(0x03fff000, 0x2000)
    cpu.mem_map(0x08000000, 0x1000)
    cpu.mem_write(SRC, data)
    cpu.mem_write(DST, b'Z'*64)
    cpu.mem_write(IO-6, bytes([flag]))
    cpu.reg_write(UC_ARM_REG_CPSR, 0x1f)
    cpu.reg_write(UC_ARM_REG_SP, IO-0x400)
    cpu.reg_write(UC_ARM_REG_LR, END)
    for i,v in enumerate(args):
        cpu.reg_write(UC_ARM_REG_R0+i, v & 0xffffffff)
    events = []
    # SWI 12 uses odd STRH addresses. Reconstruct GBA halfword bus writes
    # for this literal-only vector, independent of Unicorn's unaligned RAM.
    if n == 18:
        def store(uc, access, address, size, value, unused):
            assert size == 2
            events.append((address & ~1, value))
        cpu.hook_add(UC_HOOK_MEM_WRITE, store, begin=DST, end=DST+63)
    def halt(uc, access, address, size, value, unused):
        events.append(value)
        if wake is not None:
            uc.mem_write(IO-8, struct.pack('<H', wake))
    cpu.hook_add(UC_HOOK_MEM_WRITE, halt, begin=IO+0x301, end=IO+0x301)
    entry, = struct.unpack_from('<I', ROM, 0x17c + 4*n)
    cpu.emu_start(entry, end, count=20000)
    assert cpu.reg_read(UC_ARM_REG_PC)==end, hex(n)
    return cpu, events


for flag, dest in [(0,0x08000000),(1,SRC)]:
    u,_=run(0,end=dest,flag=flag)
    assert u.mem_read(IO-512,512)==bytes(512)
for n, value in [(2,0),(3,128),(4,0),(5,0)]:
    u,events=run(n,1,4,wake=5)
    assert events==[value]
    if n in (4,5):
        assert u.mem_read(IO-8,1)[0]==(1 if n==4 else 4)
        assert u.mem_read(IO+0x208,1)[0]==1
for n, a,b in [(6,-17,5),(7,5,-17)]:
    u,_=run(n,a,b)
    assert [u.reg_read(UC_ARM_REG_R0+i) for i in (0,1,3)]==[0xfffffffd,0xfffffffe,3]
for a,b in [(0,0),(10,3),(65536,256)]:
    assert run(8,a)[0].reg_read(UC_ARM_REG_R0)==b
for n, size, mode in [(11,2,0),(11,4,1<<26),(12,4,0)]:
    for fill in (0,1):
        data=bytes(range(32))
        u,_=run(n,SRC,DST,mode|(fill<<24)|8,data=data)
        assert u.mem_read(DST,size*8+1)==(data[:size]*8 if fill else data[:size*8])+b'Z'
assert run(13)[0].reg_read(UC_ARM_REG_R0)==0xBAAE187F
identity=struct.pack('<hhhh',256,0,0,256)
assert run(14,SRC,DST,1,data=bytes(12)+struct.pack('<hhI',256,256,0))[0].mem_read(DST,8)==identity
assert run(15,SRC,DST,1,2,data=struct.pack('<hhI',256,256,0))[0].mem_read(DST,8)==identity
literal = bytes([16,8,0,0,0])+b'ABCDEFGH'
for n in (17,18):
    for source in (0, 4, 0x3ffc, 0x01000000, 0x01fffffc):
        u,writes = run(n,source,DST)
        assert u.mem_read(DST,64) == b'Z'*64 and not writes
print('LZ77 low-address guards: 10 cases passed')
assert run(17,SRC,DST,data=literal)[0].mem_read(DST,8)==b'ABCDEFGH'
assert run(18,SRC,DST,data=literal)[1] == [
    (DST+2*i, v) for i,v in enumerate(struct.unpack('<4H', b'ABCDEFGH'))]
print('SWI smoke passed: 00,02-08,0B-0F,11,12')
