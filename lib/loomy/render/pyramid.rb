# frozen_string_literal: true

module Loomy
  module Render
    # A file that carries its own reduced copies -- a TIFF pyramid, in pages or
    # in subIFDs -- so a loader can read the level nearest the size it wants
    # instead of decoding the full image.
    module Pyramid
      # How `write` stores an image. Measured on a 4200x4800 RGBA art: zstd
      # level 3 writes in 240ms against 1.4s at libvips' default level, for a
      # file 7% larger, and 256px tiles decode the full image ~14% faster than
      # the default 128px. Levels come out of libvips' alpha-aware shrink, so a
      # transparent edge keeps no fringe.
      WRITE_OPTIONS = {
        tile: true, pyramid: true, tile_width: 256, tile_height: 256,
        compression: :zstd, level: 3, predictor: :horizontal
      }.freeze

      def self.write(image, path, **)
        image.tiffsave(path.to_s, **WRITE_OPTIONS, **)
        path
      end

      # Whether the image came from a file with more than its full-size page.
      # That is all the header can say, and all this has to: libvips' thumbnail
      # checks that the pages really are halvings before it reads one, and
      # decodes a file whose pages are not in full -- the right pixels, at the
      # 2x a flat file pays on that route.
      def self.levelled?(image) = count(image, 'n-pages') > 1 || count(image, 'n-subifds').positive?

      def self.count(image, name) = image.get_typeof(name).zero? ? 0 : image.get(name)
      private_class_method :count
    end
  end
end
