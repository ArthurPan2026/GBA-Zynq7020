"""Run the assembled RegisterRamReset directly in Unicorn, without a game ROM."""
from pathlib import Path
import struct
import sys
from unicorn import Uc, UC_ARCH_ARM, UC_MODE_ARM
from unicorn.arm_const import UC_ARM_REG_R0, UC_ARM_REG_R1, UC_ARM_REG_SP, UC_ARM_REG_LR, UC_ARM_REG_PC

AREAS = [(0x02000000, 0x40000), (0x03000000, 0x7e00), (0x05000000, 0x400),
         (0x06000000, 0x18000), (0x07000000, 0x400)]
IO = 0x04000000


def check(image, mask):
    cpu = Uc(UC_ARCH_ARM, UC_MODE_ARM)
    cpu.mem_map(0, 0x4000)
    cpu.mem_write(0, image)
    cpu.mem_map(IO, 0x1000)
    cpu.mem_write(IO, b'\x40\x11')
    for addr, size in AREAS:
        cpu.mem_map(addr, (size+4095) & ~4095)
        cpu.mem_write(addr, b'\xa5'*size)
    cpu.mem_write(0x03007e00, b'\x6b'*0x200)
    cpu.mem_map(0x01000000, 0x1000)
    cpu.reg_write(UC_ARM_REG_SP, 0x01001000)
    cpu.reg_write(UC_ARM_REG_LR, 0x3ff0)
    cpu.reg_write(UC_ARM_REG_R0, mask)
    for r in range(12):
        cpu.reg_write(UC_ARM_REG_R1+r, 123+r)
    # SWI dispatcher in the pinned tree: table at 0x17c, slot 1.
    entry, = struct.unpack_from('<I', image, 0x180)
    cpu.emu_start(entry, 0x3ff0, count=200000)
    assert cpu.reg_read(UC_ARM_REG_PC)==0x3ff0
    assert cpu.reg_read(UC_ARM_REG_SP)==0x01001000
    assert all(cpu.reg_read(UC_ARM_REG_R1+r)==123+r for r in range(12))
    assert cpu.mem_read(0x03007e00, 0x200)==b'\x6b'*0x200
    bad = [hex(a) for i,(a,n) in enumerate(AREAS)
           if cpu.mem_read(a,n) != bytes([0 if mask & (1<<i) else 0xa5])*n]
    disp = int.from_bytes(cpu.mem_read(IO,2),'little')
    if mask & 128:
        for offset in (0x20, 0x26, 0x30, 0x36):
            assert cpu.mem_read(IO+offset, 2) == b'\x00\x01'
    if bad or disp != 0x80:
        print(f'flags={mask:02x} DISPCNT={disp:04x} incorrect memory={bad}')
        return False
    return True


if __name__ == '__main__':
    data = Path(sys.argv[1]).read_bytes()
    cases = range(256) if '--all' in sys.argv else [0,1,2,4,8,16,32,64,128,0xfe,0xff]
    passed = sum(check(data, x) for x in cases)
    print(f'passed {passed}/{len(cases)}')
    sys.exit(int(passed != len(cases)))
