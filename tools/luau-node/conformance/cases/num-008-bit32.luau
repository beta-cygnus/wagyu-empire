print(bit32.band(0xFF, 0x0F), bit32.bor(1, 2), bit32.bxor(5, 3), bit32.lshift(1, 4), bit32.rshift(256, 4))
print(bit32.bnot(0), bit32.band(-1, 0xFF), bit32.lshift(1, 31), bit32.lshift(1, 32), bit32.rshift(0x80000000, 31))
print(bit32.arshift(-8, 1), bit32.btest(6, 2), bit32.btest(6, 1), bit32.countlz(1), bit32.countrz(8))
print(bit32.extract(0xABCD, 4, 8), bit32.lrotate(1, 1), bit32.rrotate(1, 1))
