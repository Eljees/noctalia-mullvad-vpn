--!nonstrict
-- Mullvad VPN — bar widget. A status pill that opens the control panel.
-- Presentation only: it mirrors "mullvad.status" and never shells out.

local status = {}

local function labelText()
  local mode = noctalia.getConfig("bar_label") or "country_code"
  if not status.available then return "mullvad?" end
  if status.state == "connected" then
    if mode == "country_code" then return string.upper(status.countryCode or "vpn") end
    if mode == "country" then return status.country or "VPN" end
    if mode == "city" then return status.city or status.country or "VPN" end
    return ""
  end
  if status.state == "connecting" or status.state == "disconnecting" then return "…" end
  if status.lockedDown then return "blocked" end
  return "off"
end

local function role()
  if status.state == "connected" then return "primary" end
  if status.state == "connecting" or status.state == "disconnecting" then return "tertiary" end
  if status.lockedDown or not status.available then return "error" end
  return "on_surface_variant"
end

local function glyphName()
  if not status.available then return "shield-off" end
  if status.state == "connected" then return "shield-check" end
  if status.lockedDown then return "shield-lock" end
  return "shield-off"
end

local function render()
  local r = role()
  local children = { ui.glyph({ name = glyphName(), size = 14, color = r }) }
  local t = labelText()
  if t ~= "" then
    children[#children + 1] = ui.label({ text = t, color = r, fontWeight = "medium" })
  end

  local container = barWidget.isVertical() and ui.column or ui.row
  barWidget.render(container({ gap = 6, align = "center" }, children))

  if status.state == "connected" then
    barWidget.setTooltip({
      { key = "Mullvad", value = "Connected" },
      { key = "Exit", value = ((status.city and status.city .. ", ") or "") .. (status.country or "") },
      { key = "Relay", value = status.relay or "—" },
      { key = "IP", value = status.ipv4 or "—" },
    })
  elseif not status.available then
    barWidget.setTooltip("Mullvad daemon unreachable")
  else
    barWidget.setTooltip("Mullvad — " .. (status.state or "disconnected"))
  end
end

noctalia.state.watch("mullvad.status", function(v)
  status = type(v) == "table" and v or {}
  render()
end)

function update()
  status = noctalia.state.get("mullvad.status") or {}
  render()
end

function onClick()
  noctalia.togglePanel("thefuzz/mullvad-vpn:panel")
end

render()
