export type Account = {balance: number, owner: string}
local Account = {}
Account.__index = Account
function Account.new(owner: string, balance: number?): Account
  return setmetatable({owner = owner, balance = balance or 0}, Account) :: any
end
function Account:deposit(n: number): ()
  self.balance += n
end
function Account:withdraw(n: number): boolean
  if n > self.balance then return false end
  self.balance -= n
  return true
end
local a = Account.new("ann", 100)
a:deposit(50)
print(a.balance, a:withdraw(500), a:withdraw(30), a.balance, Account.new("bob").balance)
