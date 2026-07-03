#!/bin/sh
# One-shot: clone both fluentd checkouts, bundle install, run the 4-cell
# matrix ({master, pr-5411} x {skip_invalid_event false, true}, 1000
# events/chunk), print a markdown table. Idempotent; ~3 min on first run.
set -eu
cd "$(dirname "$0")"

# --- checkouts (idempotent; rm -rf checkouts/pr-5411 to re-fetch the PR head) ---
if [ ! -d checkouts/master/.git ]; then
  git clone --depth 1 https://github.com/fluent/fluentd checkouts/master
fi
if [ ! -d checkouts/pr-5411/.git ]; then
  git clone --depth 1 https://github.com/fluent/fluentd checkouts/pr-5411
  (cd checkouts/pr-5411 && git fetch --depth 1 origin pull/5411/head && git checkout -q FETCH_HEAD)
fi

BUNDLE_GEMFILE=Gemfile.master bundle install --quiet
BUNDLE_GEMFILE=Gemfile.pr bundle install --quiet

MASTER_SHA=$(git -C checkouts/master rev-parse HEAD)
PR_SHA=$(git -C checkouts/pr-5411 rev-parse HEAD)
echo "fluentd master : ${MASTER_SHA}"
echo "fluentd pr-5411: ${PR_SHA}"
echo "ruby           : $(ruby -v)"
echo

RESULTS=$(mktemp)
trap 'rm -f "$RESULTS"' EXIT

run_cell() { # target gemfile skip
  echo "running: $1 skip_invalid_event=$3 ..." >&2
  BUNDLE_GEMFILE="$2" bundle exec ruby bench_on_message.rb --label "$1" --skip "$3" --json >> "$RESULTS"
}
run_cell master  Gemfile.master false
run_cell pr-5411 Gemfile.pr     false
run_cell master  Gemfile.master true
run_cell pr-5411 Gemfile.pr     true

ruby -rjson -e '
  rows = File.readlines(ARGV[0]).map { |l| JSON.parse(l) }
  puts
  puts "| target  | skip_invalid_event | chunks/s (±)        | allocated objs/chunk |"
  puts "|---------|--------------------|---------------------|----------------------|"
  rows.each do |r|
    puts format("| %-7s | %-18s | %12.1f ±%.1f%% | %20.1f |",
                r["label"], r["skip_invalid_event"], r["chunks_per_sec"],
                r["error_percentage"], r["allocated_objects_per_chunk"])
  end
  get = ->(label, skip) { rows.find { |r| r["label"] == label && r["skip_invalid_event"] == skip } }
  mf, pf = get.("master", false), get.("pr-5411", false)
  mt, pt = get.("master", true),  get.("pr-5411", true)
  puts
  puts format("main result   : skip=false  master/PR = %.1fx (PR is the slower one if > 1)",
              mf["chunks_per_sec"] / pf["chunks_per_sec"])
  puts format("sanity check  : skip=true   PR vs master = %+.1f%% (should be within ~10%%)",
              (pt["chunks_per_sec"] / mt["chunks_per_sec"] - 1) * 100)
' "$RESULTS"
