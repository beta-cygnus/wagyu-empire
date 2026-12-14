local t = {{1, 2,}, {a = {b = {c = "deep"}}};}
print(#t, #t[1], t[2].a.b.c)
