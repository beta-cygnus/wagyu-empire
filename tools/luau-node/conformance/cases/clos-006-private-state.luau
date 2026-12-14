local function Account(initial)
  local balance = initial
  local self = {}
  function self.deposit(n) balance += n end
  function self.balance() return balance end
  return self
end
local a, b = Account(10), Account(100)
a.deposit(5) b.deposit(1)
print(a.balance(), b.balance(), a.balance == b.balance)
