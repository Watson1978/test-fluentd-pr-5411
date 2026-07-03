# fluentd PR #5411 — minimal gap reproduction

Shows the one residual gap in PR #5411 ("in_forward: Accept metadata encapsulated
timestamps"): a **CompressedPackedForward** stream carrying Fluent Bit's metadata
wrapper `[[time, {}], record]` is **not** unwrapped when the receiver has
`skip_invalid_event false`.

## Run

```sh
docker compose up --build -d
sleep 20
docker compose logs --no-log-prefix fluentd | grep '^{' \
  | jq -r '[._tag,._raw_time_class]|@tsv' | sort -u
docker compose down
```

## Expected

```
p24224.fbgzip        Array               <- skip_invalid_event false : NOT unwrapped
p24225skip.fbgzip    Fluent::EventTime   <- skip_invalid_event true  : unwrapped
```

Same gzip input, same fluentd; only `skip_invalid_event` differs. The `Array` value
is the raw wrapper leaking as the event time, e.g.
`{"_tag":"p24224.fbgzip","_raw_time_class":"Array","_raw_time_inspect":"[2026-... +0000, {}]"}`.

## Why

in_forward runs `extract_event_time` for the `when String`
(PackedForward / CompressedPackedForward) branch only inside
`check_and_skip_invalid_event`, i.e. only when `skip_invalid_event` is true. The
`when String` skip=false path emits the MessagePackEventStream as-is, so the wrapper
is never removed.

## Scope

- `skip_invalid_event` defaults to **true** since v1.19.0 (PR #5003), so the default
  config is unaffected — it goes through the patched `check_and_skip_invalid_event`.
- The gap requires an explicit `skip_invalid_event false` receiver plus a packed /
  compressed sender (Fluent Bit + `Compress gzip` here). Fluent Bit's default,
  uncompressed **Forward mode** (Array entries) is already handled by the PR.

Carrier mode was verified separately (3+1 runs, every gzip message arrived as
`CompressedPackedForward` with `compressed="gzip"`), so this minimal env omits that
instrumentation. If you want to re-confirm the wire format inline, re-add the
`in_forward_mode_probe.rb` monkeypatch from the full harness.
