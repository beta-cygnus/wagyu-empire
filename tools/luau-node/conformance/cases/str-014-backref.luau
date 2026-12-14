print(("hello"):match("(l)%1"))
print(('say "hi" now'):match("([\"'])(.-)%1"))
print(("abcabc"):match("(abc)%1"))
print(("abcabd"):match("(abc)%1"))
