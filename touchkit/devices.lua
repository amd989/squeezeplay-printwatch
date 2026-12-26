-- Pure helpers over a device list (an array of device entries).
local M = {}

function M.idFor(type_, host, port)
  return tostring(type_) .. ":" .. tostring(host) .. ":" .. tostring(port)
end

local function indexOf(list, id)
  for i, d in ipairs(list) do
    if d.id == id then return i end
  end
  return nil
end

function M.get(list, id)
  local i = indexOf(list, id)
  return i and list[i] or nil
end

-- Returns the entry and whether it was newly added. An existing entry with the
-- same id is returned untouched.
function M.add(list, d)
  d.id = M.idFor(d.type, d.host, d.port)
  local existing = M.get(list, d.id)
  if existing then return existing, false end
  list[#list + 1] = d
  return d, true
end

function M.rename(list, id, name)
  local d = M.get(list, id)
  if d then d.name = name end
end

function M.setCredentials(list, id, fields)
  local d = M.get(list, id)
  if not d then return end
  for k, v in pairs(fields) do d[k] = v end
end

function M.remove(list, id)
  local i = indexOf(list, id)
  if i then table.remove(list, i) end
end

-- Move an entry by delta positions, clamped to the list bounds.
function M.move(list, id, delta)
  local i = indexOf(list, id)
  if not i then return end
  local j = i + delta
  if j < 1 then j = 1 end
  if j > #list then j = #list end
  if j == i then return end
  local d = table.remove(list, i)
  table.insert(list, j, d)
end

return M
