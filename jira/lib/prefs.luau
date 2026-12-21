--!nonstrict
local Prefs = {}

local function prefsPath()
  return noctalia.pluginDataDir() .. "/prefs.json"
end

function Prefs.load()
  local raw = noctalia.readFile(prefsPath())
  if type(raw) ~= "string" or raw == "" then
    return {}
  end
  local decoded = noctalia.json.decode(raw)
  if type(decoded) ~= "table" then
    return {}
  end
  return decoded
end

function Prefs.save(data)
  if type(data) ~= "table" then
    return false
  end
  local encoded = noctalia.json.encode(data, true)
  if type(encoded) ~= "string" then
    return false
  end
  local ok = noctalia.writeFile(prefsPath(), encoded)
  return ok == true
end

function Prefs.patch(updates)
  local current = Prefs.load()
  for k, v in pairs(updates) do
    current[k] = v
  end
  return Prefs.save(current)
end

return Prefs
