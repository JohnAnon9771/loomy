# frozen_string_literal: true

require 'test_helper'

class PyramidTest < Minitest::Test
  BASE = 'test/assets/base.png' # 500x500
  ROTATED = 'test/assets/exif_rotated.jpg' # 200x100 of pixels, upright 100x200

  def test_writes_a_tiled_pyramid_the_cache_recognises
    path = Loomy.write_pyramid(BASE, tmp_path('base_pyramid.tif'))
    image = Vips::Image.new_from_file(path)

    assert_equal 'tiffload', image.get('vips-loader')
    assert_equal 256, image.get('tile-width')
    assert_operator image.get('n-pages'), :>, 1
    assert Loomy::Render::Pyramid.levelled?(image)
  end

  def test_the_full_size_level_is_the_source_exactly
    path = Loomy.write_pyramid(BASE, tmp_path('base_lossless.tif'))

    assert_equal 0, (Vips::Image.new_from_file(path) - Vips::Image.new_from_file(BASE)).abs.max
  end

  # Otherwise the pyramid would measure 200x100 and render 100x200, which is the
  # disagreement SourceCache#oriented exists to prevent.
  def test_applies_the_orientation_tag_on_the_way
    path = Loomy.write_pyramid(ROTATED, tmp_path('rotated_pyramid.tif'))

    assert_equal [100, 200], Loomy::Render::SourceCache.new.dimensions(path)
  end

  # The level a render reads was shrunk by the pyramid writer, not by Loomy, so
  # it has to hold up where straight alpha does not: hard white strokes whose
  # transparent pixels are black, shown over grey. The pyramid lands within
  # 10/255 of reducing the PNG directly -- two resampling paths, not a fringe --
  # where a straight-alpha resize is off by 64.
  def test_a_render_from_the_pyramid_keeps_transparent_edges_clean
    png = line_art(tmp_path('line_art.png'))
    pyramid = Loomy.write_pyramid(png, tmp_path('line_art.tif'))

    from_png = over_grey(png)
    from_pyramid = over_grey(pyramid)
    straight = Vips::Image.new_from_file(png).resize(0.2)

    assert_operator (from_png - from_pyramid).abs.max, :<=, 16
    assert_operator (from_png - over_grey(straight)).abs.max, :>, 40
  end

  def test_a_missing_source_is_source_not_found
    assert_raises(Loomy::SourceNotFound) { Loomy.write_pyramid('test/assets/nope.png', tmp_path('nope.tif')) }
  end

  def test_a_truncated_source_is_invalid_source
    path = truncated_copy(name: 'half_for_pyramid.png')

    error = assert_raises(Loomy::InvalidSource) { Loomy.write_pyramid(path, tmp_path('half.tif')) }

    assert_equal path, error.path
  end

  def test_an_unwritable_destination_is_an_encode_error
    error = assert_raises(Loomy::EncodeError) { Loomy.write_pyramid(BASE, '/nope/does/not/exist/out.tif') }

    assert_equal '/nope/does/not/exist/out.tif', error.target
  end

  private

  # 1000x1000 of thin diagonal strokes with hard edges: white where opaque,
  # black where transparent, which is what an editor exports.
  def line_art(path)
    xy = Vips::Image.xyz(1000, 1000)
    stroke = ((xy.extract_band(0) + xy.extract_band(1)) % 37) < 4
    rgb = stroke.ifthenelse([255, 255, 255], [0, 0, 0])

    rgb.bandjoin(stroke).cast(:uchar).copy(interpretation: :srgb).write_to_file(path)
    path
  end

  # The art as it shows on a garment: a 200px layer over mid-grey.
  def over_grey(source)
    image = source.is_a?(String) ? Loomy.generate(size: [200, 200]) { layer source, width: 200 } : source
    grey = Vips::Image.black(200, 200, bands: 3).linear([1, 1, 1], [128, 128, 128]).cast(:uchar)

    grey.copy(interpretation: :srgb).composite2(image, :over).cast(:float)
  end
end
