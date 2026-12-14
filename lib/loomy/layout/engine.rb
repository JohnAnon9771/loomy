# frozen_string_literal: true

module Loomy
  module Layout
    # Resolves every node's size and position before a single pixel is touched.
    #
    # Two passes, the way a layout engine normally works:
    #
    #   measure  bottom-up  -- how big does each node render?
    #   arrange  top-down   -- where does it sit inside its parent?
    #
    # The result is a side table of {node => Frame}; nothing is written back into
    # the tree.
    #
    # Measuring needs intrinsic sizes, so it reads image headers -- cheap,
    # libvips does not decode pixels for that -- through the same SourceCache
    # `bounds_of` measured against and the renderer later loads from. It asks
    # for sizes and trim bounds and nothing else; no pixel reaches this pass.
    #
    # Text is the exception, because a text layer has no size until pango has
    # set it. Measuring it means rasterising it, so the rasterised source is
    # kept in a second side table and the renderer draws that very instance
    # rather than building its own. Two instances were how #34 happened: layout
    # and render each derived the wrap width their own way and disagreed. One
    # instance means any option Sources::Text grows is measured and drawn alike.
    class Engine
      PERCENTAGE = /\A(-?\d+(?:\.\d+)?)%\z/

      # Fits that produce exactly the declared box. :contain is the default and
      # derives the box from the aspect ratio instead, so writing it out has to
      # mean the same as leaving it off.
      EXACT_FITS = %i[cover stretch].freeze

      def initialize(sources)
        @sources = sources
        @frames = {}
        @texts = {}
        @boxes = {}
        @downscaled = Set.new
      end

      # => [{node => Frame}, [canvas_width, canvas_height], {node => Sources::Text},
      #     {node => [box_width, box_height]}, Set[source]]
      #
      # The fourth is the declared box of each file layer, nil on an
      # unconstrained axis. A :contain frame is that box's contain size rounded,
      # and the loader needs the box itself to keep the scale; see
      # Render::Target.
      #
      # The last names every file source drawn smaller than its own pixels --
      # its crop's or trim's, where it has one -- on either axis. Only layout
      # knows that before a pixel is read; Render::AccessPlan says why the
      # render wants to.
      def call(canvas)
        size = measure(canvas, [canvas.width, canvas.height])

        [@frames, size, @texts, @boxes, @downscaled]
      end

      private

      # ---- measure ----------------------------------------------------------

      def measure(node, box)
        case node
        when AST::Canvas, AST::Group then measure_container(node, box)
        when AST::Stack then measure_stack(node, box)
        when AST::Layer then measure_layer(node, box)
        else raise InternalError, "Cannot measure #{node.class}"
        end
      end

      # A container without a declared size takes its parent's box; failing that
      # (an auto-sized canvas, or a group under one) it shrink-wraps its children.
      def measure_container(node, box)
        arrange_children(node, inner_box(node, box))
      end

      def measure_stack(node, box)
        arrange_stack(node, inner_box(node, box))
      end

      # An undeclared axis takes the parent's box, and so does one declared
      # :fill -- only files and text care about the difference, and `declared`
      # has already refused the case where there is no parent box to take.
      def inner_box(node, box)
        declarations = [declared(node, :width, box[0]), declared(node, :height, box[1])]

        declarations.zip(box).map { |value, length| value == :fill ? length : value || length }
      end

      # A layer comes by its size in one of three ways, and which one is decided
      # by its source, because the sources genuinely differ in what a declared
      # width means to them:
      #
      #   file      has a natural size of its own, and is scaled to the
      #             declared box by `fit:`
      #   text      has a natural size that depends on how wide it may run, so
      #             `width:` is where its lines break; it is never scaled
      #   solid,    have no natural size, so they are exactly the declared box,
      #   gradient  falling back to the parent's
      def measure_layer(node, box)
        case node.source_type
        when :file then measure_scaled(node, box)
        when :text then measure_wrapped(node, box)
        else measure_declared(node, box)
        end
      end

      def measure_scaled(node, box)
        declared_box = @boxes[node] = [declared(node, :width, box[0]), declared(node, :height, box[1])]
        intrinsic = file_intrinsic(node)

        fit_size(intrinsic, *declared_box, node.fit, box).tap do |width, height|
          @downscaled << node.source if width < intrinsic[0] || height < intrinsic[1]
        end
      end

      # Exactly what pango sets. Running the wrapped size through a fit, as a
      # file's, scaled the frame as if the glyphs had been scaled, and nothing
      # scales them: 'Sale' at width: 600 measured 600x226 around 61x23 of ink,
      # and align: :center put it 269px left of centre.
      #
      # `:fill` wraps at the parent's width, as a percentage wraps at its share.
      # A height or a scaling fit would describe a box, and the DSL has already
      # refused both.
      def measure_wrapped(node, box)
        width = declared(node, :width, box[0])
        text = Render::Sources::Text.new(node, width: width == :fill ? box[0] : width)
        @texts[node] = text

        [text.mask.width, text.mask.height]
      end

      # An auto-sized canvas gives nothing to fall back to, and a 1px layer is
      # at least visible as a mistake.
      def measure_declared(node, box)
        inner_box(node, box).map { |length| length || 1 }
      end

      def file_intrinsic(node)
        return cropped_intrinsic(node) if node.crop
        return @sources.dimensions(node.source) unless node.trim

        _left, _top, trim_width, trim_height = @sources.trim_bounds(node.source, node.trim)

        [trim_width, trim_height]
      end

      # The region has to lie inside the upright source: a crop that runs off
      # the edge would come back smaller than declared, and every size layout
      # derived from it would be wrong with nothing said.
      def cropped_intrinsic(node)
        crop = node.crop
        width, height = @sources.dimensions(node.source)
        return crop.size if crop.x + crop.width <= width && crop.y + crop.height <= height

        raise LayoutError,
              "crop: #{crop.to_h.values_at(:x, :y, :width, :height).inspect} runs outside " \
              "#{Render::SourceRef.describe(node.source)} (#{width}x#{height} upright)"
      end

      # Applies the declared width/height and fit to an intrinsic size.
      def fit_size(intrinsic, width, height, fit, box)
        filling = width == :fill || height == :fill
        target_width  = width == :fill ? box[0] : numeric(width)
        target_height = height == :fill ? box[1] : numeric(height)

        return intrinsic if target_width.nil? && target_height.nil?

        # `width: :fill` and the exact fits all mean "be precisely this box", so
        # aspect ratio does not survive them.
        return [target_width || intrinsic[0], target_height || intrinsic[1]] if filling || EXACT_FITS.include?(fit)

        contain(intrinsic, target_width, target_height)
      end

      # Scale to fit inside the constrained axes, preserving aspect ratio.
      def contain(intrinsic, target_width, target_height)
        scales = []
        scales << target_width.fdiv(intrinsic[0]) if target_width && intrinsic[0].positive?
        scales << target_height.fdiv(intrinsic[1]) if target_height && intrinsic[1].positive?
        return intrinsic if scales.empty?

        scale = scales.min
        [(intrinsic[0] * scale).round, (intrinsic[1] * scale).round]
      end

      # ---- arrange ----------------------------------------------------------

      # Measures and places each child, and returns the box the parent ends up
      # occupying. An auto-sized parent shrink-wraps to the extent its children
      # reach at their *declared* offsets; alignment is then resolved against
      # the box that produces.
      def arrange_children(node, inner)
        sizes = node.children.map { |child| measure(child, inner) }
        box = resolve_box(inner, declared_extent(node.children, sizes))

        node.children.each_with_index do |child, index|
          record(child, Placement.resolve(child, sizes[index], box), sizes[index])
        end

        box
      end

      # Children run along the main axis; the cross axis uses the ordinary
      # placement rules, with the stack's alignment as the default.
      def arrange_stack(node, inner)
        sizes = node.children.map { |child| measure(child, inner) }
        positions = stack_positions(node, sizes, inner)

        node.children.each_with_index { |child, index| record(child, positions[index], sizes[index]) }

        resolve_box(inner, extent_of(positions, sizes))
      end

      def stack_positions(node, sizes, box)
        main = node.vertical? ? 1 : 0
        offsets = main_axis_offsets(node, sizes.map { |size| size[main] }, box[main])

        node.children.each_with_index.map do |child, index|
          stack_position(node, child, sizes[index], box, offsets[index], main)
        end
      end

      def stack_position(node, child, size, box, offset, main)
        cross = Placement.resolve(
          child, size, box,
          align_override: node.vertical? ? node.cross_align : nil,
          valign_override: node.vertical? ? nil : node.cross_align
        )

        main.zero? ? [offset, cross[1]] : [cross[0], offset]
      end

      # Running offsets along the main axis, shifted by the distribution.
      def main_axis_offsets(node, lengths, box_length)
        gap = node.spacing
        total = lengths.sum + (gap * [lengths.size - 1, 0].max)
        free = box_length ? box_length - total : 0
        start, gap = distribution(node.distribute, free, gap, lengths.size)

        lengths.each_with_object([]) do |length, offsets|
          offsets << start
          start += length + gap
        end
      end

      def distribution(mode, free, gap, count)
        case mode
        when :center then [free / 2, gap]
        when :end then [free, gap]
        when :space_between then count > 1 ? [0, gap + (free / (count - 1))] : [0, gap]
        else [0, gap]
        end
      end

      def resolve_box(inner, extent)
        [inner[0] || extent[0], inner[1] || extent[1]]
      end

      def declared_extent(children, sizes)
        positions = children.map { |child| [child.x, child.y] }

        extent_of(positions, sizes)
      end

      def extent_of(positions, sizes)
        return [1, 1] if positions.empty?

        [
          positions.zip(sizes).map { |position, size| position[0] + size[0] }.max,
          positions.zip(sizes).map { |position, size| position[1] + size[1] }.max
        ]
      end

      def record(node, position, size)
        @frames[node] = Frame.new(x: position[0], y: position[1], width: size[0], height: size[1])
      end

      # ---- declared geometry ------------------------------------------------

      # Resolves a declared dimension against the parent box. Percentages become
      # pixels; :fill stays the symbol it arrived as, because a layer measures
      # differently for having been asked to fill and only the caller knows what
      # to do with that. Both are relative to the parent, so neither means
      # anything without one -- and saying so beats measuring against nothing.
      def declared(node, axis, box_length)
        value = node.public_send(axis)
        percentage = value.is_a?(String) ? PERCENTAGE.match(value) : nil
        return value unless percentage || value == :fill

        raise LayoutError, "Cannot resolve #{value.inspect}: the parent has no resolvable #{axis}" if box_length.nil?

        percentage ? (box_length * (percentage[1].to_f / 100.0)).round : value
      end

      def numeric(value) = value.is_a?(Numeric) ? value : nil
    end
  end
end
