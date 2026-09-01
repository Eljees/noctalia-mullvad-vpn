# Mullvad VPN — Noctalia plugin

Control **Mullvad VPN** from [Noctalia](https://noctalia.dev) shell: connect /
disconnect, pick the country & city you exit from, flip auto-connect and the
kill switch, and see where you're tunnelling through on a half-block ASCII world
map with a live marker on the exit relay.

Native Noctalia **v5+** only (Luau plugin API). Not compatible with the older
Quickshell-based Noctalia.

## Requirements

- Noctalia v5 (plugin API ≥ 24)
- `mullvad` CLI + a running `mullvad-daemon` (the Mullvad VPN app)

The relay list only populates once the daemon is logged in:

```sh
mullvad account login <your-account-number>
```

## Install

From the repo root:

```sh
./install.sh
```

or by hand:

```sh
cp -r mullvad-vpn ~/.local/share/noctalia/plugins/   # or $XDG_DATA_HOME/noctalia/plugins
noctalia msg plugins enable thefuzz/mullvad-vpn
```

Then add the **Mullvad VPN** widget in Settings → Bar, or open the panel with
`noctalia msg panel-toggle thefuzz/mullvad-vpn:panel`.

## Files

| File | Entry | Role |
|------|-------|------|
| `plugin.toml`  | — | Manifest: one `[[service]]`, one `[[widget]]`, one `[[panel]]`, three `[[setting]]`s. |
| `service.luau` | `[[service]]` | Polls `mullvad status --json`, streams `relay list`, parses `relay get` and the toggle getters, and runs every action (`connect`, `disconnect`, `reconnect`, `relay set location …`, `auto-connect`, `lockdown-mode`, `lan`). Publishes to `noctalia.state`; consumes commands from `mullvad.cmd`. The only entry that shells out. |
| `bar.luau`     | `[[widget]]` | Status pill — shield glyph + label, colour by tunnel state, tooltip with relay/IP. Click opens the panel. |
| `panel.luau`   | `[[panel]]` | Status card, Connect/Disconnect + Reconnect, the ASCII map, a searchable country → city picker (tap a country for its fastest relay, the chevron to expand, a city to exit there), the three toggles, a refresh footer. |
| `translations/en.json` | — | Source strings for the settings UI. |

## State channels (`noctalia.state`)

| Key | Payload |
|-----|---------|
| `mullvad.status`   | `{ available, loggedIn, state, country, city, countryCode, lat, lon, hasFix, ipv4, relay, lockedDown, error, updated }` |
| `mullvad.relays`   | `[ { name, code, cities:[ { name, code, lat, lon, servers } ] } ]` — `servers` is a count |
| `mullvad.coords`   | `{ [code] = { lat, lon } }` — country centroid, for the map marker when `status --json` has no fix |
| `mullvad.selected` | `{ label, country, city, hostname }` — current relay constraint |
| `mullvad.settings` | `{ autoConnect, lockdownMode, lanSharing }` |
| `mullvad.busy`     | boolean — an action is running |
| `mullvad.cmd`      | write-only command channel: `{ op = "connect" \| "disconnect" \| "reconnect" \| "setLocation" \| "autoConnect" \| "lockdownMode" \| "lanSharing" \| "refresh", … }` |

## Settings

| Key | Type | Default | Meaning |
|-----|------|---------|---------|
| `poll_seconds` | int (1–30) | `3` | Tunnel-state poll interval. |
| `bar_label` | select | `country_code` | Bar pill text when connected: country code / country name / city / icon only. |
| `show_map` | bool | `true` | Draw the ASCII world map in the panel. |

## Notes

- `status listen` has no JSON output, so state is polled and also refreshed
  immediately after every action.
- `relay list` is ~700 lines, mostly per-server detail. An `awk` prefilter
  collapses each city to one line with its server count (`srv=N`) and drops the
  rest (~140 lines), so it's pulled in a single `noctalia.runAsync` call and
  parsed in one pass — small enough for the Luau per-callback CPU budget.
  (Streaming it line-by-line overflowed the runtime's 64-event queue and
  silently dropped relays, so the picker was missing regions.)
- The map's land mask is a static precomputed grid rendered with half-block
  glyphs (`█ ▀ ▄`) for 2× vertical detail; only the marker overlay is dynamic.
  The **marker position** is accurate — the relay's real coordinates from
  `mullvad status --json`, falling back to the selected country's centroid.
- Setting a location runs `relay set location …` then `connect`, matching the
  Mullvad app.
