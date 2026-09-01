--!nonstrict
-- Mullvad VPN — headless service.
--
-- Owns every `mullvad` CLI call, polls tunnel state, parses the relay
-- catalogue, and runs connect / disconnect / relay-set actions. UI entries
-- (bar.luau, panel.luau) are thin: they read the published state channels
-- and drive the daemon by writing a command table to "mullvad.cmd".
--
-- State channels
--   mullvad.status    { available, loggedIn, state, country, city, countryCode,
--                       lat, lon, hasFix, ipv4, relay, lockedDown, error, updated }
--   mullvad.relays    { { name, code, cities = { { name, code, lat, lon, servers } } } }
--   mullvad.coords    { [code] = { lat, lon } }        -- country centroid
--   mullvad.selected  { label, country, city, hostname }
--   mullvad.settings  { autoConnect, lockdownMode, lanSharing }
--   mullvad.busy      boolean                          -- an action is in flight
--   mullvad.cmd       command table (UI writes, service consumes + clears)

local M = "mullvad"

local relays = {}        -- local cache of the parsed catalogue
local coords = {}        -- code -> { lat, lon }
local status = { available = true, loggedIn = true, state = "unknown" }
local settings = {}
local busy = false
local tick = 0

-- ── helpers ────────────────────────────────────────────────────────────────

local function publishStatus()
  status.updated = noctalia.formatTime("%H:%M:%S")
  noctalia.state.set("mullvad.status", status)
end

local function codeForName(name)
  if not name or name == "" then return nil end
  local n = string.lower(name)
  for _, c in ipairs(relays) do
    if string.lower(c.name) == n then return c.code end
  end
  -- USA vs "United States" and similar
  if n == "united states" or n == "united states of america" then return "us" end
  if n == "united kingdom" or n == "great britain" then return "gb" end
  return nil
end

local function countryName(code)
  for _, c in ipairs(relays) do
    if c.code == code then return c.name end
  end
  return code and string.upper(code) or ""
end

local function cityName(code, ccode)
  for _, c in ipairs(relays) do
    if c.code == code then
      for _, ct in ipairs(c.cities) do
        if ct.code == ccode then return ct.name end
      end
    end
  end
  return ccode and string.upper(ccode) or ""
end

-- ── parsers ────────────────────────────────────────────────────────────────

local function parseStatus(out)
  if not out or noctalia.string.trim(out) == "" then return end
  -- tolerate a collector that concatenated several polls: take the last line
  local last = out
  for line in out:gmatch("[^\n]+") do last = line end

  local data = noctalia.json.decode(last)
  if type(data) ~= "table" or data.state == nil then return end

  status.available = true
  status.state = data.state
  local d = type(data.details) == "table" and data.details or {}
  local loc = type(d.location) == "table" and d.location or nil
  status.lockedDown = d.locked_down == true
  status.error = nil
  if data.state == "error" then
    if type(d.cause) == "string" then
      status.error = d.cause
    elseif d.cause ~= nil then
      status.error = noctalia.json.encode(d.cause) or "tunnel error"
    else
      status.error = "tunnel error"
    end
  end

  if loc then
    status.country = loc.country
    status.city = loc.city
    status.ipv4 = loc.ipv4
    status.relay = loc.hostname
    if type(loc.latitude) == "number" and type(loc.longitude) == "number" then
      status.lat, status.lon, status.hasFix = loc.latitude, loc.longitude, true
    end
  end

  if status.relay and status.relay:match("^%a%a%-") then
    status.countryCode = string.lower(status.relay:sub(1, 2))
  else
    status.countryCode = codeForName(status.country)
  end

  publishStatus()
end

