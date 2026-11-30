## Agent skills

### Issue tracker

Issues and specs live in GitHub Issues of ninhhaidang/maps4miband (via `gh`). See `docs/agents/issue-tracker.md`.

### Triage labels

Default five labels: needs-triage, needs-info, ready-for-agent, ready-for-human, wontfix. See `docs/agents/triage-labels.md`.

### Domain docs

Single-context: `GLOSSARY.md` + `docs/adr/` at the repo root. See `docs/agents/domain.md`.

## Ride logs

The iOS app writes every log line as JSON to `Documents/logs/<yyyyMMdd-HHmmss>.jsonl`, one file per launch, newest 30 kept. Keys: `t` (local ISO time), `seq`, `src` (app/band/nav/gps/vietmap), `lvl` (info/warn/error), `ev` (stable event name, when set), `ride` (during a ride), `msg` (the Vietnamese line the app shows), `f` (raw values, SI units). Each line hits disk as it is logged, so a ride iOS killed ends mid-file with no `ride.end`.

- Simulator: `D="$(xcrun simctl get_app_container booted com.ninhhaidang.maps4miband data)/Documents/logs"; tail -f "$D/$(ls -t "$D" | head -1)" | jq -c .`
- iPhone (connected, check `xcrun devicectl list devices`): `xcrun devicectl device copy from --device <udid> --domain-type appDataContainer --domain-identifier com.ninhhaidang.maps4miband --source Documents/logs --destination ./ride-logs`
- No cable: the share button in Nhật ký, or Files → On My iPhone → Maps4MiBand → logs.
- Triage: `jq -c 'select(.lvl!="info")'`; one ride: `jq -c 'select(.ride=="r20261129-081203")'`; `gps.fix` lines carry `.f.nav.why`, the navigator's decision for that fix (`jq -c 'select(.ev=="gps.fix") | .f.nav'`); `gps.weak`/`gps.timeout` are fixes too poor to use and gaps with none.
- Don't use `log collect` (needs sudo, nothing goes to os_log). In zsh call `/usr/bin/log`, the `log` builtin shadows it.
