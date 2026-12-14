# frozen_string_literal: true

module Loomy
  module Render
    # What layout decided a source has to become: the exact pixel size, and how
    # to get there.
    #
    #   :contain  scale to fit inside it, preserving aspect ratio (default)
    #   :cover    scale until it covers it and crop the overflow
    #   :stretch  scale each axis independently to hit it exactly
    #
    # These are the same three names the DSL spells as `fit:`. Layout passes a
    # layer's `fit:` straight through, and reaches for :stretch on its own when
    # `width:` or `height:` was :fill -- that names a box without saying how to
    # reach it.
    #
    # Layout has already worked out which of these produces the frame it
    # recorded, so the loader only has to carry it out.
    #
    # `box` is the declared box the frame was derived from, nil on an
    # unconstrained axis. Under :contain the frame is that box's contain size
    # *rounded*, and containing into the rounded size again can pick the other
    # axis and so a different scale: 4200x4800 into 1091x1246 is scale 0.25958
    # and 1090x1246, but into 1090x1246 it is 0.25952. Same size, art drawn
    # 0.02% smaller, and fine detail visibly off. Resampling from the box keeps
    # layout's scale.
    Target = Data.define(:width, :height, :fit, :box) do
      def initialize(width:, height:, fit:, box: nil) = super

      # The source at its own size, unmodified.
      def self.natural = new(width: nil, height: nil, fit: :contain)

      def sized? = !(width.nil? && height.nil?)

      # False when the image already is what was asked for, so the resample can
      # be skipped. Layout resolves a size for every layer, including ones that
      # render at their natural size, so this is the common case.
      def resize?(image)
        return false unless sized?

        (width && width != image.width) || (height && height != image.height)
      end

      # The box to resample into: the declared one under :contain, so the scale
      # is layout's, and the frame itself otherwise.
      def resample_box = (fit == :contain && box) || [width, height]
    end
  end
end
