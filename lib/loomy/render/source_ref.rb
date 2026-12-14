# frozen_string_literal: true

module Loomy
  module Render
    # What a file layer's `source` can be, and the questions whose answer
    # depends on which of them it is:
    #
    #   a path          a String or Pathname, opened by SourceCache, and opened
    #                   again wherever a fresh handle is wanted
    #   a Vips::Source  bytes SourceCache opens once, at the access mode the
    #                   render needs: typically a body still downloading, fed
    #                   in through Vips::SourceCustom as it arrives
    #   a Vips::Image   opened by the caller, and used exactly as it is
    #
    # Only a path can be opened twice, and every place that would open one again
    # -- shrink-on-load, the re-read that tells a broken source from a refused
    # write -- asks `path?` first.
    #
    # A stream or an image is keyed by identity wherever sources are cached or
    # counted: Vips::Image overrides `==` to mean a per-pixel comparison, but not
    # `eql?` or `hash`, which are what Hash, Set and `tally` use.
    module SourceRef
      module_function

      def path?(source) = !(source.is_a?(Vips::Image) || source.is_a?(Vips::Source))

      # How an error names the source. A stream or an image has no name of its
      # own, so the message says what it is, and the error's `source` hands the
      # caller the object itself to tell which of its own it was.
      def describe(source) = path?(source) ? source.to_s.inspect : "a #{source.class}"
    end
  end
end
