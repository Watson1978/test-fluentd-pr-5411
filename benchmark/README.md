# fluentd PR #5411 — performance regression micro benchmark

Quantifies the cost PR #5411 ("in_forward: Normalize event stream format to adopt
Fluentd's internal representation") adds to the PackedForward receive path when
`skip_invalid_event false` is set: `normalize_event_stream` unconditionally scans
(eagerly unpacks) every event, turning the per-chunk cost of this path from
**O(1)** (emit the received binary undecoded) into **O(n)** (~0.7–1 µs and ~11
allocated objects per event). The re-materialization itself is *not* the cost —
the PR head returns the original `MessagePackEventStream` when nothing needed
normalizing, so downstream binary reuse survives; only the scan is paid.

## Run

```sh
./run.sh        # clones fluentd master + PR head, bundle install, runs 4 cells (~3 min)
```

No docker. Needs ruby >= 3.2, bundler, git, and a C toolchain (fluentd's native gems).
`run.sh` prints the exact fluentd SHAs benchmarked; `rm -rf checkouts/pr-5411` to
re-fetch after the PR is updated.

## How to read the table

```
| target  | skip_invalid_event | chunks/s (±) | allocated objs/chunk |
|---------|--------------------|--------------|----------------------|
| master  | false              | ...          | ...                  |  <- lazy path (O(1))
| pr-5411 | false              | ...          | ...                  |  <- MAIN RESULT: eager scan (O(n))
| master  | true               | ...          | ...                  |
| pr-5411 | true               | ...          | ...                  |  <- sanity check: ~= master
```

- **Main result**: the ratio of the two `skip=false` rows. Absolute numbers are
  machine-dependent; look at the ratio (expect master ahead by 3 orders of
  magnitude at 1000 events/chunk).
- **Sanity check**: the two `skip=true` rows must be within ~10% of each other
  (both are eager since #5003). If they are not, distrust the run (thermal
  throttling, background load) before drawing conclusions.
- Only explicit `skip_invalid_event false` configs are affected.
  `skip_invalid_event` defaults to **true** since v1.19.0 (#5003), which is
  already eager on master — the default config pays only a small per-event
  bookkeeping overhead (+2–8%).

## Why the benchmark calls `to_msgpack_stream`

The bench router calls `es.to_msgpack_stream` once per emitted stream, because
that is what a buffered output does when writing the stream into a buffer chunk.
The lazy path's advantage is precisely that `MessagePackEventStream#to_msgpack_stream`
returns the received binary as-is (no unpack, no re-pack). A router that only
counts emits would erase the difference and produce a false negative.

## Reference numbers (full harness)

Measured with the full 12-cell harness (Intel Core Ultra 9 275HX, ruby 4.0.5,
master `99c7074f` vs PR head `fe52d269`, 1000 events/chunk):

| target  | skip  | chunks/s  | allocated objs/chunk |
|---------|-------|-----------|----------------------|
| master  | false | 2,845,176 | 5                    |
| pr-5411 | false | 1,396     | 11,024               |
| master  | true  | 949       | 14,043               |
| pr-5411 | true  | 934       | 14,043               |

skip=true delta across chunk sizes: -1.6 to -7.1%. E2E confirmation (docker
fluentd→fluentd relay, 2M events, fixed workload): relay CPU 0.88 s → 2.81 s
(3.19×) with skip=false, +7.5% with skip=true — see the full harness for the
E2E setup.
