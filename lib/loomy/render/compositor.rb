# frozen_string_literal: true

module Loomy
  module Render
    # Flattens a set of placed images onto a background.
    #
    # Everything goes through a single libvips `composite` call taking arrays of
    # images, blend modes and coordinates, rather than one composite per layer.
    class Compositor
      Placed = Data.define(:image, :blend, :x, :y)

      # `premultiplied` is passed whether or not it is set: false is what
      # libvips assumes anyway, and the option belongs to `composite` itself, so
      # any build that can run this method at all accepts it.
      #
      # `background` is usually `transparent`, but can be an opaque image
      # exactly the canvas' size: `over` onto transparent gives an opaque image
      # back unchanged, so composing onto it directly skips one whole-canvas
      # pass. For a source that is only re-encoded that pass was most of the
      # work. See OpaqueBase.
      def self.render(placed, background, premultiplied: false)
        return background if placed.empty?

        background.composite(
          placed.map(&:image),
          placed.map(&:blend),
          x: placed.map(&:x),
          y: placed.map(&:y),
          premultiplied: premultiplied
        )
      end

      # Fully transparent black, which is the one image `premultiplied` cannot
      # be wrong about: (0, 0, 0, 0) is the fixed point of premultiply and
      # unpremultiply alike, so the background reads the same under either
      # claim and this needs no variant.
      def self.transparent(width, height)
        Vips::Image.black(width, height, bands: 3).copy(interpretation: :srgb).bandjoin(0)
      end
    end
  end
end
