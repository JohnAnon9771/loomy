# frozen_string_literal: true

module Loomy
  module DSL
    # Builds the root canvas. Everything it carries comes from the
    # Loomy::CANVAS_OPTIONS half of the Loomy.render / Loomy.generate options,
    # so it exposes nesting only.
    class CanvasBuilder < NodeBuilder
      include Container

      # Flattening onto a translucent colour would leave alpha behind, which is
      # the one thing asking for a background is meant to remove.
      BACKGROUND_EXPECTED = 'an opaque colour: alpha 255, or no alpha given'

      # The colour is parsed here rather than at the end of the render, so a bad
      # one is refused as it is declared, like every other value.
      def build
        super.tap { |canvas| refuse_a_translucent_background!(canvas.background) if canvas.background }
      end

      private

      def node_class = AST::Canvas

      def refuse_a_translucent_background!(background)
        return if Color.new(background).a == Color::OPAQUE

        raise InvalidValue.new(:background, background, BACKGROUND_EXPECTED, 'canvas')
      end
    end
  end
end