-- `mullvad relay list` is ~700 lines, most of them per-server detail we don't
-- need. An `awk` prefilter collapses each city to one line carrying its server
-- count (`srv=N`) and drops the rest, leaving ~140 lines — small enough to pull
-- in a single runAsync callback and parse in one pass, well inside the Luau
-- per-callback CPU budget. (Streaming it line-by-line overflowed the runtime's
-- event queue and silently dropped relays, so the picker was missing regions.)
local RELAY_LIST_CMD = "mullvad relay list | awk '"
  .. [[/^[A-Za-z].*\([a-z][a-z]\)[ \t]*$/ { if (c != "") print c "\tsrv=" n; c = ""; print; next } ]]
  .. [[/^\t[^\t]/ { if (c != "") print c "\tsrv=" n; c = $0; n = 0; next } ]]
  .. [[/^\t\t/ { n++; next } ]]
  .. [[END { if (c != "") print c "\tsrv=" n }]]
  .. "'"

local function parseRelayList(out)
  if not out or noctalia.string.trim(out) == "" then return end

  local list, byCode, cur = {}, {}, nil
  for raw in out:gmatch("[^\n]+") do
    local lead = raw:match("^\t*") or ""
    local s = noctalia.string.trim(raw)
    if s ~= "" then
      if #lead == 0 then
        local name, code = s:match("^(.-)%s+%((%a%a)%)$")
        if name then
          code = string.lower(code)
          cur = byCode[code]
          if not cur then
            cur = { name = noctalia.string.trim(name), code = code, cities = {} }
            list[#list + 1] = cur
            byCode[code] = cur
          end
        end
      elseif cur then
        local cname, ccode = s:match("^(.-)%s+%((%a%a%a)%)")
        if cname then
          local la1, ns, lo1, ew = s:match("@%s*(%-?[%d%.]+)°([NS]),%s*(%-?[%d%.]+)°([EW])")
          local lat = la1 and tonumber(la1) * (ns == "N" and 1 or -1) or nil
          local lon = lo1 and tonumber(lo1) * (ew == "E" and 1 or -1) or nil
          cur.cities[#cur.cities + 1] = {
            name = noctalia.string.trim(cname),
            code = string.lower(ccode),
            lat = lat, lon = lon,
            servers = tonumber(s:match("srv=(%d+)")) or 0,
          }
        end
      end
    end
  end
  if #list == 0 then return end

  coords = {}
  for _, c in ipairs(list) do
    local sx, sy, n = 0, 0, 0
    for _, ct in ipairs(c.cities) do
      if ct.lat and ct.lon then
        sx += ct.lon; sy += ct.lat; n += 1
      end
    end
    if n > 0 then coords[c.code] = { lat = sy / n, lon = sx / n } end
  end

  relays = list
  status.loggedIn = #list > 0
  noctalia.state.set("mullvad.relays", list)
  noctalia.state.set("mullvad.coords", coords)
  publishStatus()
end

local function parseRelayGet(out)
  local m = out:match("Location:%s*([^\n]+)")
  local sel = { label = "Automatic" }
  if m then
    local t = {}
    for w in m:gmatch("%S+") do t[#t + 1] = w end
    if t[1] == "country" and t[2] then
      sel.country = t[2]
      sel.label = countryName(t[2])
    elseif t[1] == "city" and t[2] then
      sel.country, sel.city = t[2], t[3]
      sel.label = countryName(t[2]) .. " — " .. cityName(t[2], t[3])
    elseif t[1] == "hostname" and t[2] then
      sel.hostname = t[2]
      sel.country = string.lower(t[2]:sub(1, 2))
      sel.label = t[2]
    elseif t[1] == "custom" then
      sel.label = "Custom list"
    end
  end
  noctalia.state.set("mullvad.selected", sel)
end

-- ── refreshers ─────────────────────────────────────────────────────────────

local function refreshStatus()
  noctalia.runAsync({ M, "status", "--json" }, function(res)
    if res.exitCode ~= 0 then
      status.available = false
      publishStatus()
      return
    end
    parseStatus(res.stdout)
  end, 8000)
end

local function refreshRelays()
  noctalia.runAsync(RELAY_LIST_CMD, function(res)
    if res.exitCode == 0 then parseRelayList(res.stdout) end
  end, 15000)
end

local function refreshSelected()
  noctalia.runAsync({ M, "relay", "get" }, function(res)
    if res.exitCode == 0 then parseRelayGet(res.stdout) end
  end, 8000)
end

local function refreshSettings()
  -- collect all three, publish once
  local pending, acc = 3, {}
  local function done(k, v)
    acc[k] = v
    pending -= 1
    if pending == 0 then
      settings = acc
      noctalia.state.set("mullvad.settings", settings)
    end
  end
  noctalia.runAsync({ M, "auto-connect", "get" }, function(res)
    done("autoConnect", res.exitCode == 0 and res.stdout:lower():match("%f[%a]on%s*$") ~= nil)
  end, 5000)
  noctalia.runAsync({ M, "lockdown-mode", "get" }, function(res)
    done("lockdownMode", res.exitCode == 0 and res.stdout:lower():match("%f[%a]on%s*$") ~= nil)
  end, 5000)
  noctalia.runAsync({ M, "lan", "get" }, function(res)
    done("lanSharing", res.exitCode == 0 and res.stdout:lower():match("allow%s*$") ~= nil)
  end, 5000)
end

-- ── action queue ───────────────────────────────────────────────────────────

local function chain(cmds, done)
  busy = true
  noctalia.state.set("mullvad.busy", true)
  local i = 1
  local function step()
    if i > #cmds then
      busy = false
      noctalia.state.set("mullvad.busy", false)
      refreshStatus()
      if done then done() end
      return
    end
    local c = cmds[i]
    i += 1
    noctalia.runAsync(c, function(res)
      if res.exitCode ~= 0 and noctalia.string.trim(res.stderr or "") ~= "" then
        status.error = noctalia.string.trim(res.stderr)
        publishStatus()
      end
      step()
    end, 20000)
  end
  step()
end

local function handleCommand(cmd)
  if type(cmd) ~= "table" then return end
  noctalia.state.set("mullvad.cmd", nil)
  local op = cmd.op

  if op == "connect" then
    chain({ { M, "connect" } })
  elseif op == "disconnect" then
    chain({ { M, "disconnect" } })
  elseif op == "reconnect" then
    chain({ { M, "reconnect" } })
  elseif op == "setLocation" then
    local args = { M, "relay", "set", "location" }
    if cmd.hostname then
      args[#args + 1] = cmd.hostname
    elseif cmd.city then
      args[#args + 1] = cmd.country
      args[#args + 1] = cmd.city
    elseif cmd.country then
      args[#args + 1] = cmd.country
    else
      return
    end
    chain({ args, { M, "connect" } }, function()
      refreshSelected()
    end)
  elseif op == "autoConnect" then
    chain({ { M, "auto-connect", "set", cmd.value and "on" or "off" } }, refreshSettings)
  elseif op == "lockdownMode" then
    chain({ { M, "lockdown-mode", "set", cmd.value and "on" or "off" } }, refreshSettings)
  elseif op == "lanSharing" then
    chain({ { M, "lan", "set", cmd.value and "allow" or "block" } }, refreshSettings)
  elseif op == "refresh" then
    refreshStatus(); refreshSelected(); refreshSettings()
    if #relays == 0 then refreshRelays() end
  end
end

noctalia.state.watch("mullvad.cmd", handleCommand)

-- ── lifecycle ──────────────────────────────────────────────────────────────

function update()
  local iv = tonumber(noctalia.getConfig("poll_seconds")) or 3
  noctalia.setUpdateInterval(math.max(1, math.min(30, iv)) * 1000)

  if not busy then refreshStatus() end

  tick += 1
  if tick % 6 == 1 then
    refreshSelected()
    refreshSettings()
  end
  if #relays == 0 and tick % 4 == 2 then
    refreshRelays()
  end
end

function onConfigChanged()
  update()
end

if not noctalia.commandExists(M) then
  status.available = false
  status.error = "the `mullvad` CLI is not on PATH"
  publishStatus()
else
  refreshStatus()
  refreshSelected()
  refreshSettings()
  refreshRelays()
end
