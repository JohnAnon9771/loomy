# frozen_string_literal: true

module Loomy
  module Render
    # A file that carries its own reduced copies -- a TIFF pyramid, in pages or
    # in subIFDs -- so a loader can read the level nearest the size it wants
    # instead of decoding the full image.
    class Pyramid
      # How `write` stores an image. Measured on a 4200x4800 RGBA art: zstd
      # level 3 writes in 240ms against 1.4s at libvips' default level, for a
      # file 7% larger, and 256px tiles decode the full image ~14% faster than
      # the default 128px. Levels come out of libvips' alpha-aware shrink, so a
      # transparent edge keeps no fringe.
      WRITE_OPTIONS = {
        tile: true, pyramid: true, tile_width: 256, tile_height: 256,
        compression: :zstd, level: 3, predictor: :horizontal
      }.freeze

      # How far a page may sit from exactly half the one before and still count
      # as a level. libvips' thumbnail applies the same test before it reads
      # levels, so the two agree on which files have them; a multi-page file
      # that fails it is decoded in full like any other.
      LEVEL_SLACK = 5

      def self.write(image, path, **)
        image.tiffsave(path.to_s, **WRITE_OPTIONS, **)
        path
      end

      # Read from the file rather than from SourceCache#oriented, whose size
      # autorot may already have swapped: the levels are stored the way the
      # file is. Header reads only: ~2ms for the seven pages of a 4200x4800
      # source.
      def self.levelled?(path, fail_on: SourceCache::FAIL_ON) = new(path, fail_on).levelled?

      def initialize(path, fail_on)
        @path = path.to_s
        @fail_on = fail_on
      end

      # A page that will not open answers no rather than raising: the loader
      # then decodes the file in full, which is where a broken source is
      # reported, as the InvalidSource it is.
      def levelled?
        base = page(nil)
        return true if count(base, 'n-subifds').positive?

        pages = count(base, 'n-pages')
        pages > 1 && (1...pages).all? { |level| halved?(base, page(level), level) }
      rescue Vips::Error
        false
      end

      private

      def halved?(base, image, level)
        size(image).zip(size(base)).all? { |actual, full| (actual - (full >> level)).abs <= LEVEL_SLACK }
      end

      def size(image) = [image.width, image.height]

      # No `page:` for the first: loaders without pages refuse the option, and
      # this is asked of a file before anything says it is a TIFF.
      def page(number)
        options = number ? { page: number } : {}

        Vips::Image.new_from_file(@path, fail_on: @fail_on, **options)
      end

      def count(image, name) = image.get_typeof(name).zero? ? 0 : image.get(name)
    end
  end
end
