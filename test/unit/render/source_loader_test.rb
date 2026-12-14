# frozen_string_literal: true

require 'test_helper'

class SourceLoaderTest < Minitest::Test
  BASE = 'test/assets/base.png' # 500x500
  TRIMMABLE = 'test/assets/trim_test_source.png' # 500x500, 100x100 of content
  SINGLE_BAND_MAP = 'test/assets/disp_map.png' # 200x200, one band

  def setup
    @loader = Loomy::Render::SourceLoader.new(Loomy::Render::SourceCache.new)
  end

  def test_caches_by_path_and_target_size
    raw = @loader.load(BASE)
    raw_again = @loader.load(BASE)
    resized = @loader.load(BASE, target(100, 100))

    assert_same raw, raw_again
    refute_same raw, resized
    assert_same resized, @loader.load(BASE, target(100, 100))
  end

  def test_loads_at_the_requested_size
    image = @loader.load(BASE, target(120, 120))

    assert_equal [120, 120], [image.width, image.height]
  end

  def target(width, height, fit: :contain)
    Loomy::Render::Target.new(width: width, height: height, fit: fit)
  end

  def test_trimmed_load_crops_then_scales_to_the_target
    # Cropping at full resolution and scaling after gives the exact target.
    image = @loader.load_trimmed(TRIMMABLE, target(50, 50))

    assert_equal [50, 50], [image.width, image.height]
    assert_equal [255, 0, 0, 255], image.getpoint(25, 25).map(&:to_i)
  end

  def test_trimmed_load_without_a_target_keeps_the_content_size
    image = @loader.load_trimmed(TRIMMABLE)

    assert_equal [100, 100], [image.width, image.height]
  end

  # An effect map's bands are read positionally -- the first drives x, the
  # second drives y -- so the alpha `load` adds to an opaque source would be
  # read as displacement data.
  def test_map_load_does_not_add_an_alpha_band
    map = @loader.load_map(SINGLE_BAND_MAP, target(400, 400, fit: :cover))

    assert_equal 1, map.bands
    assert_equal [400, 400], [map.width, map.height]
  end

  def test_map_load_matches_a_plain_covering_thumbnail
    ours = @loader.load_map(SINGLE_BAND_MAP, target(137, 137, fit: :cover))
    plain = Vips::Image
            .new_from_file(SINGLE_BAND_MAP)
            .thumbnail_image(137, height: 137, size: :both, crop: :centre)

    assert_equal [plain.width, plain.height], [ours.width, ours.height]
    assert_in_delta 0.0, (ours.cast(:float) - plain.cast(:float)).abs.avg, 0.001
  end

  def test_map_load_is_cached_per_path_and_target
    first = @loader.load_map(SINGLE_BAND_MAP, target(64, 64, fit: :cover))

    assert_same first, @loader.load_map(SINGLE_BAND_MAP, target(64, 64, fit: :cover))
    refute_same first, @loader.load_map(SINGLE_BAND_MAP, target(32, 32, fit: :cover))
  end

  # PNG has no shrink-on-load: routing it through Vips::Image.thumbnail(path)
  # decodes in full and then costs about twice as much as decoding and resizing
  # by hand.
  def test_png_does_not_take_the_shrink_on_load_path
    refute_includes Loomy::Render::SourceLoader::SHRINK_ON_LOAD, 'pngload'
    assert_includes Loomy::Render::SourceLoader::SHRINK_ON_LOAD, 'jpegload'
  end

  def test_both_load_strategies_agree
    ours = @loader.load(BASE, target(137, 137))
    shrink_on_load = Vips::Image.thumbnail(BASE, 137, height: 137, size: :both)

    assert_equal [shrink_on_load.width, shrink_on_load.height], [ours.width, ours.height]
    assert_in_delta 0.0, (ours.cast(:float) - shrink_on_load.cast(:float)).abs.avg, 0.001
  end

  # Noise, so that the two routes cannot land on the same pixels by accident:
  # which one ran is told apart by what it produced.
  def test_a_tiff_pyramid_is_read_at_the_nearest_level
    pyramid = Loomy.write_pyramid(noise('loader_noise.png'), tmp_path('loader_noise.tif'))
    ours = @loader.load(pyramid, target(300, 300))

    assert_equal 0, (ours - Vips::Image.thumbnail(pyramid, 300, height: 300)).abs.max
    assert_operator (ours - Vips::Image.new_from_file(pyramid).thumbnail_image(300, height: 300)).abs.max, :>, 0
  end

  def test_a_flat_tiff_is_decoded_and_resized_by_hand
    flat = tmp_path('loader_flat.tif')
    Vips::Image.new_from_file(noise('loader_noise_flat.png')).tiffsave(flat, tile: true)
    ours = @loader.load(flat, target(300, 300))

    assert_equal 0, (ours - Vips::Image.new_from_file(flat).thumbnail_image(300, height: 300)).abs.max
  end

  def noise(name)
    path = tmp_path(name)
    rgb = Vips::Image.gaussnoise(1000, 1000, sigma: 60, mean: 128)
    rgb.bandjoin([rgb.rot180, rgb.flip(:horizontal), rgb.flip(:vertical)])
       .cast(:uchar).copy(interpretation: :srgb).write_to_file(path)

    path
  end
end
