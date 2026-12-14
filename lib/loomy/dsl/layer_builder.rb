# frozen_string_literal: true

module Loomy
  module DSL
    # Builds a leaf layer. Does not include Container: a layer holds one image
    # source, not other nodes.
    class LayerBuilder < NodeBuilder
      include Effects

      # Geometry and composition.
      property :x, :y, :width, :height, :fit, :blend, :trim, :crop, :opacity

      # What Loomy.measure reports this node's frame under.
      property :name

      # Semantic layout.
      property :align, :valign, :anchor, :offset_x, :offset_y

      # Sources and their styling. Exactly one source property applies.
      property :source, :solid, :text, :gradient, :color, :font, :size

      alias blend_mode blend

      # What a text layer's height: and fit: are refused with; see
      # #refuse_a_text_box!.
      TEXT_HEIGHT_EXPECTED = 'none: a text layer is as tall as its lines, and width: sets where they break'
      TEXT_FIT_EXPECTED = ':contain: text is drawn at its font size, never scaled into a box'

      # What `crop:` is refused with where it cannot apply; see #refuse_a_crop!.
      CROP_SOURCE_EXPECTED = 'none: only a file has pixels of its own to crop'
      CROP_TRIM_EXPECTED = 'none alongside trim:, which already decides the region; use one or the other'

      # Shorthand for offset_x/offset_y, taking either one value for both axes
      # or a [x, y] pair.
      def offset(value)
        x, y = value.is_a?(Array) ? value : [value, value]
        set(:offset_x, x)
        set(:offset_y, y)
      end

      # Asked of the built layer rather than of its properties, because which
      # source a layer draws is AST::Layer's decision and a copy of it here
      # could drift.
      def build
        super.tap do |layer|
          refuse_a_text_box!(layer) if layer.source_type == :text
          refuse_a_crop!(layer) if layer.properties.key?(:crop)
        end
      end

      private

      def node_class = AST::Layer

      # A crop names a region of a file's own pixels. Solids, gradients and text
      # have none, and trim: picks its own region, so either pairing would leave
      # one of the two declarations silently ignored. Whether the region fits
      # inside the source is layout's question: it is the first to know the size.
      #
      # Checked here rather than in Vocabulary because all three refusals are
      # about the same property and read better side by side.
      def refuse_a_crop!(layer)
        declared = layer.properties[:crop]
        raise InvalidValue.new(:crop, declared, Bounds::REGION_EXPECTED, 'layer') unless layer.crop

        kind = layer.source_type
        raise InvalidValue.new(:crop, layer.crop, CROP_SOURCE_EXPECTED, "#{kind} layer") unless kind == :file
        return unless layer.trim

        raise InvalidValue.new(:crop, layer.crop, CROP_TRIM_EXPECTED, 'layer')
      end

      # A text layer is drawn at its font size and is as big as the lines pango
      # sets, so it has no box to be scaled into: `width:` is where the lines
      # break. A height or a scaling fit would describe that box, and layout
      # would size a frame the renderer never draws -- the text landing off
      # position with nothing said. `fit: :contain` passes, being the default.
      def refuse_a_text_box!(layer)
        raise InvalidValue.new(:height, layer.height, TEXT_HEIGHT_EXPECTED, 'text layer') if layer.height
        return if layer.fit.nil? || layer.fit == :contain

        raise InvalidValue.new(:fit, layer.fit, TEXT_FIT_EXPECTED, 'text layer')
      end
    end
  end
end
