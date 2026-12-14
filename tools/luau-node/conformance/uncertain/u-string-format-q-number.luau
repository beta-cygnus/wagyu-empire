-- UNCERTAIN: %q on numbers and control characters
print(string.format("%q", 1/3))
print(string.format("%q", "tab\there"))
