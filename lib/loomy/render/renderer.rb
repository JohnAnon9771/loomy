# frozen_string_literal: true

module Loomy
  module Render
    # Walks the tree and produces the image, using the sizes and positions
    # layout already settled on.
    #
    # There is deliberately no intermediate operation graph: libvips is itself a
    # demand-driven pipeline, so building a second one buys nothing. Batched
    # compositing lives in Compositor, source caching in SourceLoader.
    class Renderer < AST::Visitor
      MM_PER_INCH = 25.4

      # `texts` is layout's own text sources, drawn as measured, and `boxes` the
      # box each :contain file layer was scaled into; see Layout::Engine.
      def initialize(frames:, canvas_size:, loader:, effects:, texts: {}, boxes: {})
        super()
        @frames = frames
        @texts = texts
        @boxes = boxes
        @canvas_size = canvas_size
        @loader = loader
        @effects = effects
        @opaque_base = OpaqueBase.new(loader)
      end

      def call(canvas)
        @premultiplied = canvas.premultiplied
        image = flattened(visit(canvas), canvas.background)
        with_dpi(image, canvas.dpi)
      end

      def visit_canvas(node)
        composite(node, @canvas_size)
      end

      def visit_group(node)
        frame = @frames.fetch(node)

        @effects.apply(composite(node, [frame.width, frame.height]), node.effects)
      end
      alias visit_stack visit_group

      def visit_layer(node)
        frame = @frames.fetch(node)

        @effects.apply(source_image(node, frame), node.effects)
      end

      private

      # `premultiplied` applies to every composite, nested ones included, not
      # only the canvas'. Under it a group's composited result genuinely is
      # premultiplied, so the parent claiming so of its child is the only
      # self-consistent reading -- and a canvas-only flag is measurably inert
      # anyway, since the single `over` of a group onto the canvas gives the
      # same pixels either way.
      #
      # It does leave one honest consequence: effects run between a nested
      # composite and its parent, and on_colour_bands splits alpha off assuming
      # straight colour, so adjust_color and relight on a group operate on
      # premultiplied colour. That follows from the option existing at all.
      def composite(node, size)
        placed = node.children.map { |child| place(child) }
        background = @opaque_base.take(node, placed, size) || Compositor.transparent(*size)

        Compositor.render(placed, background, premultiplied: @premultiplied)
      end

      def place(child)
        frame = @frames.fetch(child)
        image = srgb(fade(visit(child), child.opacity))

        Compositor::Placed.new(image: image, blend: child.blend_mode, x: frame.x, y: frame.y)
      end

      # Scales a node's alpha where it meets its parent, which is what makes one
      # apply site cover layers, groups and stacks alike -- and what puts a
      # node's own effects, which run inside it, always before the fade.
      #
      # Only the alpha band. Scaling all four with a gain of 1 on the colours
      # gives identical pixels and spends its time multiplying three bands by
      # one: 0.92s against 0.63s of CPU over eight 4200x4800 RGBA sources.
      #
      # The cast is not optional: `*` promotes uchar to float, one float child
      # makes every composite above it float, and each golden rendered from a
      # file source then moves by up to 1/255 at 4x the memory.
      #
      # has_alpha? is load-bearing rather than defensive -- SourceLoader adds an
      # alpha band only where it does not resize. And alpha alone stays right
      # under `premultiplied`, where scaling all four would be the consistent
      # thing: the layers are straight-alpha whatever the canvas claims.
      def fade(image, opacity)
        return image if opacity == 1

        image = image.bandjoin(255) unless image.has_alpha?
        alpha = image.extract_band(image.bands - 1)

        image.extract_band(0, n: image.bands - 1).bandjoin((alpha * opacity).cast(alpha.format))
      end

      def source_image(node, frame)
        case node.source_type
        when :file then file_image(node, frame)
        when :solid then Sources::Solid.new(node.solid, frame.width, frame.height).call
        when :gradient then Sources::Gradient.new(node.gradient, frame.width, frame.height).call
        when :text then @texts.fetch(node).call
        else raise InternalError, "Layer has no renderable source: #{node.properties.inspect}"
        end
      end

      def file_image(node, frame)
        target = Target.new(width: frame.width, height: frame.height, fit: load_fit(node), box: @boxes[node])

        return @loader.load_cropped(node.source, target, node.crop) if node.crop
        return @loader.load_trimmed(node.source, target, node.trim) if node.trim

        @loader.load(node.source, target)
      end

      # Layout committed to frame.width x frame.height, so the loader has to hit
      # it exactly whenever the declaration asked for a specific box. Two
      # unrelated declarations ask for one: `fit: :stretch`, and `width:`/
      # `height: :fill`, which names the parent's box without saying how to
      # reach it. Under :contain the frame is *derived* from the aspect ratio,
      # so containing into it reproduces it.
      #
      # The order matters: `fit: :cover` wins over a filled axis, because
      # cropping is what was asked for.
      def load_fit(node)
        return :cover if node.fit == :cover
        return :stretch if node.fit == :stretch || node.width == :fill || node.height == :fill

        :contain
      end

      # libvips composite wants a colour interpretation it can reason about;
      # generated multi-band images arrive without one.
      def srgb(image)
        image.bands >= 3 && image.interpretation == :multiband ? image.copy(interpretation: :srgb) : image
      end

      # libvips stores resolution in pixels per millimetre.
      # flatten reads its input as straight alpha, so a render that composited
      # under `premultiplied:` is unpremultiplied first; otherwise its partly
      # transparent pixels would take the background twice over.
      def flattened(image, background)
        return image unless background

        image = image.unpremultiply.cast(:uchar) if @premultiplied
        image.flatten(background: Color.new(background).to_rgb)
      end

      def with_dpi(image, dpi)
        return image unless dpi

        image.copy(xres: dpi.to_f / MM_PER_INCH, yres: dpi.to_f / MM_PER_INCH)
      end
    end
  end
end
