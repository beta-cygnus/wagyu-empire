-- UNCERTAIN: Luau 2026 number-to-string: older builds print %.14g (0.3, 3.1415926535898, 9.007199254741e+15); newer shortest-round-trip. HEADLESS_FRAME says shortest round-trip. Exponent switch point for 1e15 and 1e-5 is also unverified.
print(0.1 + 0.2)
print(1/3)
print(math.pi)
print(2^53)
print(1e15)
print(1e100)
print(1e-5)
