# noctalia-mullvad-vpn

A [Noctalia](https://noctalia.dev) shell plugin to control **Mullvad VPN** — for
Noctalia **v5+** (the native shell with the Luau plugin system).

- **Connect / disconnect / reconnect** from a bar pill or the panel
- **Pick your exit** — searchable country → city relay list (fastest-in-country
  or a specific city)
- **Toggles** — auto-connect on launch, lockdown mode (kill switch), local
  network sharing
- **ASCII world map** with a live marker on the country you're tunnelling through
- Bar pill shows tunnel state at a glance (shield colour + country code / city)

```
┌ Mullvad VPN ───────────────────────── ✕ ┐
│ CONNECTED                                │
│ Gothenburg, Sweden                       │
│ se-got-wg-002   185.213.154.68           │
│ [   Disconnect   ]  [   Reconnect   ]    │
│ ····███··███████·····███████████████···· │
│ ····███████·····▄▄█▀▀●███████████▀▀····· │
│ ·······▀▀███▄···███████████████·▄██····· │
│ @ exit — Gothenburg, Sweden [se-got-wg-2]│
│ Location            Sweden — Gothenburg  │
│ [ Search country or city…            ]   │
│  ▸ Albania  AL                 1 city    │
│  ▾ Sweden  SE                  3 cities  │
│      Gothenburg               12 srv     │
│      Stockholm                 8 srv     │
│  ▸ USA  US                    21 cities  │
│ Auto-connect on launch            (  o)  │
│ Lockdown mode (kill switch)       (o  )  │
└─────────────────────────────────────────┘
```

## Requirements

- **Noctalia v5+** — `noctalia --version` should report `5.x`
- The **`mullvad`** CLI and a running `mullvad-daemon` (install the Mullvad VPN
  app)

## Install

```sh
git clone https://github.com/<you>/noctalia-mullvad-vpn.git
cd noctalia-mullvad-vpn
./install.sh
```

`install.sh` copies the plugin to Noctalia's local plugin directory
(`~/.local/share/noctalia/plugins/`, honouring `XDG_DATA_HOME` /
`NOCTALIA_DATA_HOME`), lints it, and enables it on the running instance. Re-run
it to update; `./install.sh --uninstall` removes it.

Manual install:

```sh
cp -r mullvad-vpn ~/.local/share/noctalia/plugins/
noctalia msg plugins enable thefuzz/mullvad-vpn
```

Then add the **Mullvad VPN** widget in **Settings → Bar**, or open the panel
directly:

```sh
noctalia msg panel-toggle thefuzz/mullvad-vpn:panel
```

Finally, log the daemon in so the relay list appears:

```sh
mullvad account login <your-account-number>
```

## How it works

Three entries share state through `noctalia.state`:

- **`mullvad-vpn/service.luau`** — the only entry that runs commands. Polls
  `mullvad status --json`, parses an `awk`-condensed `mullvad relay list`, reads `relay get` and
  the toggle getters, and runs connect / disconnect / `relay set location` /
  toggle actions from a serial queue. Publishes `mullvad.status`,
  `mullvad.relays`, `mullvad.coords`, `mullvad.selected`, `mullvad.settings`.
- **`mullvad-vpn/bar.luau`** — the bar pill; mirrors `mullvad.status`, opens the
  panel on click.
- **`mullvad-vpn/panel.luau`** — the control surface; renders from state and
  writes commands to `mullvad.cmd`. The world map's land mask is a static
  precomputed grid drawn with half-block glyphs; only the marker is dynamic.

See [`mullvad-vpn/README.md`](mullvad-vpn/README.md) for the state-channel
contract and settings.

## Development

```sh
# edit files under mullvad-vpn/, then:
./install.sh --no-enable          # sync to the live plugin dir (hot-reloads)
noctalia plugins lint mullvad-vpn # offline manifest / settings check
tail -f ~/.cache/noctalia/noctalia.log | grep -i 'mullvad\|luau'
```

Noctalia state-watch and frame-tick callbacks run on a tight CPU budget — keep
per-render work small (this plugin memoises the map and the relay list, and
never renders from a `state.watch` callback directly).

## License

MIT — see [LICENSE](LICENSE).
