local p = ("a,b,,c"):split(",")
print(#p, p[1], p[3] == "", p[4])
print(#("single"):split(","))
