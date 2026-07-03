# Micro benchmark for fluent/fluentd#5411: drives ForwardInput#on_message
# directly (no process, no socket) with a pre-built PackedForward chunk of
# 1000 events, and measures chunks/s + allocated objects/chunk.
#
# Usage (normally invoked by run.sh):
#   BUNDLE_GEMFILE=Gemfile.master bundle exec ruby bench_on_message.rb --skip false --label master [--json]

require 'optparse'
require 'json'

opts = { skip: nil, label: 'fluentd', events: 1000, json: false, warmup: 2, time: 5 }
OptionParser.new do |o|
  o.on('--skip VAL', String) { |v| opts[:skip] = v }
  o.on('--label NAME', String) { |v| opts[:label] = v }
  o.on('--events N', Integer) { |v| opts[:events] = v }
  o.on('--json') { opts[:json] = true }
end.parse!(ARGV)
raise '--skip must be "true" or "false"' unless %w[true false].include?(opts[:skip])

require 'benchmark/ips'
require 'fluent/test/log'
require 'fluent/test/driver/input'
require 'fluent/plugin/in_forward'
require 'fluent/event'
require 'fluent/msgpack_factory'
require 'fluent/version'

DUMMY_SOCK = Struct.new(:remote_host, :remote_addr, :remote_port).new('bench-host', '127.0.0.1', 0)

# Null router standing in for a buffered output.
class BenchRouter
  def emit_stream(tag, es)
    # DO NOT REMOVE the to_msgpack_stream call. A buffered output consumes the
    # emitted stream exactly like this when writing it into a buffer chunk.
    # The whole point of the lazy path (master x skip_invalid_event=false) is
    # that MessagePackEventStream#to_msgpack_stream returns the received
    # binary as-is, with no unpack and no re-pack. Without this call every
    # cell ends at emit and the lazy path's advantage disappears, producing a
    # false negative.
    es.to_msgpack_stream
    es
  end
end

# skip_invalid_event defaults to TRUE since v1.19.0 (#5003). The lazy path
# under test only exists with an explicit `skip_invalid_event false`, so the
# value must always be set here explicitly - never rely on the default.
conf = %[
  port 24224
  bind 127.0.0.1
  skip_invalid_event #{opts[:skip]}
]
driver = Fluent::Test::Driver::Input.new(Fluent::Plugin::ForwardInput).configure(conf)
plugin = driver.instance
plugin.router = BenchRouter.new

# Pre-built payload (built once, outside all measured loops).
# Entries are bare [EventTime, record]: what fluentd's out_forward sends in
# PackedForward mode (no metadata wrapper), i.e. the fluentd->fluentd relay case.
events_per_chunk = opts[:events]
packer = Fluent::MessagePackFactory.msgpack_packer
event_time = Fluent::EventTime.now
events_per_chunk.times do |i|
  packer.write([event_time, {
    'message' => "GET /api/v1/resources/#{i % 1000} HTTP/1.1 200 12ms upstream=web pool=default",
    'host' => 'web-042.example.internal',
    'level' => 'info',
    'service' => 'api-gateway',
    'request_id' => format('req-%08x', i)
  }])
end
payload = packer.full_pack.freeze
msg = ['bench.data', payload, { 'size' => events_per_chunk, 'compressed' => 'text' }].freeze
chunk_size = Fluent::MessagePackFactory.msgpack_packer.write(msg).full_pack.bytesize

# Allocated objects per call: delta of total_allocated_objects (allocation
# volume, not live objects - GC is left running).
ALLOC_CALLS = 100
GC.start
plugin.send(:on_message, msg, chunk_size, DUMMY_SOCK) # warm inline caches
before = GC.stat(:total_allocated_objects)
ALLOC_CALLS.times { plugin.send(:on_message, msg, chunk_size, DUMMY_SOCK) }
allocated = (GC.stat(:total_allocated_objects) - before).fdiv(ALLOC_CALLS).round(1)

GC.start
report = Benchmark.ips(quiet: true) do |x|
  x.config(warmup: opts[:warmup], time: opts[:time])
  x.report('on_message') { plugin.send(:on_message, msg, chunk_size, DUMMY_SOCK) }
end
stats = report.entries.first.stats

result = {
  label: opts[:label],
  skip_invalid_event: opts[:skip] == 'true',
  events_per_chunk: events_per_chunk,
  chunks_per_sec: stats.central_tendency.round(1),
  error_percentage: stats.error_percentage.round(2),
  allocated_objects_per_chunk: allocated,
  fluentd_version: Fluent::VERSION
}

if opts[:json]
  puts result.to_json
else
  puts format('%-8s skip_invalid_event=%-5s : %12.1f chunks/s (±%.2f%%), %8.1f allocated objs/chunk',
              result[:label], opts[:skip], result[:chunks_per_sec], result[:error_percentage], allocated)
end
