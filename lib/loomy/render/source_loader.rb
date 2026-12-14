# frozen_string_literal: true

module Loomy
  module Render
    # Produces the pixels of a source at the exact size layout settled on,
    # described by a Target, and caches them for the duration of one render.
    #
    # Measuring is not here: it lives in the SourceCache this composes, which
    # answers `bounds_of` before a render exists at all.
    class SourceLoader
      # libvips needs a number for the axis the caller did not constrain. This
      # doubles as a ceiling: a source taller than this on the free axis gets
      # scaled down to fit it.
      NO_LIMIT = 10_000

      SIZING = { contain: :both, cover: :both, stretch: :force }.freeze

      # Loaders that can decode straight to a reduced size. For everything else
      # `thumbnail(path, ...)` decodes in full anyway and then costs ~2x more
      # than decoding and resizing by hand (measured on PNG and TIFF), so the
      # choice is worth making per format.
      #
      # Kept for WebP although its pixels differ: libwebp shrinks with its own
      # box rescaler, not libvips' lanczos, and on fine detail a 4200x4800 art
      # reduced to 325x371 differs by MSE 10.7 (max 62) from decoding in full,
      # where JPEG's DCT scaling stays within 0.04. Decoding a WebP in full
      # costs ~2.3x the time and ~3x the peak memory, which is not worth it.
      SHRINK_ON_LOAD = %w[jpegload webpload heifload jxlload pdfload svgload].freeze

      # Loaders that shrink on load only when the file holds a pyramid, by
      # reading the level nearest the target; a flat TIFF would pay the 2x
      # above, so these are asked per file. Not pixel-identical, unlike the
      # list above: the level was shrunk when the pyramid was written, and lands
      # within a few levels of reducing the full image.
      PYRAMID_LOADERS = %w[tiffload].freeze

      def initialize(sources)
        @sources = sources
        @images = {}
      end

      def load(path, target = Target.natural)
        @images[[path, target]] ||= read(path, target)
      end

      # The image cropped to the extent of its content and then scaled to the
      # target. Trimming needs a full-resolution pixel scan either way, so
      # cropping first and resizing after costs nothing extra and is exact.
      #
      # The crop is unconditional: a source with nothing to trim reports its own
      # full extent, so the Trimmer already decided what "no content" means and
      # this does not get a second opinion on it.
      def load_trimmed(path, target = Target.natural, mode = :auto)
        @images[[path, :trimmed, mode, target]] ||= begin
          left, top, width, height = @sources.trim_bounds(path, mode)

          resize(read(path, Target.natural).crop(left, top, width, height), target)
        end
      end

      # A declared region of the image, then scaled to the target. Unlike trim
      # it needs no scan, so it can still stream; it does give up shrink-on-load,
      # which cannot decode just part of a file.
      def load_cropped(path, target, crop)
        @images[[path, :cropped, crop, target]] ||=
          resize(read(path, Target.natural).crop(crop.x, crop.y, crop.width, crop.height), target)
      end

      # An effect map scaled to cover the image it modulates.
      #
      # Not `load`: a map's bands are read positionally -- the first drives x
      # and the second drives y -- so the alpha band `load` adds to an opaque
      # source would be read as displacement data.
      def load_map(path, target)
        @images[[path, :map, target]] ||= resize(@sources.oriented(path), target)
      end

      # True when the source has no alpha band: whatever is loaded from it is
      # opaque, without reading a pixel.
      def opaque?(path) = !@sources.oriented(path).has_alpha?

      private

      def read(path, target)
        image = @sources.oriented(path)
        return with_alpha(image) unless target.resize?(image)

        # Opening the file a second time means repeating what the cache decided
        # counts as a decodable source. Without that, the shrink-on-load formats
        # -- which is most of what arrives from a browser -- would be the only
        # ones a truncated file got through.
        return resize(image, target) unless shrink_on_load?(path)

        width, options = thumbnail_arguments(target)
        Vips::Image.thumbnail(path.to_s, width, fail_on: SourceCache::FAIL_ON, **options)
      end

      def resize(image, target)
        return image unless target.resize?(image)

        width, options = thumbnail_arguments(target)
        image.thumbnail_image(width, **options)
      end

      # Resamples into the box layout contained into, not the rounded frame, so
      # the scale is layout's; see Target.
      def thumbnail_arguments(target)
        width, height = target.resample_box.map { |length| length || NO_LIMIT }
        options = { height: height, size: SIZING.fetch(target.fit, :both) }
        options[:crop] = :centre if target.fit == :cover

        [width, options]
      end

      def shrink_on_load?(path)
        loader = @sources.loader_name(path)

        SHRINK_ON_LOAD.include?(loader) ||
          (PYRAMID_LOADERS.include?(loader) && Pyramid.levelled?(@sources.oriented(path)))
      end

      def with_alpha(image)
        image.has_alpha? ? image : image.bandjoin(255)
      end
    end
  end
end
