# frozen_string_literal: true

module Loomy
  module Render
    # Whether a composite's first child can stand in for the transparent
    # background it would otherwise be drawn onto; see Compositor.render.
    #
    # It can when it is a plain `over` of a file with no alpha of its own,
    # untouched by effects or opacity, lying exactly over the whole box.
    # Opacity is read from the source's header: scanning the pixels would
    # decode the source twice, and a streamed one cannot be read twice at all.
    class OpaqueBase
      def initialize(loader)
        @loader = loader
      end

      # Removes the first placed image and returns it, with an alpha band, when
      # it qualifies. Opaque either way, so 255 is exact under `premultiplied`.
      def take(node, placed, size)
        child = node.children.first
        return unless plain_file?(child) && @loader.opaque?(child.source) && covering?(placed.first, size)

        image = placed.shift.image
        image.has_alpha? ? image : image.bandjoin(255)
      end

      private

      # Only a file layer has a `source`.
      def plain_file?(child)
        child.is_a?(AST::Layer) && child.source &&
          child.effects.empty? && child.opacity == 1 && child.blend_mode == :over
      end

      def covering?(placed, size)
        image = placed.image

        image.interpretation == :srgb && [placed.x, placed.y, *image.size] == [0, 0, *size]
      end
    end
  end
end
