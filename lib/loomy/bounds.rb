# frozen_string_literal: true

module Loomy
  # A rectangle of an image's pixels: what `bounds_of` returns in the DSL, and
  # one of the two shapes a layer's `crop:` accepts.
  Bounds = Data.define(:x, :y, :width, :height) do
    # A Bounds or an [x, y, width, height] Array as a Bounds, or nil when it is
    # not a region that can be cut out of an image: whole pixels, an origin that
    # is not negative and an extent that is not empty.
    def self.region(value)
      numbers = value.is_a?(Bounds) ? value.deconstruct : value
      return unless numbers.is_a?(Array) && numbers.size == 4 && numbers.all?(Integer)
      return unless numbers[0..1].none?(&:negative?) && numbers[2..3].all?(&:positive?)

      new(*numbers)
    end

    def size = [width, height]
  end

  # What a value that Bounds.region refuses is told it should have been.
  Bounds::REGION_EXPECTED = 'a Loomy::Bounds or an [x, y, width, height] Array of Integers, ' \
                            'with x and y >= 0 and width and height > 0'
end
