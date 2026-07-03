# Probe filter: records the *raw* time object exactly as it flows through the
# event pipeline. Deliberately does NOT coerce time (no Time.at, no to_i), so a
# metadata-wrapped time ([EventTime, {}] i.e. an Array) is visible as-is.
#
# (record_transformer's ${time} is Time.at(time), which both hides the class and
# raises TypeError on an Array time -> the event goes to the error stream and the
# bug is hidden. So we read time directly in a Filter instead.)
require 'fluent/plugin/filter'

module Fluent
  module Plugin
    class RawTimeProbeFilter < Filter
      Fluent::Plugin.register_filter('raw_time_probe', self)

      def filter(tag, time, record)
        record['_tag'] = tag
        record['_raw_time_class'] = time.class.to_s
        record['_raw_time_inspect'] = time.inspect
        record
      end
    end
  end
end
