-- UNCERTAIN: glibc prints -nan for 0/0 on x86; other builds print nan
print(0/0)
print(-(0/0))
